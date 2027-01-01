import SwiftUI

struct Panel: View {
  let store: Store
  @AppStorage("dashboardSection") private var section: SectionTab = .home
  @State private var home = HomeStore()
  var showingStacks: Bool { section == .stacks }
  var local: Bool { section != .runners }
  var refreshing: Bool {
    if section == .home { return home.refreshing }
    if showingStacks { return store.stacks.checking }
    if local { return store.resources.checking.contains(section) }
    return store.refreshing
  }
  @State private var settings = false
  @State private var selected: Runner?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var root: Bool { selected == nil && !settings }
  func navigate(_ next: Runner? = nil, automation: Bool = false) {
    withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) {
      selected = next
      settings = automation
    }
  }

  var body: some View {
    VStack(spacing: 14) {
      HStack(spacing: 10) {
        if !root {
          Button {
            navigate()
          } label: {
            Image(systemName: "chevron.left").frame(width: 30, height: 30)
          }
          .buttonStyle(PanelButton()).help("Back to runners").keyboardShortcut(.cancelAction)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(selected?.title ?? (settings ? "Automation" : "Town Runners"))
            .font(.system(size: 19, weight: .semibold, design: .rounded))
          Text(selected?.id ?? section.subtitle)
            .font(.callout).foregroundStyle(
              .secondary
            )
            .lineLimit(1).textSelection(.enabled)
        }
        Spacer()
        Group {
          HStack(spacing: 8) {
            if root {
              Button {
                section = .home
              } label: {
                Label("Home", systemImage: section == .home ? "house.fill" : "house")
                  .foregroundStyle(section == .home ? Color.accentColor : .primary)
              }.buttonStyle(.borderless).help("Mac overview")
            }
            Button {
              if section == .home {
                Task { await home.refresh() }
                return
              }
              if showingStacks {
                store.stacks.error = ""
                Task { await store.stacks.reload() }
                return
              }
              if local {
                let tab = section
                store.resources.actionError[tab] = nil
                Task { await store.resources.reload(tab) }
                return
              }
              store.message = ""
              Task { await store.refresh() }
            } label: {
              Image(systemName: "arrow.clockwise").frame(width: 30, height: 30)
                .symbolEffect(
                  .rotate,
                  isActive: refreshing && !reduceMotion)
            }.help("Refresh").disabled(
              refreshing
                || (showingStacks
                  ? store.stacks.changing != nil
                  : local ? store.resources.pending != nil : store.pending != nil)
            )
            if !settings && !local {
              Button {
                navigate(automation: true)
              } label: {
                Image(systemName: "gearshape").frame(width: 30, height: 30)
              }.help("Automation settings")
            }
          }.buttonStyle(PanelButton())
        }
      }
      if root {
        SectionPicker(selection: $section).frame(maxWidth: .infinity)
      }
      if section == .home {
        HomeView(model: home, section: $section)
      } else if showingStacks {
        StacksView(model: store.stacks)
      } else if local {
        ResourcesView(model: store.resources, tab: section, selection: $section).id(section)
      } else if Runner.fleet.isEmpty {
        ContentUnavailableView {
          Label("Set up your runners", systemImage: "server.rack")
        } description: {
          Text("Add a valid profile.json to the configuration folder, then reopen Town Runners.")
        } actions: {
          Button("Open configuration folder") {
            try? FileManager.default.createDirectory(
              at: Profile.directory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Profile.directory)
          }
        }.frame(height: 190)
      } else if settings {
        AutomationView(store: store)
      } else if let selected {
        ViewThatFits(in: .vertical) {
          VStack(spacing: 14) { RunnerDetail(store: store, runner: selected) }
            .fixedSize(horizontal: false, vertical: true)
          ScrollView {
            VStack(spacing: 14) { RunnerDetail(store: store, runner: selected) }
          }
        }.frame(maxHeight: max(220, (NSScreen.main?.visibleFrame.height ?? 800) - 210))
      } else {
        Overview(store: store)
        let height = min(
          CGFloat(Runner.fleet.count * 41 + Set(Runner.fleet.map(\.role)).count * 35),
          max(200, (NSScreen.main?.visibleFrame.height ?? 800) - 320))
        ScrollView {
          VStack(spacing: 0) {
            ForEach(Role.allCases, id: \.self) { role in
              let members = Runner.fleet.filter { $0.role == role }
              if !members.isEmpty {
                RunnerSection(store: store, role: role, members: members) { navigate($0) }
              }
            }
          }
        }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(height: height)
      }
      if !local && !store.message.isEmpty {
        Text(store.message).font(.callout).foregroundStyle(.orange).lineLimit(2).help(store.message)
      } else if !local
        && store.states.values.contains(where: { $0.running == true && $0.remote == nil })
      {
        Text("GitHub unavailable. Unverified runners stay on.").font(.caption).foregroundStyle(
          .orange)
      }
      Divider()
      HStack(spacing: 12) {
        if section == .home {
          Label("Live · 3 sec", systemImage: "waveform.path.ecg")
        } else if section == .network {
          Label("Read only", systemImage: "eye")
        } else if local {
          Label("Manual control", systemImage: "hand.raised").help(
            "Runner automation does not manage local services.")
        } else {
          Button {
            navigate(automation: !settings)
          } label: {
            HStack(spacing: 12) {
              Label(store.minutes == 0 ? "Sleep off" : "\(store.minutes) min", systemImage: "moon")
              Label(store.wake ? "Smart wake" : "Wake off", systemImage: "bolt.horizontal")
            }
          }.buttonStyle(.plain).help(store.queueStatus)
        }
        Spacer()
        let updated =
          section == .home
          ? (home.sample?.time ?? .distantPast)
          : showingStacks
            ? store.stacks.updated
            : local ? (store.resources.updated[section] ?? .distantPast) : store.lastRefresh
        if updated != .distantPast {
          Text(updated, format: .dateTime.hour().minute().second()).monospacedDigit()
            .help("Last refresh")
        }
        Button {
          NSApp.terminate(nil)
        } label: {
          Image(systemName: "power").frame(width: 22, height: 18)
        }
        .buttonStyle(.plain).keyboardShortcut("q").disabled(
          store.pending != nil || store.stacks.changing != nil || store.resources.pending != nil
        )
        .help("Quit Town Runners and pause automation")
      }.font(.callout).foregroundStyle(.secondary)
    }
    .padding(18).frame(width: 512)
    .background(Color(nsColor: .windowBackgroundColor).opacity(0.94))
    .task {
      let watcher = LimaDirWatcher {
        Task { @MainActor in if store.pending == nil { await store.refresh() } }
      }
      watcher.sync()
      defer { watcher.stop() }
      while !Task.isCancelled {
        if store.pending == nil { await store.refresh() }
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
      }
    }
  }
}

private struct PanelButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 14, weight: .medium))
      .foregroundStyle(.primary)
      .background(.primary.opacity(configuration.isPressed ? 0.16 : 0.07), in: .circle)
      .contentShape(.circle)
      .opacity(enabled ? 1 : 0.65)
  }
}
