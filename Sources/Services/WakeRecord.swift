import Foundation

struct WakeSource: Codable, Sendable, Equatable {
  let repository: String
  let workflow: String
  let job: String?
  let runID: Int64?

  init(repo: String, job: Job) {
    repository = Profile.current.organization + "/" + repo
    workflow = job.workflow_name ?? "Unknown workflow"
    self.job = job.name
    runID = job.run_id
  }

  var runURL: URL? {
    guard let runID, runID > 0 else { return nil }
    return URL(string: "https://github.com")?.appending(path: repository + "/actions/runs/\(runID)")
  }
}

struct WakeRecord: Codable, Sendable, Equatable {
  let source: WakeSource
  let date: Date
}

struct WakeHistory {
  private var records: [String: WakeRecord]
  private let defaults: UserDefaults
  private let key: String

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    key = "smartWake.v1.\(Profile.current.enterprise).\(Profile.current.organization)"
    records =
      defaults.data(forKey: key).flatMap {
        try? JSONDecoder().decode([String: WakeRecord].self, from: $0)
      } ?? [:]
  }

  subscript(id: String) -> WakeRecord? { records[id] }

  mutating func confirmedStart(_ id: String, source: WakeSource?, started: Date?) {
    guard let source, let started else { return }
    records[id] = WakeRecord(source: source, date: started)
    if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: key) }
  }
}
