import Foundation

enum Role: String, Decodable, CaseIterable {
  case linux, builder, native
  var title: String {
    switch self {
    case .linux: "Linux pool"
    case .builder: "Dedicated build"
    case .native: "Native macOS"
    }
  }
  var icon: String {
    switch self {
    case .linux: "terminal"
    case .builder: "hammer"
    case .native: "cpu"
    }
  }
}

struct Runner: Identifiable, Decodable, Sendable {
  let id: String
  let title: String
  let role: Role
  let vm: String?
  let group: String
  let repositories: [String]?
  static var fleet: [Runner] { Profile.current.runners }
}

struct Profile: Decodable, Sendable {
  let enterprise: String
  let organization: String
  let service: String
  let diagnostics: String
  let runners: [Runner]

  static let directory = URL.applicationSupportDirectory.appending(path: "TownRunners")
  @TaskLocal static var current =
    (try? load(directory.appending(path: "profile.json")))
    ?? Profile(enterprise: "", organization: "", service: "", diagnostics: "", runners: [])

  static func load(_ url: URL) throws -> Profile {
    let p = try JSONDecoder().decode(Profile.self, from: Data(contentsOf: url))
    func valid(_ name: String) -> Bool {
      name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]*/) != nil
    }
    let vms = p.runners.compactMap(\.vm)
    guard valid(p.enterprise), valid(p.organization), valid(p.service),
      p.diagnostics.hasPrefix("/"), p.diagnostics.hasSuffix("/_diag"),
      !p.runners.isEmpty, Set(p.runners.map(\.id)).count == p.runners.count,
      Set(vms).count == vms.count, p.runners.count - vms.count <= 1,
      p.runners.allSatisfy({
        !$0.id.isEmpty && !$0.group.isEmpty
          && ($0.role == .native ? $0.vm == nil : valid($0.vm ?? ""))
      })
    else { throw Failure("Invalid runner profile") }
    return p
  }
}
