import Foundation
import Synchronization
import Testing

@testable import TownRunners

private func manifest(_ services: String) throws -> Stack {
  let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
  defer { try? FileManager.default.removeItem(at: file) }
  try Data("{\"id\":\"demo\",\"name\":\"Example\",\"services\":[\(services)]}".utf8).write(to: file)
  return try Stack.load(file)
}

@Test func stackDependencies() throws {
  let stack = try manifest(
    #"""
      {"id":"db","name":"Storage","container":"example-pg"},
      {"id":"api","name":"API","command":"npm run watch","requires":["db"]},
      {"id":"web","name":"Web","command":"npm run dev","requires":["api"]},
      {"id":"docs","name":"Docs","command":"npm run docs"}
    """#)
  #expect(stack.selection("web", on: true).map(\.id) == ["db", "api", "web"])
  #expect(stack.selection(nil, on: false).map(\.id) == ["docs", "web", "api", "db"])
  #expect(stack.services[2].session == "tr-demo-web")
  #expect(stack.services[2].directory?.hasPrefix("/") == true)
  #expect(throws: Failure.self) { try Stack.validate([stack, stack]) }
  #expect(throws: Failure.self) {
    try manifest(#"{"id":"app","name":"A","command":"run","requires":["missing"]}"#)
  }
  #expect(throws: Failure.self) {
    try manifest(#"{"id":"app","name":"A","command":"run","session":"other:0"}"#)
  }
}

@Test func unrelatedSessionIsProtected() async throws {
  let stack = try manifest(
    #"{"id":"web","name":"Web","directory":"/tmp","session":"demo","command":"npm run dev"}"#)
  let controller = StackController { _, args in
    if args.first == "list-panes" { return "demo|1|1|/tmp|%1|75|other" }
    if ["-axo", "-w"].contains(args.first) { return "" }
    Issue.record("Unexpected mutation")
    return ""
  }
  let status = try await controller.inspect(stack)
  #expect(status["web"]?.blocked != nil)
  await #expect(throws: Failure.self) {
    try await controller.change(stack, service: nil, on: false)
  }
}

@Test func readInstalledStacks() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_STACKS_LOCAL"] == "1" else { return }
  let files = try FileManager.default.contentsOfDirectory(
    at: Stack.folder, includingPropertiesForKeys: nil
  ).filter { $0.pathExtension == "json" }
  for file in files {
    let stack = try Stack.load(file)
    let states = try await StackController().inspect(stack)
    for service in stack.services {
      let status = try #require(states[service.id])
      print(
        service.id, status.running, status.listening.sorted(), status.usage?.ramText ?? "—",
        status.blocked ?? "OK")
      #expect(status.blocked == nil)
    }
  }
}

@Test func isolatedTmuxLifecycle() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_STACKS_LOCAL"] == "1" else { return }
  let socket = "test-" + UUID().uuidString
  let command = "/opt/homebrew/bin/tmux"
  let prefix = ["-L", socket, "-f", "/dev/null"]
  defer { _ = try? Fleet.execute(command, prefix + ["kill-server"]) }
  let controller = StackController { executable, args in
    try Fleet.execute(executable, executable == command ? prefix + args : args)
  }
  let port = Int.random(in: 51000...61000)
  let stack = try manifest(
    #"{"id":"web","name":"Web","directory":"/tmp","command":"exec /usr/bin/python3 -m http.server \#(port) --bind 127.0.0.1","ports":[\#(port)]}"#
  )
  try await controller.change(stack, service: nil, on: true)
  #expect(try await controller.inspect(stack)["web"]?.listening == [port])
  try await controller.change(stack, service: nil, on: false)
  #expect(try await controller.inspect(stack)["web"]?.running == false)
}

@Test func containerLifecycle() async throws {
  let stack = try manifest(#"{"id":"db","name":"Storage","container":"local-db"}"#)
  let active = Mutex(false)
  let controller = StackController { _, args in
    switch args.first {
    case "context": return "unix:///var/run/docker.sock"
    case "--context":
      return active.withLock { running in
        switch args[2] {
        case "ps": return "local-db|abc|" + (running ? "running" : "exited")
        case "start":
          #expect(args.last == "local-db")
          running = true
        case "stop":
          #expect(args.last == "abc")
          running = false
        default: Issue.record("Unexpected Docker command")
        }
        return ""
      }
    default: return ""
    }
  }
  try await controller.change(stack, service: nil, on: true)
  #expect(active.withLock { $0 })
  try await controller.change(stack, service: nil, on: false)
  #expect(!active.withLock { $0 })
}

@Test func reusableExample() throws {
  let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "stack.example.json")
  let stack = try Stack.load(file)
  #expect(
    stack.services.first?.directory == file.deletingLastPathComponent().appending(path: "api").path)
  #expect(stack.selection("web", on: true).map(\.id) == ["api", "web"])
}

@MainActor @Test func portLinksKeepMenuFocus() {
  let store = StackStore()
  var destinations = [String]()
  for port in [3001, 3002, 0, 65536] {
    store.openPort(port) { url, configuration, finish in
      #expect(!configuration.activates)
      destinations.append(url.absoluteString)
      finish(nil)
    }
  }
  #expect(destinations == ["http://localhost:3001", "http://localhost:3002"])
}

@MainActor @Test func stackActionScopes() async throws {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  for id in ["first", "second"] {
    let stack = Stack(id: id, name: id, services: [.init(id: "db", name: "DB", container: id)])
    try JSONEncoder().encode(stack).write(to: folder.appending(path: id + ".json"))
  }
  let active = Mutex(Set<String>())
  let controller = StackController { _, args in
    if args.first == "context" { return "unix:///var/run/docker.sock" }
    guard args.first == "--context" else { return "" }
    return active.withLock { running in
      switch args[2] {
      case "ps":
        return ["first", "second"].map { id in
          "\(id)|\(id)|" + (running.contains(id) ? "running" : "exited")
        }.joined(separator: "\n")
      case "start": running.insert(args.last!)
      case "stop": running.remove(args.last!)
      default: Issue.record("Unexpected Docker command")
      }
      return ""
    }
  }
  let store = StackStore(controller: controller, folder: folder)
  func settle() async throws {
    for _ in 0..<200 {
      if store.changing == nil && !store.checking { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(store.changing == nil && store.error.isEmpty)
  }
  await store.reload()
  let first = try #require(store.stacks.first)
  store.change(first, on: true)
  try await settle()
  #expect(active.withLock { $0 } == ["first"])
  store.changeAll(on: true)
  try await settle()
  #expect(active.withLock { $0 } == ["first", "second"])
  store.changeAll(on: false)
  try await settle()
  #expect(active.withLock { $0.isEmpty })
}
