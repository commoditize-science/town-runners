import Foundation

struct ProcessGroup: Identifiable, Sendable {
  struct Owner: Hashable, Sendable {
    let name: String
    var destination: SectionTab?
  }
  let id: Owner
  let members: [ProcessUsage]
  let usage: Usage
  var estimated: Bool { members.contains(where: \.estimated) }

  var displayName: String {
    if let destination = id.destination {
      switch destination {
      case .vms: return id.name + " VM"
      case .runners: return id.name + " runner"
      default: return id.name
      }
    }
    switch id.name {
    case "fseventsd": return "File System Events"
    case "backupd": return "Time Machine"
    case "mds", "mds_stores", "mdworker_shared": return "Spotlight"
    case "WindowServer": return "Window Server"
    case "multipass": return "Multipass CLI"
    default: return id.name
    }
  }

  static func group(_ rows: [ProcessUsage], overrides: [Int: Owner]) -> [Self] {
    let byPID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let groups = Dictionary(grouping: rows) { row in
      var ancestor: ProcessUsage? = row
      var seen = Set<Int>()
      while let current = ancestor, seen.insert(current.id).inserted {
        if let owner = overrides[current.id] { return owner }
        ancestor = byPID[current.parent]
      }
      if ["mds", "mds_stores", "mdworker_shared"].contains(row.name) {
        return Owner(name: "Spotlight")
      }
      return Owner(name: row.app ?? row.name)
    }
    return groups.map { owner, members in
      let total = members.reduce(into: Usage(mib: 0, cpu: 0)) {
        $0.cpu += $1.usage.cpu
        $0.mib += $1.usage.mib
      }
      return Self(id: owner, members: members, usage: total)
    }
  }

  static func owners(_ rows: [ProcessUsage], run: Fleet.Execute = Fleet.execute) -> [Int: Owner] {
    var result = [Int: Owner]()
    let helpers = rows.filter { $0.name == "Virtual machine" }.map { String($0.id) }
    if !helpers.isEmpty,
      let files = try? run(
        "/usr/sbin/lsof", ["-w", "-nP", "-p", helpers.joined(separator: ","), "-Fn"])
    {
      let prefix = "n" + NSHomeDirectory() + "/.lima/"
      var pid: Int?
      for line in files.split(separator: "\n") {
        if line.first == "p" { pid = Int(line.dropFirst()) }
        guard let pid else { continue }
        if line.hasPrefix(prefix), line.hasSuffix("/disk") {
          let name = String(line.dropFirst(prefix.count).dropLast(5))
          let runner = Runner.fleet.first { $0.vm == name }
          result[pid] = Owner(
            name: runner?.title ?? name, destination: runner == nil ? .vms : .runners)
        } else if line.hasSuffix("/Docker.raw") {
          result[pid] = Owner(name: "Docker", destination: .containers)
        }
      }
    }
    for row in rows {
      if row.name == "Multipass VM" {
        let args = try? run("/bin/ps", ["-ww", "-p", String(row.id), "-o", "args="])
        let name = args?.firstMatch(of: /\/multipassd\/qemu\/vault\/instances\/([a-zA-Z0-9._-]+)\//)
          .map { String($0.1) }
        result[row.id] = Owner(name: name ?? row.name, destination: .vms)
      } else if row.app == "Docker" || row.app == "Ollama" {
        result[row.id] = Owner(
          name: row.app ?? row.name, destination: row.app == "Docker" ? .containers : .models)
      }
    }
    if let panes = try? run(
      "/opt/homebrew/bin/tmux",
      ["list-panes", "-a", "-F", "#{session_name}|#{pane_pid}|#{pane_start_path}"]),
      let files = try? FileManager.default.contentsOfDirectory(
        at: Stack.folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    {
      let stacks = files.filter { $0.pathExtension == "json" }.compactMap { try? Stack.load($0) }
      for line in panes.split(separator: "\n") {
        let parts = line.components(separatedBy: "|")
        guard parts.count == 3, let pid = Int(parts[1]) else { continue }
        for stack in stacks {
          if let service = stack.services.first(where: {
            $0.session == parts[0] && $0.directory == parts[2]
          }) {
            result[pid] = Owner(name: stack.name + " · " + service.name, destination: .stacks)
          }
        }
      }
    }
    return result
  }
}
