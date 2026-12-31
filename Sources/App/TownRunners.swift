import SwiftUI

@main
struct TownRunners: App {
  @State private var store = Store()
  var body: some Scene {
    MenuBarExtra("Town Runners", systemImage: "server.rack") {
      Panel(store: store)
    }.menuBarExtraStyle(.window)
  }
}
