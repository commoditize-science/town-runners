import SwiftUI

struct ResourcesView: View {
  let model: ResourceStore
  let tab: SectionTab
  @Binding var selection: SectionTab
  @State private var sampler = UsageSampler()
  @State private var samples = UsageSampler.Samples()
  private var showsUsage: Bool { tab == .containers || tab == .vms }
  @State private var printers: [Resource] = []
  @State private var query = ""
  @State private var confirming: Resource?
  @State private var contentHeight: CGFloat = 180
  var body: some View {
    let items = (model.items[tab] ?? []) + printers
    let visible = items.filter {
      query.isEmpty
        || [$0.name, $0.group, $0.detail].joined(separator: " ").localizedCaseInsensitiveContains(
          query)
    }
    let groups = Dictionary(grouping: visible, by: \.group)
    let groupNames = groups.keys.sorted { left, right in
      if tab == .network {
        let order = [
          "Interfaces", "3D printers", "Bluetooth", "USB", "VPN", "Tailscale", "Active peers",
          "NAS", "Online peers", "Offline peers",
          "Saved peers",
        ]
        let a = order.firstIndex(where: { left.hasPrefix($0) }) ?? order.count
        let b = order.firstIndex(where: { right.hasPrefix($0) }) ?? order.count
        if a != b { return a < b }
      }
      if left == "Standalone" || right == "Standalone" {
        return right == "Standalone" && left != right
      }
      return left.localizedStandardCompare(right) == .orderedAscending
    }
    VStack(spacing: 12) {
      if items.count > 6 || !query.isEmpty {
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("Search " + (tab == .vms ? "VMs" : tab.rawValue.lowercased()), text: $query)
            .textFieldStyle(.plain)
          if !query.isEmpty {
            Button {
              query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain).help("Clear search")
          }
        }.padding(8).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
      }
      if let error = model.errors[tab] {
        ContentUnavailableView(
          "Unavailable", systemImage: "exclamationmark.circle", description: Text(error)
        ).frame(height: 180)
      } else if model.items[tab] == nil {
        ProgressView().controlSize(.small).frame(height: 140)
      } else if visible.isEmpty {
        ContentUnavailableView(
          query.isEmpty ? "No local " + tab.rawValue.lowercased() : "No matches", systemImage: icon
        ).frame(height: 160)
      } else {
        ScrollView {
          VStack(spacing: 16) {
            ForEach(groupNames, id: \.self) { name in
              let members = groups[name] ?? []
              HStack {
                Text(name).font(.headline).lineLimit(1)
                if tab == .network {
                  Text("\(members.count)").font(.caption.monospacedDigit()).foregroundStyle(
                    .secondary)
                }
                Spacer()
                if showsUsage {
                  let running = members.filter(\.running)
                  Text(Usage.total(running.map { samples[$0.id] }))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                }
                if tab != .network {
                  Text(
                    "\(members.filter(\.running).count) of \(members.count) "
                      + (tab == .models ? "loaded" : "on")
                  ).font(.caption).foregroundStyle(.secondary)
                }
              }
              VStack(spacing: 0) {
                let ordered = members.sorted { a, b in
                  a.running != b.running
                    ? a.running : a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                ForEach(ordered) { item in
                  row(item)
                  if item.id != ordered.last?.id { Divider() }
                }
              }.padding(.horizontal, 12).background(
                .quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14)
              ).padding(.top, -8)
            }
          }.fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) {
              $0.size.height
            } action: {
              contentHeight = ceil($0)
            }
        }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(
          height: min(
            contentHeight, max(170, min(470, (NSScreen.main?.visibleFrame.height ?? 800) - 340))))
      }
      if let error = model.actionError[tab] {
        Text(error).font(.callout).foregroundStyle(.orange).lineLimit(3).help(error)
      }
    }
    .task {
      guard tab == .network, let listener = PrinterAnnouncements() else { return }
      while !Task.isCancelled {
        let seen = listener.read()
        if !seen.isEmpty || !printers.isEmpty { printers = seen }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
    .task(id: model.updated[tab]) {
      guard showsUsage else { return }
      let targets = Set(items.filter(\.running).map(\.id))
      let result = await sampler.read(targets)
      if !Task.isCancelled { samples = result }
    }
    .task(id: tab) {
      while !Task.isCancelled {
        await model.reload(tab)
        do { try await Task.sleep(for: .seconds(showsUsage ? 5 : 10)) } catch { return }
      }
    }
  }

  private var icon: String {
    tab == .network
      ? "network" : tab == .models ? "cpu" : tab == .containers ? "shippingbox" : "desktopcomputer"
  }

  private func symbol(_ item: Resource) -> String {
    guard tab == .network else { return icon }
    switch item.group {
    case "3D printers": return "printer"
    case "Bluetooth": return "antenna.radiowaves.left.and.right"
    case "USB": return "cable.connector"
    default: return item.group.hasPrefix("NAS · ") ? "externaldrive.connected.to.line.below" : icon
    }
  }

  private func row(_ item: Resource) -> some View {
    HStack(spacing: 10) {
      Image(
        systemName: symbol(item)
      ).foregroundStyle(.secondary).frame(width: 18)
      VStack(alignment: .leading, spacing: 3) {
        Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(item.name)
        Text(item.detail).foregroundStyle(.secondary).font(.caption).lineLimit(1).truncationMode(
          .middle
        ).help(item.detail)
      }
      Spacer(minLength: 2)
      if showsUsage && item.running && confirming?.id != item.id {
        UsageView(usage: samples[item.id])
      }
      if model.pending == item.id {
        ProgressView().controlSize(.small)
      } else if let owner = item.owner {
        Circle().fill(item.running ? Color.green : .secondary.opacity(0.5)).frame(
          width: 7, height: 7)
        Button(owner.rawValue + " ›") { selection = owner }.buttonStyle(.link).help(
          "Managed in " + owner.rawValue)
      } else if let blocked = item.blocked {
        if tab == .network {
          Circle().fill(item.running ? Color.green : .secondary.opacity(0.5)).frame(
            width: 7, height: 7)
        }
        Text(blocked).font(.caption).foregroundStyle(.secondary).fixedSize()
      } else if confirming?.id == item.id && item.running {
        Button("Cancel") { confirming = nil }
        Button("Stop VM", role: .destructive) {
          confirming = nil
          model.change(item, tab: tab)
        }
      } else {
        HStack(spacing: 5) {
          Circle().fill(item.running ? Color.green : .secondary.opacity(0.5)).frame(
            width: 7, height: 7)
          Text(tab == .models && item.running ? "Loaded" : item.running ? "On" : "Off").font(
            .callout)
        }
        Toggle(
          item.name,
          isOn: Binding(
            get: { item.running },
            set: { on in
              if tab == .vms && !on {
                confirming = item
              } else {
                confirming = nil
                model.change(item, tab: tab)
              }
            })
        ).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(model.pending != nil)
          .help(
            tab == .models
              ? (item.running ? "Unload from memory" : "Load into memory") : "Toggle " + item.name)
      }
    }.frame(minHeight: 52)
  }
}
