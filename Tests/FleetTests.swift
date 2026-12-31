import Foundation
import Synchronization
import Testing

@testable import TownRunners

@Test func localReadOnly() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_RUNNERS_LOCAL"] == "1" else { return }
  let states = try await Fleet().snapshot()
  #expect(!states.isEmpty && states.count == Runner.fleet.count)
  #expect(states.values.allSatisfy { $0.running != nil && $0.remote != nil })
  #expect(states.values.reduce(0) { $0 + $1.gib } > 0)
  print("VM RSS", states.values.compactMap(\.resident))

}

@Test func controls() async throws {
  try await withExample {
    for mode in ["busy", "idle", "unknown", "off", "failure"] {
      let commands = Mutex<[String]>([])
      let fleet = Fleet { command, args in
        if command == "/bin/ps" { return "" }
        if args.first == "list" {
          return
            "{\"name\":\"vm-linux-01\",\"status\":\"\(mode == "off" ? "Stopped" : "Running")\"}"
        }
        if args.first == "api" {
          if mode == "unknown" { throw Failure("no connection") }
          return "[{\"name\":\"linux-01\",\"status\":\"online\",\"busy\":\(mode == "busy")}]"
        }
        if args.first == "print" {
          if mode == "off" { throw Failure("unloaded") }
          return "state = running"
        }
        commands.withLock { $0.append(args[0]) }
        if mode == "failure" && args.first == "stop" { throw Failure("failed") }
        return ""
      }
      do { try await fleet.change(Runner.fleet[0], on: mode == "off") } catch {
        #expect(["failure", "busy", "unknown"].contains(mode))
      }
      let actual = commands.withLock { $0 }
      switch mode {
      case "idle": #expect(actual == ["disable", "stop", "bootout"])
      case "off": #expect(actual == ["enable", "bootstrap"])
      case "failure": #expect(actual == ["disable", "stop", "enable"])
      default: #expect(actual.isEmpty)
      }
    }
  }
}

func withExample(_ operation: () async throws -> Void) async throws {
  let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "profile.example.json")
  try await Profile.$current.withValue(Profile.load(file)) { try await operation() }
}
