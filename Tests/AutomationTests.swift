import Foundation
import Testing

@testable import TownRunners

private func sample(_ r: Runner, on: Bool = true, busy: Bool = false) -> State {
  let labels =
    r.vm == nil
    ? ["macOS", "Metal"]
    : r.vm == "vm-builder"
      ? ["Linux", "image-builder"] : ["Linux", "docker", "worker-" + r.id.suffix(2)]
  return State(
    running: on,
    remote: Remote(
      name: r.id, status: on ? "online" : "offline", busy: busy,
      labels: (labels + ["ARM64", "self-hosted"]).map { .init(name: String($0)) }))
}
@Test func matching() async throws {
  try await withExample {
    let fleet = Runner.fleet
    var states = Dictionary(uniqueKeysWithValues: fleet.map { ($0.id, sample($0, on: false)) })
    let linux = Job(labels: ["self-hosted", "LINUX", "docker"], runner_group_name: nil)
    let specific = Job(labels: ["worker-01"], runner_group_name: "linux-pool")
    let metal = Job(labels: ["metal"], runner_group_name: nil)
    let sampleJob = Job(labels: ["image-builder"], runner_group_name: nil)
    let jobs = [linux, specific, metal, sampleJob].map { ("example-app", $0) }
    #expect(
      Set(Demand(jobs, states: states).wake.map(\.title)) == [
        "Linux 01", "Linux 02", "macOS Metal", "Image Builder",
      ])
    states[fleet[0].id] = sample(fleet[0])
    #expect(Demand([("x", linux)], states: states).wake.isEmpty)
    states[fleet[0].id] = sample(fleet[0], busy: true)
    #expect(Demand([("x", linux)], states: states).wake.first?.title == "Linux 02")
    #expect(
      Demand(
        [
          ("x", sampleJob), ("x", Job(labels: ["ubuntu-latest"], runner_group_name: nil)),
          ("x", Job(labels: ["Linux"], runner_group_name: "other")),
        ], states: states
      ).wake.isEmpty)
    #expect(Preset.allCases.map { $0.members.count } == [0, 1, 4, 8])
  }
}
@Test func timers() async throws {
  try await withExample {
    var clock = IdleClock()
    let r = Runner.fleet[0]
    let start = Date()
    let idle = [r.id: sample(r)]
    for step in 0...15 { clock.observe(idle, at: start.addingTimeInterval(Double(step * 60))) }
    let end = start.addingTimeInterval(900)
    #expect(clock.due(r, minutes: 15, at: end))
    #expect(!clock.due(r, minutes: 30, at: end))
    #expect(!clock.due(r, minutes: 0, at: end))
    clock.observe(idle, at: end.addingTimeInterval(200))
    #expect(!clock.due(r, minutes: 15, at: end.addingTimeInterval(201)))
    clock.observe([r.id: sample(r, busy: true)], at: end.addingTimeInterval(202))
    #expect(clock.since.isEmpty)
  }
}
@Test func queueData() async throws {
  try await withExample {
    let monitor = QueueMonitor { _, args in
      switch args[1] {
      case "rate_limit": return "3000"
      case let p where p.hasPrefix("orgs/"): return "example-app\nsample-lib"
      case let p where p.contains("/jobs?"):
        return
          #"{"labels":["metal"],"runner_group_name":"","workflow_name":"Release","name":"package","run_id":123}"#
      case let p where p.contains("/example-app/"): return "123"
      default: return ""
      }
    }
    let report = await monitor.scan()
    #expect(report.healthy && report.jobs.count == 1 && report.jobs.first?.1.labels == ["metal"])
    #expect(report.jobs.first?.1.workflow_name == "Release" && report.jobs.first?.1.run_id == 123)
    let unavailable = QueueMonitor { _, _ in throw Failure("offline") }
    #expect(await unavailable.scan().healthy == false)
  }
}
@Test func liveQueue() async {
  guard ProcessInfo.processInfo.environment["TOWN_RUNNERS_LOCAL"] == "1" else { return }
  let report = await QueueMonitor().scan()
  print("Queue coverage", report.coverage, report.count, report.error ?? "OK")
  #expect(report.coverage > 0 && report.error == nil)
}
@Test func recentWorkerBlocksStop() async throws {
  try await withExample {
    let fleet = Fleet { _, args in
      #expect(args.first == "shell" && args.contains("-30"))
      return "Worker_recent.log"
    }
    do {
      try await fleet.change(Runner.fleet[0], on: false, idleMinutes: 30)
      Issue.record("A recent job must defer sleep")
    } catch { #expect(error.localizedDescription.contains("postponed")) }
  }
}

@Test func wakeAttribution() async throws {
  try await withExample {
    let runners = Array(Runner.fleet.prefix(2))
    let states = Dictionary(uniqueKeysWithValues: runners.map { ($0.id, sample($0, on: false)) })
    let general = Job(
      labels: ["linux"], runner_group_name: nil, workflow_name: "Build", name: "compile", run_id: 42
    )
    let pinned = Job(
      labels: ["worker-01"], runner_group_name: nil, workflow_name: "Checks", name: "lint",
      run_id: 43)
    let demand = Demand([("client", general), ("server", pinned)], states: states)
    let first = try #require(demand.sources[runners[0].id])
    #expect(first.repository == "example-org/server")
    #expect(first.workflow == "Checks")
    #expect(first.job == "lint")
    #expect(first.runURL?.absoluteString == "https://github.com/example-org/server/actions/runs/43")
    #expect(demand.sources[runners[1].id]?.workflow == "Build")
    let ready = Demand([("client", general)], states: [runners[0].id: sample(runners[0])])
    #expect(ready.sources.isEmpty)
  }
}

@Test func localWakeHistory() async throws {
  try await withExample {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var history = WakeHistory(defaults: defaults)
    let trigger = WakeSource(
      repo: "sample", job: Job(labels: ["linux"], runner_group_name: nil, workflow_name: "Build"))
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    history.confirmedStart("one", source: trigger, started: date)
    history.confirmedStart("one", source: nil, started: Date())
    history.confirmedStart("two", source: trigger, started: nil)
    let saved = WakeHistory(defaults: defaults)
    #expect(saved["one"] == WakeRecord(source: trigger, date: date))
    #expect(saved["two"] == nil)
  }
}
