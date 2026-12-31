import ServiceManagement
import SwiftUI

struct AutomationView: View {
  @Bindable var store: Store
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        Label("Auto-sleep", systemImage: "moon.zzz").font(.headline)
        Picker("Idle time", selection: $store.minutes) {
          Text("Off").tag(0)
          ForEach([15, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
        Text("Stops idle runners and shuts down their VMs. Busy and unverified runners stay on.")
          .font(.callout).foregroundStyle(.secondary)
      }
      Divider()
      VStack(alignment: .leading, spacing: 6) {
        Toggle(isOn: $store.wake) {
          Label("Smart wake", systemImage: "bolt.horizontal").font(.headline)
        }
        Text(
          "Starts matching runners for queued jobs, even after Sleep. Checks can take several minutes."
        )
        .font(.callout).foregroundStyle(.secondary)
        if store.wake {
          Text(store.queueStatus).font(.caption).foregroundStyle(.secondary)
        }
      }
      Divider()
      Toggle(isOn: Binding(get: { store.login }, set: store.toggleLogin)) {
        Label("Launch at login", systemImage: "power").font(.headline)
      }
      if store.loginStatus == .requiresApproval || store.loginError != nil {
        Text(store.loginError ?? "Allow TownRunners in System Settings to finish setup.")
          .font(.callout).foregroundStyle(.orange)
        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
      }
      Text("Automation runs while Town Runners is open and this Mac is awake.").foregroundStyle(
        .secondary
      ).font(.callout)
    }.toggleStyle(.switch).fixedSize(horizontal: false, vertical: true)
      .task {
        while !Task.isCancelled {
          store.refreshLogin()
          do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
      }
      .disabled(store.pending != nil)
  }
}
