import SwiftUI

struct Overview: View {
  let store: Store
  var active: [Runner] { Runner.fleet.filter { store.states[$0.id]?.running == true } }
  var body: some View {
    let running = Set(active.map(\.id))
    let vms = active.filter { $0.vm != nil }
    let usage = vms.compactMap { store.states[$0.id]?.resident }
    let busy = active.filter { store.states[$0.id]?.remote?.busy == true }.count
    let complete = Runner.fleet.allSatisfy { store.states[$0.id]?.running != nil }
    HStack(spacing: 0) {
      metric(
        "Running", complete ? "\(active.count) / \(Runner.fleet.count)" : "—", "server.rack", .blue)
      Divider().frame(height: 34)
      metric(
        "In use",
        store.states.isEmpty || active.contains(where: { store.states[$0.id]?.remote == nil })
          ? "—" : "\(busy)", "waveform.path.ecg", .orange)
      Divider().frame(height: 34)
      metric(
        "VM memory",
        !complete || usage.count != vms.count
          ? "—" : String(format: "%.1f GiB", usage.reduce(0, +)), "memorychip", .teal
      )
      .help("Resident memory across running VMs")
    }
    if !store.saved.isEmpty {
      Label(
        String(format: "≈ %.1f GiB released this session", store.saved.values.reduce(0, +)),
        systemImage: "leaf.fill"
      )
      .font(.caption).foregroundStyle(.secondary)
    }
    GlassEffectContainer {
      HStack(spacing: 2) {
        ForEach(Preset.allCases, id: \.self) { mode in
          let selected = complete && Set(mode.members.map(\.id)) == running
          Button {
            store.preset(mode)
          } label: {
            HStack(spacing: 5) {
              Image(systemName: mode.symbol)
              Text(mode.rawValue)
            }.font(.callout.weight(.medium)).lineLimit(1)
              .frame(maxWidth: .infinity, minHeight: 32)
              .background { if selected { Capsule().fill(Color.accentColor.opacity(0.18)) } }
              .foregroundStyle(selected ? Color.accentColor : Color.primary)
              .contentShape(.capsule)
          }.buttonStyle(.plain).help(mode.hint)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.padding(4).background {
        Capsule().fill(.clear).glassEffect(.regular, in: .capsule)
      }
    }.disabled(store.pending != nil || store.states.isEmpty)
  }

  func metric(_ label: String, _ value: String, _ symbol: String, _ color: Color) -> some View {
    VStack(spacing: 4) {
      HStack(spacing: 4) {
        Image(systemName: symbol).foregroundStyle(color)
        Text(label).foregroundStyle(.secondary)
      }.font(.callout)
      Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
        .contentTransition(.numericText())
    }.frame(maxWidth: .infinity)
  }
}
