import ServiceManagement
import SwiftUI

@MainActor @Observable final class Store {
  let stacks = StackStore()
  let resources = ResourceStore()
  let fleet = Fleet()
  let monitor = QueueMonitor()
  var states = [String: State]()
  var pending: String?
  var message = ""
  var refreshing = false
  var queueStatus = "Checking GitHub…"
  var loginStatus = SMAppService.mainApp.status
  var loginError: String?
  var login: Bool { loginStatus == .enabled }
  var minutes = UserDefaults.standard.object(forKey: "minutes") as? Int ?? 30 {
    didSet {
      UserDefaults.standard.set(minutes, forKey: "minutes")
      clock = IdleClock()
    }
  }
  var wake = UserDefaults.standard.object(forKey: "wake") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(wake, forKey: "wake")
      clock = IdleClock()
    }
  }
  var wakeHistory = WakeHistory()
  var saved = [String: Double]()
  private var clock = IdleClock()
  private var lastChange = Date.distantPast
  private(set) var lastRefresh = Date.distantPast
  private var wakeAttempts = [String: Date]()

  init() {
    Task {
      if ProcessInfo.processInfo.arguments.contains("--enable-login") {
        toggleLogin(true)
      } else {
        refreshLogin()
      }
      while !Task.isCancelled {
        await tick()
        try? await Task.sleep(for: .seconds(16))
      }
    }
  }

  func refreshLogin() {
    loginStatus = SMAppService.mainApp.status
    let defaults = UserDefaults.standard
    defaults.set(loginStatus.rawValue, forKey: "lastLoginStatus")
    defaults.set(login, forKey: "loginEnabled")
    if login { loginError = nil }
  }

  func toggleLogin(_ enable: Bool) {
    let service = SMAppService.mainApp
    loginError = nil
    do {
      if enable {
        if service.status == .notRegistered || service.status == .notFound {
          try service.register()
        }
      } else if service.status == .enabled {
        try service.unregister()
      }
    } catch {
      let failure = error as NSError
      loginError = "\(failure.localizedDescription) (\(failure.domain) \(failure.code))"
    }
    refreshLogin()
    UserDefaults.standard.set(loginError, forKey: "lastLoginError")
    if enable && loginStatus == .requiresApproval {
      SMAppService.openSystemSettingsLoginItems()
    }
    Task {
      try? await Task.sleep(for: .milliseconds(700))
      refreshLogin()
    }
  }

  func refresh() async {
    guard !refreshing else { return }
    refreshing = true
    defer { refreshing = false }
    do {
      states = try await fleet.snapshot()
      for (key, state) in states where state.running == true { saved[key] = nil }
      lastRefresh = Date()
    } catch {
      states = [:]
      message = error.localizedDescription
    }
    clock.observe(states)
  }

  func tick() async {
    guard !Runner.fleet.isEmpty, pending == nil, wake || minutes > 0 else { return }
    if Date().timeIntervalSince(lastRefresh) > 14 { await refresh() }
    guard !refreshing, pending == nil, !states.isEmpty else { return }
    let start = Date()
    if wake {
      let report = await monitor.scan()
      guard wake, pending == nil, lastChange < start else { return }
      queueStatus = report.error ?? "\(report.coverage) of \(report.count) repositories checked"
      UserDefaults.standard.set(queueStatus, forKey: "lastQueueReport")
      let demand = Demand(report.jobs, states: states)
      for id in demand.needed { clock.since[id] = nil }
      let starts = demand.wake.filter {
        Date().timeIntervalSince(wakeAttempts[$0.id] ?? .distantPast) > 75
      }
      if !starts.isEmpty {
        for runner in starts { wakeAttempts[runner.id] = Date() }
        apply(starts.map { ($0, true) }, sources: demand.sources)
        return
      }
      guard report.healthy else { return }
    }
    guard minutes > 0, Date().timeIntervalSince(lastRefresh) < 90 else { return }
    if let runner = Runner.fleet.reversed().first(where: { clock.due($0, minutes: minutes) }) {
      clock.since[runner.id] = nil
      apply([(runner, false)], automatic: minutes)
    }
  }

  func preset(_ preset: Preset) {
    let ids = Set(preset.members.map(\.id))
    let start = preset.members.filter { states[$0.id]?.running == false }
    let stop = Runner.fleet.filter { !ids.contains($0.id) && states[$0.id]?.safeToStop == true }
    clock = IdleClock()
    apply(start.map { ($0, true) } + stop.map { ($0, false) })
  }

  func apply(
    _ changes: [(Runner, Bool)], automatic: Int? = nil, sources: [String: WakeSource] = [:]
  ) {
    guard pending == nil, let first = changes.first else { return }
    pending = first.0.id
    message = ""
    Task {
      defer {
        pending = nil
        lastChange = Date()
      }
      for (runner, on) in changes {
        pending = runner.id
        let before = states[runner.id]?.resident
        do {
          let started = try await fleet.change(runner, on: on, idleMinutes: automatic)
          for _ in 0..<12 {
            try await Task.sleep(for: .seconds(2))
            await refresh()
            if states[runner.id]?.running == on { break }
          }
          guard states[runner.id]?.running == on else {
            throw Failure("Change not confirmed. Refresh to check.")
          }
          if on {
            wakeHistory.confirmedStart(runner.id, source: sources[runner.id], started: started)
          } else {
            saved[runner.id] = before
          }
        } catch { message = runner.title + " · " + error.localizedDescription }
      }
    }
  }
}
