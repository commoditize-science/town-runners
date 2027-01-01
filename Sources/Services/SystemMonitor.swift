import Darwin
import Foundation

struct ProcessUsage: Identifiable, Sendable {
  let id: Int
  let name: String
  let usage: Usage
  var parent = -1
  var app: String?
  var estimated = false
}

struct MacSample: Sendable {
  let chip: String
  let cpu: Double?
  let usedGiB: Double?
  let pressure: String
  let thermal: String
  let swapGiB: Double?
  let processes: [ProcessUsage]
  let groups: [ProcessGroup]
  let cpuParts: [Double]
  let ramParts: [Double]
  let time = Date()
}

actor SystemMonitor {
  private var last: [UInt32]?
  private lazy var chip =
    (try? Fleet.execute("/usr/sbin/sysctl", ["-n", "machdep.cpu.brand_string"]))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Mac"

  func sample() throws -> MacSample {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var cpuInfo = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpuInfo) / 4)
    let success = withUnsafeMutablePointer(to: &cpuInfo) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    var cpu: Double?
    var cpuParts = [Double]()
    if success == KERN_SUCCESS {
      let ticks = cpuInfo.cpu_ticks
      let current = [ticks.0, ticks.1, ticks.2, ticks.3]
      if let last {
        let delta = zip(current, last).map { Double($0 &- $1) }
        let total = delta.reduce(0, +)
        if total > 0 {
          cpuParts = [delta[0] + delta[3], delta[1], delta[2]].map { 100 * $0 / total }
          cpu = cpuParts[0] + cpuParts[1]
        }
      }
      last = current
    }

    var stats = vm_statistics64()
    count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / 4)
    let vmOK = withUnsafeMutablePointer(to: &stats) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    let ramParts =
      vmOK == KERN_SUCCESS
      ? [
        max(0, Double(stats.internal_page_count) - Double(stats.purgeable_count)),
        Double(stats.wire_count), Double(stats.compressor_page_count),
      ].map { $0 * Double(getpagesize()) / 1_073_741_824 } : []
    let used = ramParts.isEmpty ? nil : ramParts.reduce(0, +)
    var swap = xsw_usage()
    var size = MemoryLayout.size(ofValue: swap)
    let swapOK = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
    var level: Int32 = 0
    size = MemoryLayout.size(ofValue: level)
    sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
    let pressure = [1: "Normal", 2: "Elevated", 4: "Critical"][Int(level)] ?? "Unknown"
    let thermal: String
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "Normal"
    case .fair: thermal = "Fair"
    case .serious: thermal = "Serious"
    case .critical: thermal = "Critical"
    @unknown default: thermal = "Unknown"
    }
    let raw = try Fleet.execute("/bin/ps", ["-axo", "pid=,ppid=,rss=,pcpu=,comm="])
    let rows = Self.processes(raw, readFootprints: true)
    let groups = ProcessGroup.group(rows, overrides: ProcessGroup.owners(rows))
    return MacSample(
      chip: chip, cpu: cpu, usedGiB: used, pressure: pressure, thermal: thermal,
      swapGiB: swapOK ? Double(swap.xsu_used) / 1_073_741_824 : nil, processes: rows,
      groups: groups, cpuParts: cpuParts, ramParts: ramParts)
  }

  private static func footprint(_ pid: Int) -> Double? {
    var info = rusage_info_v2()
    let code = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(Int32(pid), RUSAGE_INFO_V2, $0)
      }
    }
    guard code == 0 else { return nil }
    return Double(info.ri_phys_footprint) / 1_048_576
  }

  static func processes(_ raw: String, readFootprints: Bool = false) -> [ProcessUsage] {
    raw.split(separator: "\n").compactMap { row in
      let parts = row.split(separator: " ", maxSplits: 4)
      guard parts.count == 5, let pid = Int(parts[0]), let parent = Int(parts[1]),
        let kb = Double(parts[2]),
        let cpu = Double(parts[3]),
        let executable = parts[4].split(separator: "/").last
      else { return nil }
      let name: String
      if parts[4].contains("/com.canonical.multipass/bin/qemu-system-") {
        name = "Multipass VM"
      } else if executable == "com.apple.Virtualization.VirtualMachine" {
        name = "Virtual machine"
      } else {
        name = String(executable)
      }
      let app = parts[4].split(separator: "/").first { $0.hasSuffix(".app") }.map {
        String($0.dropLast(4))
      }
      let physical = readFootprints ? footprint(pid) : nil
      return ProcessUsage(
        id: pid, name: name, usage: Usage(mib: physical ?? (kb / 1024), cpu: cpu),
        parent: parent, app: app, estimated: physical == nil)
    }
  }
}
