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
    PresetStrip(running: complete ? running : nil, apply: store.preset)
      .disabled(store.pending != nil || store.states.isEmpty)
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

struct PresetStrip: View {
  let running: Set<String>?
  let apply: (Preset) -> Void

  var body: some View {
    HStack(spacing: 2) {
      ForEach(Preset.allCases, id: \.self) { mode in
        let selected = running == Set(mode.members.map(\.id))
        Button { apply(mode) } label: {
          HStack(spacing: 5) {
            Image(systemName: mode.symbol)
              .foregroundStyle(selected ? Color.accentColor : Color.primary)
            Text(mode.rawValue)
              .foregroundStyle(.primary)
          }
          .font(.system(size: 13, weight: selected ? .semibold : .medium))
          .lineLimit(1)
          .frame(maxWidth: .infinity, minHeight: 32)
          .contentShape(.capsule)
        }
        .buttonStyle(PresetStyle(selected: selected))
        .help(mode.hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(4)
    .background(.primary.opacity(0.08), in: .capsule)
  }
}

private struct PresetStyle: ButtonStyle {
  let selected: Bool
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background {
        if selected {
          Capsule().fill(Color(nsColor: .controlBackgroundColor))
            .shadow(color: .black.opacity(0.13), radius: 1, y: 1)
        }
        if configuration.isPressed { Capsule().fill(.primary.opacity(0.1)) }
      }
      .opacity(enabled ? 1 : 0.75)
  }
}
