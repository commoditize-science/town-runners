import Foundation

enum SectionTab: String, CaseIterable, Sendable {
  case home = "Home"
  case runners = "Runners"
  case stacks = "Stacks"
  case models = "Models"
  case containers = "Containers"
  case vms = "VMs"
  case network = "Network"
  var subtitle: String {
    switch self {
    case .home: "Mac overview"
    case .runners: Profile.current.organization
    case .stacks: "Local services"
    case .models: "Local models"
    case .containers: "Local containers"
    case .vms: "Virtual machines"
    case .network: "Network connections"
    }
  }
}

struct Resource: Identifiable, Sendable {
  enum Target: Hashable, Sendable {
    case network(String, String)
    case model(String)
    case container(String, String)
    case lima(String)
    case multipass(String)
  }
  let id: Target
  let name: String
  let group: String
  let detail: String
  let running: Bool
  var owner: SectionTab? = nil
  var blocked: String? = nil
}

actor Resources {
  let run: Fleet.Execute
  init(run: @escaping Fleet.Execute = Fleet.execute) { self.run = run }
  private let docker = "/opt/homebrew/bin/docker"
  private let lima = "/opt/homebrew/bin/limactl"
  private let multipass = "/usr/local/bin/multipass"

  func list(_ tab: SectionTab) async throws -> [Resource] {
    switch tab {
    case .models: return try await Ollama.list()
    case .containers: return try containers()
    case .vms: return try machines()
    case .network: return try NetworkInventory.list(run: run)
    default: throw Failure("Unsupported section.")
    }
  }

  private func containers() throws -> [Resource] {
    let context = try run(docker, ["context", "show"]).trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard context.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]*/) != nil,
      try run(docker, ["context", "inspect", context, "--format", "{{.Endpoints.docker.Host}}"])
        .hasPrefix("unix:///")
    else { throw Failure("Choose a local Docker context.") }
    let stacks: [Stack]
    do {
      stacks = try FileManager.default.contentsOfDirectory(
        at: Stack.folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
      ).filter { $0.pathExtension == "json" }.map(Stack.load)
    } catch CocoaError.fileReadNoSuchFile {
      stacks = []
    } catch CocoaError.fileNoSuchFile {
      stacks = []
    }
    let format =
      #"{{.ID}}|{{.Names}}|{{.State}}|{{.Image}}|{{.Label "com.docker.compose.project"}}|{{.Label "townrunners.stack"}}"#
    let raw = try run(docker, ["--context", context, "ps", "-a", "--no-trunc", "--format", format])
    return Self.parseContainers(raw, context: context, stacks: stacks)
  }

  static func parseContainers(_ raw: String, context: String, stacks: [Stack]) -> [Resource] {
    raw.split(separator: "\n").compactMap { line in
      let f = line.components(separatedBy: "|")
      guard f.count == 6, f[0].wholeMatch(of: /[a-f0-9]{64}/) != nil else { return nil }
      let stack = stacks.first {
        ($0.dockerContext ?? "default") == context && $0.services.contains { $0.container == f[1] }
      }
      let group = stack?.name ?? [f[5], f[4]].first { !$0.isEmpty } ?? "Standalone"
      return Resource(
        id: .container(context, f[0]), name: f[1], group: group, detail: f[3],
        running: f[2] == "running", owner: stack == nil ? nil : .stacks,
        blocked: ["running", "created", "exited"].contains(f[2]) ? nil : f[2])
    }
  }

  private func machines() throws -> [Resource] {
    var items = [Resource]()
    let fm = FileManager.default
    if fm.isExecutableFile(atPath: lima) {
      let runners = Set(Runner.fleet.compactMap(\.vm))
      for vm in Instance.parseList(try run(lima, ["list", "--json"])) {
        let managed = runners.contains(vm.name)
        items.append(
          Resource(
            id: .lima(vm.name), name: vm.name, group: managed ? "Runners" : "Lima",
            detail: "Lima · " + vm.statusLine, running: vm.isRunning,
            owner: managed ? .runners : nil,
            blocked: vm.isProtected
              ? "Protected" : (["Running", "Stopped"].contains(vm.status) ? nil : vm.status)))
      }
    }
    if fm.isExecutableFile(atPath: multipass),
      ProcessInfo.processInfo.environment["MULTIPASS_SERVER_ADDRESS"] == nil
    {
      struct Reply: Decodable {
        struct VM: Decodable { let name, state, release: String }
        let list: [VM]
      }
      let raw = try run(multipass, ["list", "--format", "json"])
      let response = try JSONDecoder().decode(Reply.self, from: Data(raw.utf8))
      for vm in response.list {
        items.append(
          Resource(
            id: .multipass(vm.name), name: vm.name, group: "Multipass",
            detail: vm.release, running: vm.state == "Running",
            blocked: ["Running", "Stopped"].contains(vm.state) ? nil : vm.state))
      }
    }
    return items
  }

  func change(_ item: Resource, tab: SectionTab) async throws {
    guard let current = try await list(tab).first(where: { $0.id == item.id }),
      current.owner == nil, current.blocked == nil, current.name == item.name,
      current.running == item.running
    else { throw Failure("State changed. Refresh and try again.") }
    let verb = item.running ? "stop" : "start"
    switch item.id {
    case .network: throw Failure("Network is read-only.")
    case .model(let name): try await Ollama.change(name, load: !item.running)
    case .container(let context, let id):
      _ = try run(docker, ["--context", context, verb, id])
    case .lima(let name), .multipass(let name):
      guard name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]*/) != nil else {
        throw Failure("Unsupported VM name.")
      }
      if case .lima = item.id {
        _ = try run(lima, item.running ? ["stop", name] : ["start", "--tty=false", name])
      } else {
        _ = try run(multipass, [verb, name])
      }
    }
  }
}
