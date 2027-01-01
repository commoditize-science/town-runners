import Foundation

extension UsageSampler {
  static func machineStats(run: Fleet.Execute, includeMultipass: Bool) throws -> Samples {
    let processes = try run("/bin/ps", ["-axo", "pid=,rss=,pcpu=,comm="])
    var vz = [String: Usage]()
    var result = Samples()
    for line in processes.split(separator: "\n") {
      let fields = line.split(separator: " ", maxSplits: 3)
      guard fields.count == 4, let kb = Double(fields[1]), let cpu = Double(fields[2]) else {
        continue
      }
      let usage = Usage(mib: kb / 1024, cpu: cpu)
      let pid = String(fields[0])
      if line.hasSuffix("/com.apple.Virtualization.VirtualMachine") {
        vz[pid] = usage
      } else if includeMultipass, fields[3].contains("/com.canonical.multipass/bin/qemu-system-"),
        let args = try? run("/bin/ps", ["-ww", "-p", pid, "-o", "args="]),
        let match = args.firstMatch(of: /\/multipassd\/qemu\/vault\/instances\/([a-zA-Z0-9._-]+)\//)
      {
        result[.multipass(String(match.1))] = usage
      }
    }
    // VZ helpers are children of launchd. Match the open disk, never process order.
    guard !vz.isEmpty,
      let files = try? run(
        "/usr/sbin/lsof", ["-w", "-nP", "-p", vz.keys.joined(separator: ","), "-Fn"])
    else { return result }
    var pid = ""
    let prefix = "n" + NSHomeDirectory() + "/.lima/"
    for line in files.split(separator: "\n") {
      if line.first == "p" { pid = String(line.dropFirst()) }
      if line.hasPrefix(prefix), line.hasSuffix("/disk") {
        result[.lima(String(line.dropFirst(prefix.count).dropLast(5)))] = vz[pid]
      }
    }
    return result
  }
}
