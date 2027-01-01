import SwiftUI

@MainActor @Observable final class ResourceStore {
  private let client = Resources()
  var items = [SectionTab: [Resource]]()
  var errors = [SectionTab: String]()
  var updated = [SectionTab: Date]()
  var checking = Set<SectionTab>()
  var pending: Resource.Target?
  var actionError = [SectionTab: String]()

  func reload(_ tab: SectionTab) async {
    guard pending == nil, checking.insert(tab).inserted else { return }
    defer { checking.remove(tab) }
    do {
      let result = try await client.list(tab)
      guard !Task.isCancelled else { return }
      items[tab] = result
      errors[tab] = nil
      updated[tab] = Date()
    } catch {
      guard !Task.isCancelled else { return }
      items[tab] = nil
      errors[tab] =
        tab == .models && error is URLError
        ? "Start Ollama to manage local models." : error.localizedDescription
    }
  }

  func change(_ item: Resource, tab: SectionTab) {
    guard pending == nil, item.owner == nil, item.blocked == nil else { return }
    pending = item.id
    actionError[tab] = nil
    Task {
      do { try await client.change(item, tab: tab) } catch {
        actionError[tab] = error.localizedDescription
      }
      pending = nil
      await reload(tab)
    }
  }
}
