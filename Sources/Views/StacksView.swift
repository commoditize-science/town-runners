import SwiftUI
import UniformTypeIdentifiers

struct StacksView: View {
  @Bindable var model: StackStore
  @State private var sampler = UsageSampler()
  @State private var samples = UsageSampler.Samples()
  @State private var importing = false
  @State private var contentHeight: CGFloat = 270
  var body: some View {
    VStack(spacing: 12) {
      if let candidate = model.importCandidate {
        VStack(alignment: .leading, spacing: 8) {
          Text("Add \(candidate.name)?").font(.headline)
          Text("Only add trusted stacks. Starting a service runs its command as you.")
            .foregroundStyle(.secondary)
          ScrollView {
            VStack(alignment: .leading, spacing: 10) {
              ForEach(candidate.services) { service in
                Text(service.name).fontWeight(.medium).lineLimit(1)
                if let dir = service.directory { Text(dir).foregroundStyle(.secondary) }
                Text(
                  service.command
                    ?? "Docker · \(candidate.dockerContext ?? "default") · \(service.container ?? "")"
                ).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.frame(height: 230)
          HStack {
            Button("Cancel") { model.importCandidate = nil }
            Spacer()
            Button("Add stack") { model.add(candidate) }.buttonStyle(.borderedProminent)
          }
        }
      } else {
        if model.stacks.isEmpty {
          ContentUnavailableView(
            "Local services", systemImage: "terminal",
            description: Text("Import a JSON file to manage hot reload services and containers.")
          ).frame(height: 160)
        } else {
          if model.stacks.count > 1 {
            let states = model.stacks.flatMap { stack in
              stack.services.compactMap { model.inventory[stack.id]?[$0.id] }
            }
            HStack {
              Text("\(model.stacks.count) stacks").font(.headline)
              Spacer()
              Button("Start all", systemImage: "play.fill") { model.changeAll(on: true) }
                .disabled(!states.contains { !$0.running })
              Button("Stop all", systemImage: "stop.fill") { model.changeAll(on: false) }
                .disabled(!states.contains { $0.running })
            }
            .disabled(
              model.changing != nil || states.count != model.stacks.flatMap(\.services).count)
            Divider()
          }
          ScrollView {
            cards.fixedSize(horizontal: false, vertical: true)
              .onGeometryChange(for: CGFloat.self) {
                $0.size.height
              } action: {
                contentHeight = ceil($0)
              }
          }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            .frame(
              height: min(
                contentHeight, max(200, (NSScreen.main?.visibleFrame.height ?? 800) - 300)))
        }
        HStack {
          Button {
            importing = true
          } label: {
            Label("Add stack", systemImage: "plus")
          }
          Spacer()
          Button {
            NSWorkspace.shared.open(Stack.folder)
          } label: {
            Label("Stack files", systemImage: "folder")
          }
        }.buttonStyle(.borderless).disabled(model.changing != nil)
      }
      if let action = model.changing {
        HStack {
          ProgressView().controlSize(.small)
          Text(action + "…")
        }
      }
      if !model.error.isEmpty {
        Text(model.error).font(.callout).foregroundStyle(.orange).lineLimit(3).help(model.error)
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      if case .success(let file) = result { model.preview(file) }
    }
    .task(id: model.updated) {
      var targets = Set<Resource.Target>()
      for stack in model.stacks {
        for status in (model.inventory[stack.id] ?? [:]).values {
          if let key = status.sampleKey(stack) { targets.insert(key) }
        }
      }
      let result = await sampler.read(targets)
      if !Task.isCancelled { samples = result }
    }
    .task {
      while !Task.isCancelled {
        await model.reload()
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
      }
    }
  }

  var cards: some View {
    VStack(spacing: 18) {
      ForEach(model.stacks) { stack in
        StackCard(
          model: model, stack: stack, states: model.inventory[stack.id] ?? [:], samples: samples)
      }
    }
  }
}

private struct StackCard: View {
  let model: StackStore
  let stack: Stack
  let states: StackController.Inventory
  let samples: UsageSampler.Samples

  private func usage(_ status: ServiceStatus) -> Usage? {
    if let key = status.sampleKey(stack) { return samples[key] }
    return status.usage
  }
  var body: some View {
    let count = states.values.filter(\.running).count
    let readings = states.values.filter(\.running).map { usage($0) }
    VStack(spacing: 10) {
      HStack {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(stack.name).font(.headline).lineLimit(1)
            Text("\(count) of \(stack.services.count) on").font(.caption).foregroundStyle(
              .secondary
            ).fixedSize()
          }
          Text(states.isEmpty ? "RAM —  ·  CPU —" : Usage.total(readings))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .help(
              "Local process trees and containers combined. Partial means a reading is missing.")
        }
        Spacer()
        Button {
          model.change(stack, on: true)
        } label: {
          Label("Start stack", systemImage: "play.fill")
        }
        .disabled(count == stack.services.count)
        Button {
          model.change(stack, on: false)
        } label: {
          Label("Stop stack", systemImage: "stop.fill")
        }
        .disabled(count == 0)
      }.disabled(model.changing != nil || states.isEmpty)
      VStack(spacing: 0) {
        ForEach(stack.services) { service in
          let state = states[service.id] ?? ServiceStatus()
          let locked = stack.services.contains {
            ($0.requires ?? []).contains(service.id) && states[$0.id]?.running == true
          }
          HStack(spacing: 10) {
            Image(systemName: service.container == nil ? "terminal" : "shippingbox").frame(
              width: 18
            ).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
              Text(service.name).fontWeight(.medium).lineLimit(1)
              if let note = service.note ?? service.container ?? service.session {
                Text(note).foregroundStyle(.secondary).font(.caption).lineLimit(1)
              }
            }
            Spacer(minLength: 2)
            ForEach(service.ports ?? [], id: \.self) { port in
              Button {
                model.openPort(port)
              } label: {
                Text(verbatim: ":\(port)")
              }
              .buttonStyle(.link)
              .accessibilityLabel(Text(verbatim: "Open localhost:\(port) in the background"))
              .font(.callout.monospacedDigit()).disabled(!state.listening.contains(port))
              .help(Text(verbatim: "Open localhost:\(port) in the background"))
            }
            if state.running { UsageView(usage: usage(state)) }
            HStack(spacing: 5) {
              Circle().fill(
                state.blocked != nil
                  ? Color.orange
                  : state.ready(service)
                    ? .green : state.running ? .orange : .secondary.opacity(0.5)
              ).frame(width: 7, height: 7)
              Text(
                states[service.id] == nil
                  ? "…"
                  : state.blocked != nil
                    ? "Check" : state.ready(service) ? "On" : state.running ? "Waiting" : "Off"
              ).font(.callout)
            }.frame(width: 55, alignment: .leading)
            Toggle(
              service.name,
              isOn: Binding(
                get: { state.running }, set: { model.change(stack, service: service.id, on: $0) })
            )
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            .disabled(
              states[service.id] == nil || model.changing != nil || state.blocked != nil
                || (locked && state.running)
            )
            .help(locked ? "Stop dependent services first" : "Toggle " + service.name)
          }.frame(minHeight: 51)
          if let reason = state.blocked {
            Text(reason).font(.caption).foregroundStyle(.orange).padding(.bottom, 6)
          }
          if service.id != stack.services.last?.id { Divider() }
        }
      }.padding(.horizontal, 12).background(
        .quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }
  }
}
