import Foundation
import Testing

@testable import TownRunners

@Test func localModelInventory() throws {
  let tags = Data(
    #"{"models":[{"name":"demo:latest","size":123},{"name":"small:q4","size":432},{"name":"remote","size":1,"remote_model":"cloud"}]}"#
      .utf8)
  let ps = Data(#"{"models":[{"name":"demo:latest","size":456}]}"#.utf8)
  let items = try Ollama.merge(tags: tags, ps: ps)
  #expect(items.map(\.name) == ["demo", "small:q4"])
  #expect(items.map(\.running) == [true, false])
  #expect(items.first?.id == .model("demo:latest"))
}

@Test func containerGroups() {
  let stack = Stack(
    id: "sample", name: "Example", services: [.init(id: "db", name: "DB", container: "db")])
  let raw = [
    "db|running|pg|project|", "api|exited|server|project|", "cache|paused|redis||",
    "web|running|website||Site",
  ].enumerated().map { index, row in
    String(repeating: String(index), count: 64) + "|" + row
  }.joined(separator: "\n")
  let items = Resources.parseContainers(raw, context: "default", stacks: [stack])
  #expect(items.map(\.group) == ["Example", "project", "Standalone", "Site"])
  #expect(items.first?.owner == .stacks)
  #expect(items.last?.owner == nil)
  #expect(items[2].blocked == "paused")
  #expect(items[1].id == .container("default", String(repeating: "1", count: 64)))
}

@Test func remoteContainersAreRejected() async {
  let client = Resources { _, args in
    if args == ["context", "show"] { return "remote" }
    if args.starts(with: ["context", "inspect"]) { return "ssh://example.invalid" }
    Issue.record("Remote context used")
    return ""
  }
  await #expect(throws: Failure.self) { try await client.list(.containers) }
}

@Test func localResourceDiscovery() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_RESOURCES_LOCAL"] == "1" else { return }
  let client = Resources()
  for tab in [SectionTab.models, .containers, .vms, .network] {
    let rows = try await client.list(tab)
    print(tab.rawValue, rows.count, "managed", rows.filter { $0.owner != nil }.count)
    #expect(Set(rows.map(\.id)).count == rows.count)
  }
}

@Test func smallLocalModelLifecycle() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_MODEL_TEST"] == "1" else { return }
  let client = Resources()
  let before = try await client.list(.models)
  guard !before.contains(where: \.running) else { return }
  let tags = try await Ollama.request("tags")
  let inventory = try JSONDecoder().decode(Ollama.Inventory.self, from: tags)
  let small = inventory.models.filter { $0.size > 0 && $0.size < 1_000_000_000 }
    .min { $0.size < $1.size }
  guard let small, let item = before.first(where: { $0.id == .model(small.name) }) else { return }
  try await client.change(item, tab: .models)
  do {
    let loaded = try await client.list(.models)
    let active = try #require(loaded.first { $0.id == item.id && $0.running })
    try await client.change(active, tab: .models)
    for _ in 0..<20 {
      if try await !client.list(.models).contains(where: { $0.id == item.id && $0.running }) {
        print("Verified local load and unload")
        return
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    Issue.record("Model stayed in memory")
  } catch {
    try? await Ollama.change(small.name, load: false)
    throw error
  }
}

@Test func networkGroupsAndPrivacy() throws {
  let devices = NetworkInventory.interfaces(
    "en1 : flags : 0x5\n address    : 192.0.2.1",
    ports: "Hardware Port: Wi-Fi\nDevice: en1")
  #expect(devices.first?.name == "Wi-Fi")
  let vpn = NetworkInventory.tunnels(#"* (Connected) abc VPN (org.example) "Example""#)
  #expect(vpn.first?.running == true)
  let mounts = NetworkInventory.shares(
    """
    //user@storage.local/data on /Volumes/Shared Data (smbfs, nodev, mounted by user)
    //storage._smb._tcp.local./backup on /Volumes/.timemachine/storage/backup (smbfs, nodev)
    """)
  #expect(mounts.count == 2)
  #expect(mounts.first?.name == "Shared Data")
  #expect(Set(mounts.map(\.group)) == ["NAS · storage.local"])
  #expect(!mounts.contains { $0.detail.contains("user") })
  let raw =
    #"{"BackendState":"Stopped","Peer":{"a":{"HostName":"example","Online":true,"Active":true}}}"#
  let stopped = try NetworkInventory.tailscale("Warning\n" + raw)
  #expect(stopped.last?.group == "Saved peers")
  #expect(stopped.allSatisfy { !$0.running })
  let live = try NetworkInventory.tailscale(
    raw.replacingOccurrences(of: "Stopped", with: "Running"))
  #expect(live.last?.group == "Active peers")
}
