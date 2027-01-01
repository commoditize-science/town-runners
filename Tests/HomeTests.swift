import Foundation
import Testing

@testable import TownRunners

@Test func processNamesAndUnits() {
  let rows = SystemMonitor.processes(
    """
      10 1 102400 110.5 /Applications/Example App.app/Contents/MacOS/Example App
      11 1 2048 0.1 /Library/Application Support/com.canonical.multipass/bin/qemu-system-aarch64
      invalid
    """)
  #expect(rows.map(\.name) == ["Example App", "Multipass VM"])
  #expect(rows.first?.usage == Usage(mib: 100, cpu: 110.5))
}

@Test func liveHomeReadings() async throws {
  let monitor = SystemMonitor()
  _ = try await monitor.sample()
  try await Task.sleep(for: .milliseconds(500))
  let sample = try await monitor.sample()
  let cpu = try #require(sample.cpu)
  let ram = try #require(sample.usedGiB)
  #expect((0...100).contains(cpu))
  #expect(ram > 0 && ram <= Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824)
  #expect(!sample.processes.isEmpty)
  #expect(abs(sample.cpuParts.reduce(0, +) - 100) < 0.001)
  #expect(sample.ramParts.reduce(0, +) == ram)
  #expect(sample.groups.flatMap(\.members).count == sample.processes.count)
  print("Mac CPU", cpu, "RAM GiB", ram, "pressure", sample.pressure, "thermal", sample.thermal)
}

@Test func groupedBreakdown() throws {
  let rows = SystemMonitor.processes(
    """
    1 0 1024 10 /Applications/Demo.app/Contents/MacOS/Demo
    2 1 2048 20 /Applications/Demo.app/Contents/Helpers/Renderer
    3 1 3072 120 /usr/bin/server
    4 3 4096 40 /usr/bin/worker
    """)
  let groups = ProcessGroup.group(
    rows, overrides: [3: .init(name: "Website", destination: .stacks)])
  #expect(groups.count == 2)
  #expect(groups.first { $0.id.name == "Demo" }?.usage == Usage(mib: 3, cpu: 30))
  #expect(groups.first { $0.id.destination == .stacks }?.usage == Usage(mib: 7, cpu: 160))
}
