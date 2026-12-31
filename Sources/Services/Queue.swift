import Foundation

actor QueueMonitor {
  private let run: Fleet.Execute
  init(run: @escaping Fleet.Execute = Fleet.execute) { self.run = run }
  private var repos = [String]()
  private var discovered = Date.distantPast
  private var cursor = 0
  private var hot = 0
  private var checked = [String: Date]()

  private var retry = Date.distantPast
  private var calls = [Date]()
  struct Report: Sendable {
    var jobs: [(String, Job)]
    var coverage: Int
    var count: Int
    var error: String?
    var healthy: Bool { count > 0 && coverage == count && error == nil }
  }
  func api(_ path: String, _ filter: String, pages: Bool = false) throws -> String {
    calls.removeAll { Date().timeIntervalSince($0) > 3600 }
    guard calls.count < 2100 else { throw Failure("Hourly check limit reached") }
    calls.append(Date())
    return try run(
      "/opt/homebrew/bin/gh", ["api", path, "--jq", filter] + (pages ? ["--paginate"] : []))
  }
  func scan() -> Report {
    var errorText: String?
    var fresh = [(String, Job)]()
    do {
      guard Date() >= retry else { throw Failure("Queue checks paused") }
      if Date().timeIntervalSince(discovered) > 180 {
        let quota = try api("rate_limit", ".resources.core.remaining")
        guard (Int(quota.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 600 else {
          retry = Date().addingTimeInterval(300)
          throw Failure("Low GitHub quota")
        }
        let names = try api(
          "orgs/\(Profile.current.organization)/repos?sort=pushed&per_page=100",
          ".[] | select(.archived == false and .disabled == false) | .name", pages: true)
        let list = names.split(separator: "\n").map(String.init)
        guard !list.isEmpty else { throw Failure("No visible repositories") }
        repos = list
        discovered = Date()
      }
      // Revisit one recent repository per tick and cycle through the entire organization.
      var batch = [repos[hot % min(5, repos.count)]]
      hot += 1
      for _ in 0..<min(6, repos.count) {
        let name = repos[cursor % repos.count]
        cursor += 1
        if !batch.contains(name) { batch.append(name) }
      }
      for repo in batch {
        do {
          let jobs = try fetch(repo)
          fresh += jobs.map { (repo, $0) }
          checked[repo] = Date()
        } catch {
          checked[repo] = nil

          errorText = "Couldn’t check " + repo
          if error.localizedDescription.contains("rate limit") {
            retry = Date().addingTimeInterval(300)
            break
          }
        }
      }
    } catch { errorText = "Queue checks paused" }
    let valid = repos.filter { Date().timeIntervalSince(checked[$0] ?? .distantPast) < 900 }
    return Report(jobs: fresh, coverage: valid.count, count: repos.count, error: errorText)
  }
  func fetch(_ repo: String) throws -> [Job] {
    let base = "repos/\(Profile.current.organization)/\(repo)/actions/runs"
    let runs = try api(
      base + "?per_page=50&exclude_pull_requests=true",
      ".workflow_runs[] | select(.status == \"queued\" or .status == \"in_progress\" or .status == \"pending\" or .status == \"requested\") | .id"
    )
    var jobs = [Job]()
    for id in runs.split(separator: "\n") {
      guard Int64(id) != nil else { throw Failure("Invalid run") }
      let raw = try api(
        base + "/\(id)/jobs?per_page=100",
        ".jobs[] | select(.status == \"queued\") | {labels,runner_group_name,workflow_name,name,run_id}",
        pages: true)
      for line in raw.split(separator: "\n") {
        jobs.append(try JSONDecoder().decode(Job.self, from: Data(line.utf8)))
      }
    }
    return jobs
  }
}
