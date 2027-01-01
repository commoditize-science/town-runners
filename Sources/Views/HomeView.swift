import SwiftUI

@MainActor @Observable final class HomeStore {
  private let monitor = SystemMonitor()
  var sample: MacSample?
  var refreshing = false
  var failed = false

  func refresh() async {
    guard !refreshing else { return }
    refreshing = true
    defer { refreshing = false }
    do {
      sample = try await monitor.sample()
      failed = false
    } catch { failed = true }
  }
}

struct HomeView: View {
  let model: HomeStore
  @Binding var section: SectionTab
  @State private var selected: ProcessGroup.Owner?
  @AppStorage("homeSortByRAM") private var byRAM = false
  private let capacity = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

  var body: some View {
    VStack(spacing: 14) {
      if let sample = model.sample {
        HStack {
          Text(sample.chip).font(.headline)
          Spacer()
          Text(
            "\(ProcessInfo.processInfo.activeProcessorCount) cores  ·  \(Int(capacity)) GiB  ·  macOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)"
          ).foregroundStyle(.secondary).font(.callout)
        }
        HStack(spacing: 10) {
          UsageCard(sample: sample, memory: false) {
            byRAM = false
            selected = $0
          }
          UsageCard(sample: sample, memory: true) {
            byRAM = true
            selected = $0
          }
        }
        breakdown(sample)
        HStack {
          Text("CPU per core  ·  ≈ Estimated RAM").help(
            "The CPU card shows total capacity. Rows use 100% per core. RAM uses physical footprint when available, otherwise resident memory."
          )
          Spacer()
          if let swap = sample.swapGiB { Text(String(format: "Swap  %.1f GiB", swap)) }
        }.font(.caption).foregroundStyle(.secondary)
      } else if !model.failed {
        ProgressView().controlSize(.small).frame(height: 180)
      }
      if model.failed { Text("Couldn’t refresh Mac usage.").foregroundStyle(.orange) }
    }
    .task {
      while !Task.isCancelled {
        await model.refresh()
        do { try await Task.sleep(for: .milliseconds(model.sample?.cpu == nil ? 500 : 3000)) } catch
        { return }
      }
    }
  }

  private func breakdown(_ sample: MacSample) -> some View {
    let chosen = sample.groups.first { $0.id == selected }
    let ranked = sample.groups.sorted {
      let a = byRAM ? $0.usage.mib : $0.usage.cpu
      let b = byRAM ? $1.usage.mib : $1.usage.cpu
      return a == b ? $0.id.name < $1.id.name : a > b
    }
    let height = min(204, max(102, (NSScreen.main?.visibleFrame.height ?? 800) - 555))
    return VStack(spacing: 6) {
      HStack {
        if let chosen {
          Button {
            selected = nil
          } label: {
            Image(systemName: "chevron.left")
          }.buttonStyle(.borderless).help("All apps and services")
          Text(chosen.displayName).lineLimit(1).font(.headline)
          if let destination = chosen.id.destination {
            Button(destination.rawValue + " ›") { section = destination }.buttonStyle(.link)
          }
        } else {
          Text("Apps & services").font(.headline)
        }
        Spacer(minLength: 2)
        sortButton("CPU", ram: false)
        sortButton("RAM", ram: true)
      }.padding(.horizontal, 12)
      ScrollView {
        LazyVStack(spacing: 0) {
          if let chosen {
            let processes = chosen.members.sorted {
              byRAM ? $0.usage.mib > $1.usage.mib : $0.usage.cpu > $1.usage.cpu
            }
            ForEach(processes) { process in
              line(
                process.name, note: "PID " + String(process.id), usage: process.usage,
                group: nil, estimated: process.estimated)
              if process.id != processes.last?.id { Divider() }
            }
          } else {
            ForEach(ranked) { group in
              Button {
                selected = group.id
              } label: {
                line(
                  group.displayName,
                  note: group.members.count > 1 ? String(group.members.count) : "",
                  usage: group.usage, group: group, estimated: group.estimated)
              }.buttonStyle(.plain).help("View processes for " + group.id.name)
              if group.id != ranked.last?.id { Divider() }
            }
          }
        }.padding(.horizontal, 12)
      }.id(chosen?.id).scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
        .frame(height: height).background(
          .quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }
  }

  private func line(
    _ name: String, note: String, usage: Usage, group: ProcessGroup?, estimated: Bool
  ) -> some View {
    HStack {
      if let group {
        GroupIcon(group: group)
        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(
          .tertiary)
      }
      Text(name).lineLimit(1).truncationMode(.middle)
      if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize() }
      Spacer(minLength: 2)
      heat(usage.cpuText, amount: usage.cpu / 200, tint: .orange, width: 78)
      heat(
        (estimated ? "≈" : "") + usage.ramText, amount: usage.mib / (capacity * 1024 * 0.12),
        tint: .blue, width: 88)
    }.frame(height: 33).monospacedDigit().contentShape(Rectangle())
  }

  private func heat(_ text: String, amount: Double, tint: Color, width: CGFloat) -> some View {
    Text(text).font(.callout.monospacedDigit()).padding(.horizontal, 6)
      .frame(width: width, height: 24, alignment: .trailing)
      .background(
        tint.opacity(min(1, max(0, amount)) * 0.23), in: RoundedRectangle(cornerRadius: 6))
  }

  private func sortButton(_ title: String, ram: Bool) -> some View {
    Button {
      byRAM = ram
    } label: {
      HStack(spacing: 4) {
        if ram == byRAM { Image(systemName: "chevron.down").font(.caption2.bold()) }
        Text(title)
      }.font(.caption.weight(.semibold)).foregroundStyle(
        ram == byRAM ? Color.accentColor : .secondary
      )
      .frame(width: ram ? 88 : 78, alignment: .trailing).contentShape(Rectangle())
    }.buttonStyle(.plain).help("Sort by " + title)
  }

}
