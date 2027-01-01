import Foundation
import Testing

@testable import TownRunners

@Test func connectedDevices() throws {
  let raw =
    #"{"SPBluetoothDataType":[{"device_connected":[{"Keys":{"device_minorType":"Keyboard","device_batteryLevelMain":"81%"}}],"device_not_connected":[{"Speaker":{}}]}]}"#
  let devices = NetworkInventory.bluetooth(raw)
  #expect(devices.count == 1)
  #expect(devices.first?.detail.contains("81%") == true)
  let tree = [
    "IORegistryEntryChildren": [
      [
        "IOObjectClass": "IOUSBHostDevice", "IORegistryEntryID": 123,
        "IORegistryEntryName": "Camera",
      ]
    ]
  ]
  let data = try PropertyListSerialization.data(fromPropertyList: tree, format: .xml, options: 0)
  #expect(NetworkInventory.usb(String(decoding: data, as: UTF8.self)).first?.name == "Camera")
}

@Test func printerNotice() {
  let packet =
    "NOTIFY * HTTP/1.1\r\nNT: urn:bambulab-com:device:3dprinter:1\r\nDevName.bambu.com: Studio\r\nDevModel.bambu.com: Example\r\nLocation: 192.0.2.7\r\n"
  let row = PrinterAnnouncements.parse(packet, source: "192.0.2.5")
  #expect(row?.name == "Studio")
  #expect(row?.detail.contains("192.0.2.5") == true)
  #expect(PrinterAnnouncements.parse(packet + "NTS: ssdp:byebye\r\n", source: "192.0.2.5") == nil)
  #expect(PrinterAnnouncements.parse("unrelated data", source: "192.0.2.5") == nil)
}

@Test func nearbyPrinter() async throws {
  guard ProcessInfo.processInfo.environment["TOWN_PRINTER_LOCAL"] == "1" else { return }
  let listener = try #require(PrinterAnnouncements())
  for _ in 0..<30 {
    if !listener.read().isEmpty {
      print("Verified local printer announcement")
      return
    }
    try await Task.sleep(for: .seconds(1))
  }
  Issue.record("No printer announcement in the last 30 seconds")
}
