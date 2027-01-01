import Foundation
import Testing

@testable import TownRunners

@Test func usageUnitsAndTotals() throws {
  let stats = Usage.dockerStats(
    "one|145.50%|1.5GiB / 4GiB\ntwo|0.00%|512KiB / 1GiB\nbad|--|-- / --", context: "local")
  #expect(stats.count == 2)
  let first = try #require(stats[.container("local", "one")])
  #expect(first.mib == 1536)
  #expect(first.cpu == 145.5)
  #expect(stats[.container("local", "two")]?.mib == 0.5)
  #expect(Usage.total([first, Usage(mib: 512, cpu: 5)]) == "RAM 2.0 GiB  ·  CPU 150.5%")
  #expect(Usage.total([first, nil]).hasSuffix("Partial"))
  #expect(Usage.total([nil]).contains("—"))
}

@Test func vmAttribution() throws {
  let stats = try UsageSampler.machineStats(
    run: { cmd, args in
      if cmd.hasSuffix("lsof") {
        return "p123\nn" + NSHomeDirectory() + "/.lima/sample/disk\np321\nn/other/disk"
      }
      if args.first == "-ww" { return "/multipassd/qemu/vault/instances/guest/disk" }
      return """
        123 2048 0.3 /x/com.apple.Virtualization.VirtualMachine
        321 1024 0.0 /x/com.apple.Virtualization.VirtualMachine
        234 4096 120.1 /Library/Application Support/com.canonical.multipass/bin/qemu-system-aarch64
        """
    }, includeMultipass: true)
  #expect(stats[.multipass("guest")] == Usage(mib: 4, cpu: 120.1))
  #expect(stats[.lima("sample")] == Usage(mib: 2, cpu: 0.3))
  #expect(stats.count == 2)
}

@Test func usageOnThisMac() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_USAGE_LOCAL"] == "1" else { return }
  let resources = Resources()
  let containers = try await resources.list(.containers)
  let machines = try await resources.list(.vms)
  let targets = Set((containers + machines).filter(\.running).map(\.id))
  let readings = await UsageSampler().read(targets)
  print("Usage samples", readings.count, "of", targets.count)
  #expect(readings.count == targets.count)
  let store = await StackStore()
  await store.reload()
  for stack in await store.stacks {
    let states = await store.inventory[stack.id] ?? [:]
    let values = states.values.filter(\.running).map { status in
      status.sampleKey(stack).flatMap { readings[$0] } ?? status.usage
    }
    print("Stack total", Usage.total(values))
    #expect(values.allSatisfy { $0 != nil })
  }
}
