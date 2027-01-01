import Foundation

struct Usage: Sendable, Equatable {
  var mib: Double
  var cpu: Double
  var limit: Double? = nil

  var ramText: String {
    if mib >= 1024 { return String(format: "%.1f GiB", mib / 1024) }
    return String(format: mib < 10 ? "%.1f MiB" : "%.0f MiB", mib)
  }
  var cpuText: String { String(format: "%.1f%%", cpu) }

  static func total(_ readings: [Usage?]) -> String {
    let known = readings.compactMap { $0 }
    guard !known.isEmpty || readings.isEmpty else { return "RAM —  ·  CPU —" }
    let sum = known.reduce(into: Usage(mib: 0, cpu: 0)) {
      $0.mib += $1.mib
      $0.cpu += $1.cpu
    }
    let suffix = known.count == readings.count ? "" : "  ·  Partial"
    return "RAM \(sum.ramText)  ·  CPU \(sum.cpuText)" + suffix
  }

  static func dockerMiB(_ text: String) -> Double? {
    let token = text.trimmingCharacters(in: .whitespaces)
    let number = token.prefix { $0.isNumber || $0 == "." }
    let units: [String: Double] = [
      "B": 1 / 1_048_576, "KiB": 1 / 1024, "MiB": 1, "GiB": 1024, "TiB": 1_048_576,
    ]
    guard let value = Double(number), value.isFinite,
      let scale = units[String(token.dropFirst(number.count))]
    else { return nil }
    return value * scale
  }

  static func dockerStats(_ raw: String, context: String) -> [Resource.Target: Usage] {
    var result = [Resource.Target: Usage]()
    for line in raw.split(separator: "\n") {
      let parts = line.components(separatedBy: "|")
      guard parts.count == 3, parts[1].hasSuffix("%"),
        let cpu = Double(parts[1].dropLast()), cpu.isFinite, cpu >= 0
      else { continue }
      let memory = parts[2].components(separatedBy: "/")
      guard memory.count == 2, let mib = dockerMiB(memory[0]) else { continue }
      result[.container(context, parts[0])] = Usage(mib: mib, cpu: cpu, limit: dockerMiB(memory[1]))
    }
    return result
  }
}

// Keep slow stats calls off the actors that start, stop and inspect services.
actor UsageSampler {
  typealias Samples = [Resource.Target: Usage]
  private let run: Fleet.Execute
  init(run: @escaping Fleet.Execute = Fleet.execute) { self.run = run }

  func read(_ targets: Set<Resource.Target>) -> Samples {
    var contexts = Set<String>()
    var machines = false
    for target in targets {
      switch target {
      case .container(let context, _): contexts.insert(context)
      case .lima, .multipass: machines = true
      default: break
      }
    }
    var result: Samples = [:]
    if machines { result = (try? Self.machineStats(run: run, includeMultipass: true)) ?? [:] }
    let docker = "/opt/homebrew/bin/docker"
    for context in contexts {
      guard !Task.isCancelled else { break }
      guard
        let endpoint = try? run(
          docker, ["context", "inspect", context, "--format", "{{.Endpoints.docker.Host}}"]),
        endpoint.hasPrefix("unix:///"),
        let raw = try? run(
          docker,
          [
            "--context", context, "stats", "--no-stream", "--no-trunc", "--format",
            "{{.ID}}|{{.CPUPerc}}|{{.MemUsage}}",
          ])
      else { continue }
      result.merge(Usage.dockerStats(raw, context: context)) { _, new in new }
    }
    return result.filter { targets.contains($0.key) }
  }
}
