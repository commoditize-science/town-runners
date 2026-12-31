import Foundation

enum Preset: String, CaseIterable {
  case sleep = "Sleep"
  case eco = "Eco"
  case balanced = "Balanced"
  case full = "Full"
  var symbol: String {
    switch self {
    case .sleep: "moon"
    case .eco: "leaf"
    case .balanced: "slider.horizontal.3"
    case .full: "bolt.fill"
    }
  }
  var members: [Runner] {
    switch self {
    case .sleep: []
    case .eco: Array(Runner.fleet.filter { $0.role == .linux }.prefix(1))
    case .balanced:
      Array(Runner.fleet.filter { $0.role == .linux }.prefix(3))
        + Runner.fleet.filter { $0.role == .native }
    case .full: Runner.fleet
    }
  }
  var hint: String {
    switch self {
    case .sleep: "Stop idle runners"
    case .eco: "One Linux runner"
    case .balanced: "Up to three Linux runners and native macOS"
    case .full: "Start every runner"
    }
  }
}

struct Job: Decodable, Sendable {
  let labels: [String]
  let runner_group_name: String?
  var workflow_name: String? = nil
  var name: String? = nil
  var run_id: Int64? = nil

  func matches(_ runner: Runner, _ remote: Remote, repo: String) -> Bool {
    let group = runner_group_name?.lowercased() ?? ""
    if !group.isEmpty && group != runner.group.lowercased() { return false }
    if let allowed = runner.repositories, !allowed.contains(repo) { return false }
    guard !labels.isEmpty || !group.isEmpty, let available = remote.labels else { return false }
    return Set(labels.map { $0.lowercased() }).isSubset(of: available.map { $0.name.lowercased() })
  }
}

struct Demand: Sendable {
  var needed = Set<String>()
  var wake = [Runner]()
  var sources = [String: WakeSource]()
  init(_ jobs: [(String, Job)], states: [String: State]) {
    let choices = jobs.map { repo, job in
      let pool = Runner.fleet.filter { r in
        guard let remote = states[r.id]?.remote else { return false }
        return job.matches(r, remote, repo: repo)
      }
      return (pool, WakeSource(repo: repo, job: job))
    }.sorted { $0.0.count < $1.0.count }
    for (pool, source) in choices {
      let free = pool.filter { !needed.contains($0.id) }
      if let ready = free.first(where: { states[$0.id]?.safeToStop == true }) {
        needed.insert(ready.id)
      } else if let offline = free.first(where: {
        states[$0.id]?.running == false && states[$0.id]?.remote?.busy == false
      }) {
        needed.insert(offline.id)
        wake.append(offline)
        sources[offline.id] = source
      }
    }
  }
}

struct IdleClock {
  var since = [String: Date]()
  var previous: Date?
  mutating func observe(_ states: [String: State], at now: Date = Date()) {
    if let previous, !(0...100).contains(now.timeIntervalSince(previous)) { since.removeAll() }
    previous = now
    for r in Runner.fleet {
      if states[r.id]?.safeToStop == true {
        if since[r.id] == nil { since[r.id] = now }
      } else {
        since[r.id] = nil
      }
    }
  }
  func due(_ r: Runner, minutes: Int, at now: Date = Date()) -> Bool {
    guard minutes > 0, let date = since[r.id] else { return false }
    return now.timeIntervalSince(date) >= Double(minutes * 60)
  }
}
