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
    LastWake(record: store.wakeHistory[runner.id])
    VStack(alignment: .leading, spacing: 12) {
      DetailField("GitHub", value: state.remote?.status.capitalized ?? "Unverified")
      DetailField("Runner group", value: runner.group)
      DetailField("Host", value: runner.vm ?? "This Mac")
      if runner.vm != nil {
        Divider()
        DetailField("Virtual CPUs", value: state.cpus > 0 ? String(state.cpus) : "—")
        DetailField("Configured memory", value: state.gib > 0 ? "\(state.gib) GiB" : "—")
        DetailField(
          "Resident memory", value: state.resident.map { String(format: "%.2f GiB", $0) } ?? "—")
      } else {
        Text(
          "Stopping this runner leaves the GPU available to other apps."
        )
        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      }
      if let repos = runner.repositories {
        DetailField("Repositories", value: repos.joined(separator: ", "))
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

private struct DetailField: View {
  let title: String
  let value: String
  init(_ title: String, value: String) {
    self.title = title
    self.value = value
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(title).foregroundStyle(.secondary).fixedSize()
      Spacer(minLength: 0)
      Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct LastWake: View {
  let record: WakeRecord?
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Label("Last Smart Wake", systemImage: "bolt.horizontal.fill").font(.headline)
        Spacer()
        if let url = record?.source.runURL {
          Link(destination: url) {
            Label("View run", systemImage: "arrow.up.right.square")
          }.font(.callout)
        }
      }
      if let record {
        DetailField("Repository", value: record.source.repository)
        DetailField("Workflow", value: record.source.workflow)
        if let job = record.source.job { DetailField("Job", value: job) }
        DetailField("Started", value: record.date.formatted(date: .abbreviated, time: .standard))
      } else {
        Text("No automatic wake recorded yet.").font(.callout).foregroundStyle(.secondary)
      }
    }.textSelection(.enabled).padding(14)
      .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
  }
}
