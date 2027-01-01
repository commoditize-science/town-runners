import SwiftUI

struct RunnerSection: View {
  let store: Store
  let role: Role
  let members: [Runner]
  let show: (Runner) -> Void
  var body: some View {
    HStack {
      Label(role.title, systemImage: role.icon).font(.callout.weight(.semibold))
      Spacer()
      let active = members.filter { store.states[$0.id]?.running == true }.count
      if members.allSatisfy({ store.states[$0.id]?.running != nil }) {
        Text("\(active) of \(members.count) on").monospacedDigit().font(.caption)
      }
    }.padding(.horizontal, 6).foregroundStyle(.secondary).frame(height: 35)
    VStack(spacing: 0) {
      ForEach(members) { runner in
        let state = store.states[runner.id] ?? State()
        HStack(spacing: 10) {
          Button {
            show(runner)
          } label: {
            HStack(spacing: 8) {
              Text(runner.title).fontWeight(.medium).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
              VStack(alignment: .leading, spacing: 4) {
                if runner.vm == nil {
                  Text("Shared GPU")
                } else if state.gib > 0 {
                  Text(memory(state))
                  let fraction = min(1, (state.resident ?? 0) / Double(state.gib))
                  Capsule().fill(.quaternary).frame(width: 88, height: 4)
                    .overlay(alignment: .leading) {
                      if fraction > 0 {
                        Capsule().fill(fraction > 0.85 ? Color.orange : Color.accentColor)
                          .frame(width: 88 * fraction)
                      }
                    }
                } else {
                  Text("—")
                }
              }.font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(
                width: 97, alignment: .leading)
              if let cpu = state.cpu {
                Text(String(format: "%.1f%%", cpu)).font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary).help("CPU usage · 100% per core")
              }
              Status(state: state, pending: store.pending == runner.id).frame(
                width: 82, alignment: .leading)
              Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
            }.frame(height: 40).contentShape(.rect)
          }.buttonStyle(.plain).help("View \(runner.title) details")
          PowerSwitch(store: store, runner: runner, state: state)
        }.frame(height: 41)
          .overlay(alignment: .bottom) {
            if runner.id != members.last?.id { Divider().opacity(0.55) }
          }
      }
    }.padding(.horizontal, 12)
      .background(
        .quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  func memory(_ state: State) -> String {
    let used =
      state.resident.map { String(format: "%.1f", $0) } ?? (state.running == false ? "0" : "—")
    return "\(used) / \(state.gib) GiB"
  }
}

struct Status: View {
  let state: State
  let pending: Bool
  var body: some View {
    HStack(spacing: 6) {
      if pending {
        ProgressView().controlSize(.mini)
      } else {
        Circle().fill(
          state.safeToStop
            ? Color.green : state.running == true ? Color.orange : Color.secondary.opacity(0.5)
        ).frame(width: 7, height: 7)
      }
      Text(pending ? "Updating" : state.detail).font(.callout).lineLimit(1)
    }
  }
}

struct PowerSwitch: View {
  let store: Store
  let runner: Runner
  let state: State
  var body: some View {
    Toggle(
      runner.title,
      isOn: Binding(get: { state.running == true }, set: { store.apply([(runner, $0)]) })
    )
    .toggleStyle(.switch).labelsHidden().controlSize(.small)
    .disabled(store.pending != nil || !(state.safeToStop || state.running == false))
    .help(
      state.remote?.busy == true
        ? "A job is running"
        : runner.vm == nil ? "Toggle the native runner service" : "Start or shut down this VM")
  }
}
