import SwiftUI

struct RunnerDetail: View {
  let store: Store
  let runner: Runner
  var body: some View {
    let state = store.states[runner.id] ?? State()
    HStack {
      Label(runner.role.title, systemImage: runner.role.icon).font(.headline)
      Spacer()
      Status(state: state, pending: store.pending == runner.id)
      PowerSwitch(store: store, runner: runner, state: state)
    }
    VStack(alignment: .leading, spacing: 12) {
      LabeledContent("GitHub", value: state.remote?.status.capitalized ?? "Unverified")
      LabeledContent("Runner group", value: runner.group)
      LabeledContent("Host", value: runner.vm ?? "This Mac")
      if runner.vm != nil {
        Divider()
        LabeledContent("Virtual CPUs", value: state.cpus > 0 ? String(state.cpus) : "—")
        LabeledContent("Configured memory", value: state.gib > 0 ? "\(state.gib) GiB" : "—")
        LabeledContent(
          "Resident memory", value: state.resident.map { String(format: "%.2f GiB", $0) } ?? "—")
      } else {
        Text(
          "Runs directly on this Mac. Switching it off stops the runner service and leaves the GPU available to other apps."
        )
        .foregroundStyle(.secondary).font(.callout)
      }
      if let repos = runner.repositories {
        LabeledContent("Repositories", value: repos.joined(separator: ", "))
      }
      Divider()
      Text("GitHub labels").font(.headline)
      Text(state.remote?.labels?.map(\.name).joined(separator: "  ·  ") ?? "Unavailable")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.textSelection(.enabled).padding(16)
      .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
    if state.remote?.busy == true {
      Label("Power controls are locked while a job is running.", systemImage: "lock").font(.callout)
    } else if store.wake {
      Label("Queued jobs can wake this runner.", systemImage: "bolt.horizontal").font(.callout)
        .foregroundStyle(.secondary)
    }
  }
}
