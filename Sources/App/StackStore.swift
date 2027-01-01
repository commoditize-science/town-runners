import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class StackStore {
  let controller = StackController()
  var stacks = [DevStack]()
  var inventory = [String: StackController.Inventory]()
  var changing: String?
  var checking = false
  var error = ""
  var importCandidate: DevStack?
  var updated = Date.distantPast

  func reload() async {
    guard !checking, changing == nil else { return }
    checking = true
    defer { checking = false }
    do {
      try FileManager.default.createDirectory(
        at: DevStack.folder, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      let files = try FileManager.default.contentsOfDirectory(
        at: DevStack.folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
      let list = try files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map(
        DevStack.load)
      try DevStack.validate(list)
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

  func change(_ stack: DevStack, service: String? = nil, on: Bool) {
    guard changing == nil else { return }
    changing =
      (on ? "Starting " : "Stopping ")
      + (stack.services.first { $0.id == service }?.name ?? stack.name)
    error = ""
    Task {
      do { try await controller.change(stack, service: service, on: on) } catch {
        self.error = error.localizedDescription
      }
      changing = nil
      await reload()
    }
  }

  func preview(_ url: URL) {
    do {
      let stack = try DevStack.load(url)
      try DevStack.validate(stacks + [stack])
      importCandidate = stack
      error = ""
    } catch { self.error = error.localizedDescription }
  }

  func add(_ stack: DevStack) {
    do {
      try DevStack.validate(stacks + [stack])
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      try encoder.encode(stack).write(
        to: DevStack.folder.appending(path: stack.id + ".json"), options: .withoutOverwriting)
      importCandidate = nil
      Task { await reload() }
    } catch { self.error = error.localizedDescription }
  }
}
