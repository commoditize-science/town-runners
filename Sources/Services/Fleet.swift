import Foundation

struct Remote: Codable, Sendable {
  let name: String
  let status: String
  let busy: Bool
  struct Label: Codable, Sendable { let name: String }
  var labels: [Label]? = nil
}
struct State: Sendable {
  var running: Bool?
  var gib = 0
  var cpus = 0
  var resident: Double?
  var cpu: Double?
  var remote: Remote?
  var safeToStop: Bool { running == true && remote?.status == "online" && remote?.busy == false }
  var detail: String {
    guard let running else { return "Unknown" }
    if !running { return "Off" }
    guard let remote else { return "Unverified" }
    return remote.busy ? "In use" : remote.status == "online" ? "Idle" : "Offline"
  }
}
struct Failure: LocalizedError {
  let message: String
  init(_ text: String) { message = text }
  var errorDescription: String? { message }
}

actor Fleet {
  let lima = "/opt/homebrew/bin/limactl"
  let launch = "/bin/launchctl"
  var metal: String { Profile.current.service }
  let gui = "gui/\(getuid())"
  typealias Execute = @Sendable (String, [String]) throws -> String
  let run: Execute
  init(run: @escaping Execute = Fleet.execute) { self.run = run }

  static func execute(_ command: String, _ args: [String]) throws -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: command)
    process.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    env["GH_PROMPT_DISABLED"] = "1"
    process.environment = env
    process.standardOutput = pipe
    process.standardError = pipe
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(
      deadline: .now() + (["start", "stop"].contains(args.first ?? "") ? 150 : 20), execute: timeout)
    defer { timeout.cancel() }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Failure(String(output.suffix(200))) }
    return output
  }

  func snapshot() throws -> [String: State] {
    guard !Runner.fleet.isEmpty else { return [:] }
    let local = Instance.parseList(try run(lima, ["list", "--json"]))
    let raw = try? run(
      "/opt/homebrew/bin/gh",
      [
        "api", "enterprises/\(Profile.current.enterprise)/actions/runners?per_page=100", "--jq",
        ".runners",
      ])
    let remote = try? JSONDecoder().decode([Remote].self, from: Data((raw ?? "").utf8))
    let usage = try? UsageSampler.machineStats(run: run, includeMultipass: false)
    var result = [String: State]()
    for r in Runner.fleet {
      var state = State(remote: remote?.first { $0.name == r.id })
      if let vm = r.vm {
        if let instance = local.first(where: { $0.name == vm }) {
          if let reading = usage?[.lima(vm)] {
            state.resident = reading.mib / 1024
            state.cpu = reading.cpu
          }
          state.cpus = instance.cpus ?? 0
          state.gib = Int((instance.memory ?? 0) >> 30)
          state.running = instance.isRunning ? true : instance.status == "Stopped" ? false : nil
        }
      } else {
        let info = try? run(launch, ["print", "system/" + metal])
        state.running = info?.contains("state = running") ?? false
      }
      result[r.id] = state
    }
    return result
  }

  @discardableResult
  func change(_ r: Runner, on: Bool, idleMinutes: Int? = nil) throws -> Date? {
    if !on, let minutes = idleMinutes {
      guard [15, 30, 60].contains(minutes) else { throw Failure("Invalid idle timer") }
      let args = ["-maxdepth", "1", "-name", "Worker_*.log", "-mmin", "-\(minutes)", "-print"]
      let recent: String
      if let vm = r.vm {
        recent = try run(
          lima, ["shell", vm, "--", "sudo", "-n", "find", "/opt/actions-runner/_diag"] + args)
      } else {
        recent = try run(
          "/usr/bin/sudo",
          ["-n", "/usr/bin/find", Profile.current.diagnostics] + args)
      }
      guard recent.isEmpty else { throw Failure("Recent local job activity. Sleep postponed.") }
    }
    guard let state = try snapshot()[r.id], let running = state.running else {
      throw Failure("Local state unavailable")
    }
    guard running != on else { return nil }
    guard on || state.safeToStop else {
      throw Failure("Skipped because GitHub did not confirm idle status.")
    }
    let domain = r.vm == nil ? "system" : gui
    let label = r.vm.map { "io.lima-vm.autostart." + $0 } ?? metal
    let target = domain + "/" + label
    let file =
      (r.vm == nil ? "/Library/LaunchDaemons/" : NSHomeDirectory() + "/Library/LaunchAgents/")
      + label + ".plist"
    func control(_ args: String...) throws {
      if r.vm == nil {
        _ = try run("/usr/bin/sudo", ["-n", launch] + args)
      } else {
        _ = try run(launch, args)
      }
    }
    if on {
      let started = Date()
      try control("enable", target)
      if (try? run(launch, ["print", target])) == nil {
        try control("bootstrap", domain, file)
      } else {
        try control("kickstart", target)
      }
      return started
    } else {
      try control("disable", target)
      do {
        if let vm = r.vm { _ = try run(lima, ["stop", vm]) }
        if (try? run(launch, ["print", target])) != nil { try control("bootout", target) }
      } catch {
        try? control("enable", target)
        throw error
      }
    }
    return nil
  }
}
