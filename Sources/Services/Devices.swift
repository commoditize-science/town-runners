import Darwin
import Foundation

extension NetworkInventory {
  static func usb(_ raw: String) -> [Resource] {
    guard
      let root = try? PropertyListSerialization.propertyList(from: Data(raw.utf8), format: nil)
        as? [String: Any]
    else { return [] }
    var rows = [Resource]()
    func visit(_ node: [String: Any]) {
      if node["IOObjectClass"] as? String == "IOUSBHostDevice",
        let name = node["IORegistryEntryName"] as? String,
        let id = node["IORegistryEntryID"] as? NSNumber
      {
        rows.append(
          Resource(
            id: .network("USB", id.stringValue), name: name, group: "USB",
            detail: "USB device", running: true, blocked: "Connected"))
      }
      for child in node["IORegistryEntryChildren"] as? [[String: Any]] ?? [] { visit(child) }
    }
    visit(root)
    return rows
  }

  static func bluetooth(_ raw: String) -> [Resource] {
    guard let root = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
      let info = root["SPBluetoothDataType"] as? [[String: Any]],
      let connected = info.first?["device_connected"] as? [[String: [String: Any]]]
    else { return [] }
    return connected.enumerated().compactMap { index, entry in
      guard let (name, details) = entry.first else { return nil }
      let kind = details["device_minorType"] as? String ?? "Bluetooth device"
      let battery = details["device_batteryLevelMain"] as? String
      return Resource(
        id: .network("Bluetooth", name + String(index)), name: name, group: "Bluetooth",
        detail: kind + (battery.map { " · Battery " + $0 } ?? ""), running: true,
        blocked: "Connected")
    }
  }
}

/// Listen for Bambu Lab multicast announcements only while the Network view is visible.
final class PrinterAnnouncements {
  private let fd: Int32
  private var recent = [String: (Resource, Date)]()

  init?() {
    let socketFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard socketFD >= 0 else { return nil }
    var reuse: Int32 = 1
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(2021).bigEndian
    var membership = ip_mreq(
      imr_multiaddr: in_addr(s_addr: inet_addr("239.255.255.250")),
      imr_interface: in_addr(s_addr: INADDR_ANY))
    guard setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &reuse, 4) == 0,
      setsockopt(socketFD, SOL_SOCKET, SO_REUSEPORT, &reuse, 4) == 0,
      withUnsafePointer(
        to: &address,
        { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
          }
        }) == 0,
      setsockopt(
        socketFD, IPPROTO_IP, IP_ADD_MEMBERSHIP, &membership, socklen_t(MemoryLayout<ip_mreq>.size))
        == 0
    else {
      close(socketFD)
      return nil
    }
    fd = socketFD
  }

  deinit { close(fd) }

  func read() -> [Resource] {
    var buffer = [UInt8](repeating: 0, count: 4096)
    let now = Date()
    recent = recent.filter { now.timeIntervalSince($0.value.1) < 60 }
    for _ in 0..<32 {
      var sender = sockaddr_in()
      var length = socklen_t(MemoryLayout<sockaddr_in>.size)
      let count = withUnsafeMutablePointer(to: &sender) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          recvfrom(fd, &buffer, buffer.count, MSG_DONTWAIT, $0, &length)
        }
      }
      guard count > 0 else { break }
      let ip = withUnsafeBytes(of: sender.sin_addr.s_addr) {
        $0.map(String.init).joined(separator: ".")
      }
      if recent[ip] != nil || recent.count < 64,
        let row = Self.parse(String(decoding: buffer.prefix(count), as: UTF8.self), source: ip)
      {
        recent[ip] = (row, now)
      }
    }
    return recent.values.map { $0.0 }
  }

  static func parse(_ packet: String, source: String) -> Resource? {
    guard packet.hasPrefix("NOTIFY ") || packet.hasPrefix("HTTP/1.1 200") else { return nil }
    var fields = [String: String]()
    for line in packet.split(whereSeparator: \.isNewline) {
      let pair = line.split(separator: ":", maxSplits: 1)
      guard pair.count == 2 else { continue }
      fields[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
    }
    guard (fields["nt"] ?? fields["st"])?.lowercased() == "urn:bambulab-com:device:3dprinter:1",
      fields["nts"] != "ssdp:byebye", let model = fields["devmodel.bambu.com"], !model.isEmpty
    else { return nil }
    let name = fields["devname.bambu.com"] ?? ""
    return Resource(
      id: .network("3D printers", source),
      name: name.isEmpty ? "Bambu Lab" : String(name.prefix(64)),
      group: "3D printers", detail: "Bambu Lab · " + model.prefix(24) + " · " + source,
      running: true, blocked: "Seen on LAN")
  }
}
