import Foundation

/// An ordered set of local foreground commands and existing Docker containers.
struct Stack: Codable, Identifiable, Sendable {
  let id: String
  let name: String
  var dockerContext: String?
  var services: [Service]

  struct Service: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    var directory: String?
    var command: String?
    var session: String?
    var container: String?
    var ports: [Int]?
    var requires: [String]?
    var note: String?
  }

  static let folder = Profile.directory.appending(path: "Stacks")
  static func load(_ url: URL) throws -> Self {
    var stack = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    func valid(_ value: String) -> Bool { value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_-]*/) != nil }
    guard valid(stack.id), !stack.name.isEmpty, !stack.services.isEmpty else {
      throw Failure("Provide a stack ID, name and at least one service.")
    }
    var ids = Set<String>()
    var ports = Set<Int>()
    for i in stack.services.indices {
      var service = stack.services[i]
      guard valid(service.id), !service.name.isEmpty, !ids.contains(service.id),
        Set(service.requires ?? []).isSubset(of: ids)
      else {
        throw Failure("Use unique service IDs and list dependencies first.")
      }
      ids.insert(service.id)
      if let container = service.container {
        guard (service.ports ?? []).isEmpty,
          container.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]*/) != nil,
          service.command == nil, service.session == nil,
          valid(stack.dockerContext ?? "default")
        else { throw Failure("Invalid container or Docker context.") }
      } else {
        let session = service.session ?? "tr-\(stack.id)-\(service.id)"
        guard valid(session), let command = service.command, !command.isEmpty,
          !command.contains("\n"), !command.hasPrefix("-")
        else { throw Failure("Invalid session or foreground command.") }
        service.session = session
        let path = ((service.directory ?? ".") as NSString).expandingTildeInPath
        let dir = URL(fileURLWithPath: path, relativeTo: url.deletingLastPathComponent())
          .standardizedFileURL
        guard !dir.path.contains("|"), !dir.path.contains("\n") else {
          throw Failure("Invalid working directory.")
        }
        service.directory = dir.path
      }
      for port in service.ports ?? [] {
        guard (1...65535).contains(port), ports.insert(port).inserted else {
          throw Failure("Invalid or duplicate port.")
        }
      }
      stack.services[i] = service
    }
    return stack
  }

  static func validate(_ stacks: [Stack]) throws {
    var keys = Set<String>()
    for stack in stacks {
      guard keys.insert("stack:" + stack.id).inserted else { throw Failure("Duplicate stack ID.") }
      for service in stack.services {
        let resource =
          service.session.map { "tmux:" + $0 }
          ?? "docker:\(stack.dockerContext ?? "default"):\(service.container ?? "")"
        guard keys.insert(resource).inserted else {
          throw Failure("Multiple services manage " + resource)
        }
      }
    }
  }

  func selection(_ target: String?, on: Bool) -> [Service] {
    var ids = Set([target].compactMap { $0 })
    if on {
      for service in services.reversed() where ids.contains(service.id) {
        ids.formUnion(service.requires ?? [])
      }
    }
    let chosen = services.filter { target == nil || ids.contains($0.id) }
    return on ? chosen : chosen.reversed()
  }
}

struct ServiceStatus: Sendable {
  var target: String?
  var blocked: String?
  var listening = Set<Int>()
  var usage: Usage?
  func sampleKey(_ stack: Stack) -> Resource.Target? {
    guard let target, !target.hasPrefix("%") else { return nil }
    return .container(stack.dockerContext ?? "default", target)
  }
  var running: Bool { target != nil }
  func ready(_ service: Stack.Service) -> Bool {
    running && Set(service.ports ?? []).isSubset(of: listening)
  }
}
