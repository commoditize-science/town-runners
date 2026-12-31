import Foundation

extension Fleet {
  // VZ helpers are children of launchd. Identify them by their open Lima disk.
  func residentMemory() throws -> [String: Double] {
    let processes = try run("/bin/ps", ["-axo", "pid=,rss=,comm="])
    var sizes = [String: Double]()
    for line in processes.split(separator: "\n")
    where line.hasSuffix("/com.apple.Virtualization.VirtualMachine") {
      let fields = line.split(separator: " ", maxSplits: 2)
      guard fields.count == 3, let kb = Double(fields[1]) else { continue }
      sizes[String(fields[0])] = kb / 1_048_576
    }
    guard !sizes.isEmpty else { return [:] }
    let files = try run(
      "/usr/sbin/lsof", ["-w", "-nP", "-p", sizes.keys.joined(separator: ","), "-Fn"])
    var pid = ""
    var result = [String: Double]()
    let prefix = "n" + NSHomeDirectory() + "/.lima/"
    for line in files.split(separator: "\n") {
      if line.first == "p" { pid = String(line.dropFirst()) }
      if line.hasPrefix(prefix), line.hasSuffix("/disk") {
        result[String(line.dropFirst(prefix.count).dropLast(5))] = sizes[pid]
      }
    }
    return result
  }
}
