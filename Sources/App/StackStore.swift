import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class StackStore {
  private let controller: StackController
  private let folder: URL

  init(controller: StackController = StackController(), folder: URL = Stack.folder) {
    self.controller = controller
    self.folder = folder
  }

  var stacks = [Stack]()
  var inventory = [String: StackController.Inventory]()
  var changing: String?
  var checking = false
  var error = ""
  var importCandidate: Stack?
  var updated = Date.distantPast

  func reload() async {
    guard !checking, changing == nil else { return }
    checking = true
    defer { checking = false }
    do {
      try FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      let files = try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
      let list = try files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map(
        Stack.load)
      try Stack.validate(list)
      stacks = list
      for stack in stacks {
        do { inventory[stack.id] = try await controller.inspect(stack) } catch {
          inventory[stack.id] = nil
          self.error = error.localizedDescription
        }
      }
      updated = Date()
    } catch {
      stacks = []
      self.error = "Check the stack files. " + error.localizedDescription
    }
  }

  func change(_ stack: Stack, service: String? = nil, on: Bool) {
    change([stack], service: service, on: on)
  }

  func changeAll(on: Bool) {
    change(stacks, service: nil, on: on)
  }

  private func change(_ targets: [Stack], service: String?, on: Bool) {
    guard changing == nil, !targets.isEmpty else { return }
    changing = on ? "Starting" : "Stopping"
    error = ""
    Task {
      var failures = [String]()
      for stack in targets {
        let name = stack.services.first { $0.id == service }?.name ?? stack.name
        changing = (on ? "Starting " : "Stopping ") + name
        do {
          try await controller.change(stack, service: service, on: on)
          inventory[stack.id] = try await controller.inspect(stack)
        } catch {
          failures.append(stack.name + " · " + error.localizedDescription)
        }
      }
      error = failures.joined(separator: "\n")
      changing = nil
      await reload()
    }
  }

  func openPort(
    _ port: Int,
    open: (URL, NSWorkspace.OpenConfiguration, @escaping @Sendable (Error?) -> Void) -> Void = {
      url, configuration, finish in
      NSWorkspace.shared.open(url, configuration: configuration) { _, error in finish(error) }
    }
  ) {
    guard (1...65535).contains(port), let url = URL(string: "http://localhost:\(port)") else { return }
    // Ask the browser to keep focus on Stacks when it supports background opens.
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    open(url, configuration) { [weak self] failure in
      guard let failure else { return }
      Task { @MainActor in self?.error = failure.localizedDescription }
    }
  }

  func preview(_ url: URL) {
    do {
      let stack = try Stack.load(url)
      try Stack.validate(stacks + [stack])
      importCandidate = stack
      error = ""
    } catch { self.error = error.localizedDescription }
  }

  func add(_ stack: Stack) {
    do {
      try Stack.validate(stacks + [stack])
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      try encoder.encode(stack).write(
        to: folder.appending(path: stack.id + ".json"), options: .withoutOverwriting)
      importCandidate = nil
      Task { await reload() }
    } catch { self.error = error.localizedDescription }
  }
}
