import SwiftUI

struct GroupIcon: View {
  let group: ProcessGroup
  @State private var image: NSImage?
  private var symbol: String {
    switch group.id.destination {
    case .vms: "desktopcomputer"
    case .runners: "server.rack"
    case .stacks: "terminal"
    case .containers: "shippingbox"
    case .models: "cpu"
    default:
      switch group.id.name {
      case "fseventsd": "folder"
      case "WindowServer": "macwindow"
      case "backupd": "clock.arrow.circlepath"
      case "Spotlight": "magnifyingglass"
      case "multipass", "node", "python3": "terminal"
      default: "gearshape.2"
      }
    }
  }

  var body: some View {
    Group {
      if let image {
        Image(nsImage: image).resizable().scaledToFit()
      } else {
        Image(systemName: symbol).foregroundStyle(.secondary)
      }
    }.frame(width: 16, height: 16).accessibilityHidden(true)
      .task(id: group.id) {
        if group.members.contains(where: { $0.app != nil }) {
          let pids = Set(group.members.map { pid_t($0.id) })
          image =
            NSWorkspace.shared.runningApplications.first {
              pids.contains($0.processIdentifier) && $0.activationPolicy == .regular
            }?.icon
        }
      }
  }
}

struct UsageCard: View {
  let sample: MacSample
  let memory: Bool
  let choose: (ProcessGroup.Owner) -> Void
  @State private var details = false
  private var title: String { memory ? "Memory" : "CPU" }
  private var tint: Color { memory ? .blue : .orange }
  private var state: String { memory ? sample.pressure : sample.thermal }
  private var value: Double? { memory ? sample.usedGiB : sample.cpu }
  private var total: Double {
    memory ? Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 : 100
  }
  private var parts: [Double] { memory ? sample.ramParts : sample.cpuParts }
  private var labels: [String] {
    memory ? ["App memory", "Wired", "Compressed"] : ["User", "System", "Idle"]
  }
  private func number(_ value: Double) -> String {
    String(format: memory ? "%.1f GiB" : "%.1f%%", value)
  }

  var body: some View {
    let top = sample.groups.sorted {
      let a = memory ? $0.usage.mib : $0.usage.cpu
      let b = memory ? $1.usage.mib : $1.usage.cpu
      return a == b ? $0.id.name < $1.id.name : a > b
    }.prefix(4)
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label(title, systemImage: memory ? "memorychip" : "cpu").font(.callout.weight(.medium))
        Spacer()
        Button(details ? "Top apps" : "Details") { details.toggle() }
          .buttonStyle(.borderless).font(.caption)
      }
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value.map(number) ?? "—").font(.system(size: 23, weight: .semibold, design: .rounded))
          .monospacedDigit()
        if memory {
          Text(String(format: "/ %.0f", total)).font(.caption).foregroundStyle(.secondary)
        }
      }
      GeometryReader { geo in
        Capsule().fill(.quaternary).overlay(alignment: .leading) {
          Capsule().fill(tint).frame(width: geo.size.width * min(1, max(0, (value ?? 0) / total)))
        }
      }.frame(height: 5)
      VStack(spacing: 0) {
        if details {
          ForEach(labels.indices, id: \.self) { index in
            HStack {
              Text(labels[index]).foregroundStyle(.secondary)
              Spacer()
              Text(parts.indices.contains(index) ? number(parts[index]) : "—").monospacedDigit()
            }.frame(height: 24)
          }
          HStack {
            Text(memory ? "Available" : "Logical cores").foregroundStyle(.secondary)
            Spacer()
            Text(
              memory
                ? value.map { number(max(0, total - $0)) } ?? "—"
                : String(ProcessInfo.processInfo.activeProcessorCount))
          }.frame(height: 24)
        } else {
          ForEach(top) { group in
            Button {
              choose(group.id)
            } label: {
              HStack(spacing: 5) {
                GroupIcon(group: group)
                Text(group.displayName).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(
                  memory ? (group.estimated ? "≈" : "") + group.usage.ramText : group.usage.cpuText
                )
                .monospacedDigit().fixedSize().fontWeight(.medium)
              }.frame(height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Show processes for " + group.displayName)
          }
        }
      }.font(.callout).frame(height: 96, alignment: .top)
      Divider()
      HStack(spacing: 5) {
        Text(memory ? "Pressure" : "Thermal").foregroundStyle(.secondary)
        Spacer()
        Circle().fill(
          state == "Normal"
            ? Color.green : state == "Critical" ? .red : state == "Unknown" ? .secondary : .orange
        ).frame(width: 6, height: 6)
        Text(state)
      }.font(.caption)
    }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
  }
}
