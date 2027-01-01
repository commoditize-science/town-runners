import Foundation

actor StackController {
  typealias Inventory = [String: ServiceStatus]
  private let run: Fleet.Execute
  init(run: @escaping Fleet.Execute = Fleet.execute) { self.run = run }
  private let tmux = "/opt/homebrew/bin/tmux"
  private let docker = "/opt/homebrew/bin/docker"

  private func panes() throws -> [[Substring]] {
    do {
      let raw = try run(
        tmux,
        [
          "list-panes", "-a", "-F",
          "#{session_name}|#{session_windows}|#{window_panes}|#{pane_start_path}|#{pane_id}|#{pane_pid}|#{pane_start_command}",
        ])
      return raw.split(separator: "\n").map {
        $0.split(separator: "|", maxSplits: 6, omittingEmptySubsequences: false)
      }
    } catch {
      let message = error.localizedDescription
      if message.contains("no server running")
        || message.contains("No such file or directory") && message.contains("connecting to")
      {
        return []
      }
      throw Failure("Check tmux installation and access.")
    }
  }

  private func dockerArgs(_ stack: Stack) -> [String] {
    ["--context", stack.dockerContext ?? "default"]
  }

  func inspect(_ stack: Stack) throws -> Inventory {
    let sessions = stack.services.contains { $0.session != nil } ? try panes() : []
    var containers = [String: (String, String)]()
    if stack.services.contains(where: { $0.container != nil }) {
      let endpoint = try? run(
        docker,
        [
          "context", "inspect", stack.dockerContext ?? "default", "--format",
          "{{.Endpoints.docker.Host}}",
        ])
      if endpoint?.hasPrefix("unix://") == true,
        let rows = try? run(
          docker,
          dockerArgs(stack) + [
            "ps", "-a", "--no-trunc", "--format", "{{.Names}}|{{.ID}}|{{.State}}",
          ])
      {
        for line in rows.split(separator: "\n") {
          let fields = line.split(separator: "|").map(String.init)
          if fields.count == 3 { containers[fields[0]] = (fields[1], fields[2]) }
        }
      }
    }
    let processes = try run("/bin/ps", ["-axo", "pid=,ppid=,rss=,pcpu="])
    var children = [Int: [Int]]()
    var readings = [Int: Usage]()
    for line in processes.split(separator: "\n") {
      let fields = line.split(separator: " ")
      guard fields.count == 4, let pid = Int(fields[0]), let parent = Int(fields[1]) else {
        continue
      }
      children[parent, default: []].append(pid)
      if let kb = Double(fields[2]), let cpu = Double(fields[3]) {
        readings[pid] = Usage(mib: kb / 1024, cpu: cpu)
      }
    }
    var listeners = [Int: Set<Int>]()
    var pid = 0
    let sockets = try run("/usr/sbin/lsof", ["-w", "-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"])
    for line in sockets.split(separator: "\n") {
      if line.first == "p" { pid = Int(line.dropFirst()) ?? 0 }
      if line.first == "n", let last = line.split(separator: ":").last, let port = Int(last) {
        listeners[port, default: []].insert(pid)
      }
    }
    var result = Inventory()
    for service in stack.services {
      var status = ServiceStatus()
      defer { result[service.id] = status }
      if let name = service.container {
        guard let (id, state) = containers[name] else {
          status.blocked = "Check local Docker context and container " + name
          continue
        }
        if state == "running" {
          status.target = id
        } else if !["created", "exited"].contains(state) {
          status.blocked = "Docker: " + state
        }
        continue
      }
      let ports = service.ports ?? []
      guard let pane = sessions.first(where: { $0.first.map(String.init) == service.session })
      else {
        if let port = ports.first(where: { listeners[$0] != nil }) {
          status.blocked = "Port \(port) belongs to another process."
        } else if !FileManager.default.fileExists(atPath: service.directory ?? "") {
          status.blocked = "Working directory unavailable."
        }
        continue
      }
      let cmd = service.command ?? ""
      let quoted =
        "\""
        + cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
          of: "\"", with: "\\\"") + "\""
      guard pane.count == 7, pane[1] == "1", pane[2] == "1", String(pane[3]) == service.directory,
        [cmd, quoted].contains(String(pane[6])), let root = Int(pane[5])
      else {
        status.blocked = "Session differs from this profile. Left untouched."
        continue
      }
      status.target = String(pane[4])
      var tree = Set<Int>()
      var pending = [root]
      while let p = pending.popLast() {
        if tree.insert(p).inserted { pending += children[p] ?? [] }
      }
      if tree.allSatisfy({ readings[$0] != nil }) {
        status.usage = tree.reduce(into: Usage(mib: 0, cpu: 0)) { sum, pid in
          guard let reading = readings[pid] else { return }
          sum.mib += reading.mib
          sum.cpu += reading.cpu
        }
      }
      status.listening = Set(ports.filter { !tree.isDisjoint(with: listeners[$0] ?? []) })
    }
    return result
  }

  func change(_ stack: Stack, service id: String?, on: Bool) async throws {
    for service in stack.selection(id, on: on) {
      let states = try inspect(stack)
      guard let status = states[service.id] else { throw Failure("Missing service.") }
      if let reason = status.blocked { throw Failure(service.name + " · " + reason) }
      if status.running == on {
        if on && !status.ready(service) {
          throw Failure("Waiting for " + service.name + " to listen on its ports.")
        }
        continue
      }
      if !on,
        let dependent = stack.services.first(where: {
          ($0.requires ?? []).contains(service.id)
            && (states[$0.id]?.running == true || states[$0.id]?.blocked != nil)
        })
      {
        throw Failure("Stop \(dependent.name) first.")
      }
      if on,
        let required = service.requires?.first(where: { dependency in
          guard let item = stack.services.first(where: { $0.id == dependency }) else { return true }
          return states[dependency]?.ready(item) != true
        })
      {
        throw Failure("Dependency unavailable: " + required)
      }
      if let name = service.container {
        // Resolve the current ID before stopping. Never remove containers or volumes.
        _ = try run(docker, dockerArgs(stack) + [on ? "start" : "stop", status.target ?? name])
      } else if on, let session = service.session, let dir = service.directory,
        let command = service.command
      {
        _ = try run(tmux, ["new-session", "-d", "-s", session, "-c", dir, command])
      } else if !on, let pane = status.target {
        _ = try run(tmux, ["send-keys", "-t", pane, "C-c"])
      }
      var confirmed = false
      for attempt in 0..<(on ? 90 : 24) {
        try await Task.sleep(for: .milliseconds(400))
        guard let updated = try inspect(stack)[service.id] else { break }
        if updated.running == on && updated.blocked == nil {
          if !on || updated.ready(service) {
            confirmed = true
            break
          }
        }
        if let reason = updated.blocked, on { throw Failure(reason) }
        if on && !updated.running && attempt >= 2 {
          throw Failure(
            service.name + " exited during startup. Check its working directory and command.")
        }
      }
      guard confirmed else {
        throw Failure(
          service.name + " did not "
            + (on
              ? "become ready. Check its command and ports."
              : "exit cleanly. Dependencies left running."))
      }
    }
  }
}
