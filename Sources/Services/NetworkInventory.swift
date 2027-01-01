import Foundation

enum NetworkInventory {
  static func list(run: Fleet.Execute) throws -> [Resource] {
    let ports = (try? run("/usr/sbin/networksetup", ["-listallhardwareports"])) ?? ""
    let nwi = try run("/usr/sbin/scutil", ["--nwi"])
    var rows = interfaces(nwi, ports: ports)
    let vpn = try run("/usr/sbin/scutil", ["--nc", "list"])
    rows += tunnels(vpn)
    let mounts = try run("/sbin/mount", ["-t", "smbfs,nfs,afpfs,webdav"])
    rows += shares(mounts)
    let paths = [
      "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale",
      "/usr/local/bin/tailscale",
    ]
    if let cli = paths.first(where: FileManager.default.isExecutableFile(atPath:)) {
      do {
        rows += try tailscale(run(cli, ["status", "--json"]))
      } catch {
        rows.append(row("Tailscale", "Backend", "Peer status unavailable", "Unknown", false))
      }
    }
    if let raw = try? run("/usr/sbin/ioreg", ["-p", "IOUSB", "-a"]) { rows += usb(raw) }
    if let raw = try? run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]) {
      rows += bluetooth(raw)
    }
    return rows
  }

  private static func row(
    _ group: String, _ name: String, _ detail: String, _ status: String, _ active: Bool = true,
    key: String? = nil
  ) -> Resource {
    Resource(
      id: .network(group, key ?? name), name: name, group: group, detail: detail, running: active,
      blocked: status)
  }

  static func interfaces(_ raw: String, ports: String) -> [Resource] {
    var names = [String: String]()
    var label = ""
    for line in ports.components(separatedBy: "\n") {
      if line.hasPrefix("Hardware Port: ") { label = String(line.dropFirst(15)) }
      if line.hasPrefix("Device: ") { names[String(line.dropFirst(8))] = label }
    }
    var device = ""
    var addresses = [String: [String]]()
    for line in raw.components(separatedBy: "\n") {
      if line.contains(": flags"), let token = line.split(separator: " ").first {
        device = String(token)
      } else if line.contains("address "), !device.isEmpty,
        let address = line.split(separator: " ").last
      {
        addresses[device, default: []].append(String(address))
      }
    }
    return addresses.map { id, values in
      row(
        "Interfaces", names[id] ?? id, ([id] + values).joined(separator: " · "), "Active", key: id)
    }
  }

  static func tunnels(_ raw: String) -> [Resource] {
    raw.components(separatedBy: "\n").compactMap { line in
      guard
        let status = line.firstMatch(of: /\((Connected|Connecting|Disconnecting|Disconnected)\)/),
        let name = line.split(separator: "\"").dropFirst().first
      else { return nil }
      let key = line[status.range.upperBound...].split(separator: " ").first
      return row(
        "VPN", String(name), "macOS network service", String(status.1), status.1 == "Connected",
        key: key.map(String.init))
    }
  }

  static func shares(_ raw: String) -> [Resource] {
    raw.components(separatedBy: "\n").compactMap { line in
      guard let split = line.range(of: " on ", options: .backwards),
        let options = line.range(of: " (", options: .backwards),
        split.upperBound < options.lowerBound
      else { return nil }
      let path = String(line[split.upperBound..<options.lowerBound])
      let source = String(line[..<split.lowerBound])
      let kind = line[options.upperBound...].prefix { $0 != "," && $0 != ")" }
      let host =
        source.replacingOccurrences(of: "^[a-z]+://|^//", with: "", options: .regularExpression)
        .split(separator: "/").first?.split(separator: "@").last.map(String.init) ?? "Server"
      let proto =
        ["smbfs": "SMB", "afpfs": "AFP", "nfs": "NFS", "webdav": "WebDAV"][String(kind)] ?? "Share"
      let server = host.trimmingCharacters(in: CharacterSet(charactersIn: ":."))
        .replacingOccurrences(of: "._smb._tcp.", with: ".")
      let mount = URL(fileURLWithPath: path).lastPathComponent
      let backup = path.hasPrefix("/Volumes/.timemachine/")
      return row(
        "NAS · " + server, mount, backup ? proto + " · Time Machine" : proto + " · " + path,
        "Mounted", key: path)
    }
  }

  static func tailscale(_ raw: String) throws -> [Resource] {
    struct Status: Decodable {
      struct Peer: Decodable {
        let HostName: String
        let TailscaleIPs: [String]?
        let OS: String?
        let Online: Bool?
        let Active: Bool?
        let CurAddr: String?
        let ExitNode: Bool?
      }
      let BackendState: String
      let Peer: [String: Peer]?
    }
    // The CLI may print a version warning before its JSON.
    guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end else {
      throw Failure("Missing Tailscale status.")
    }
    let state = try JSONDecoder().decode(Status.self, from: Data(raw[start...end].utf8))
    let live = state.BackendState == "Running"
    var rows = [
      row(
        "Tailscale", "Backend", live ? "Local Tailscale service" : "Peer list may be out of date",
        state.BackendState, live)
    ]
    for (id, peer) in state.Peer ?? [:] {
      let active = live && peer.Active == true
      let online = live && peer.Online == true
      let route = active ? ((peer.CurAddr ?? "").isEmpty ? "Relayed" : "Direct") : nil
      let detail = [
        peer.OS, peer.TailscaleIPs?.first, route, peer.ExitNode == true && live ? "Exit node" : nil,
      ].compactMap { $0 }.joined(separator: " · ")
      let group =
        active ? "Active peers" : online ? "Online peers" : live ? "Offline peers" : "Saved peers"
      rows.append(
        row(
          group, peer.HostName, detail,
          active ? "Active" : online ? "Online" : live ? "Offline" : "Saved", active || online,
          key: id))
    }
    return rows
  }
}
