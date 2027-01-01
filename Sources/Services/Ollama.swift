import Foundation

enum Ollama {
  struct Inventory: Decodable {
    struct Entry: Decodable {
      let name: String
      let size: Int64
      let remote_model: String?
      let remote_host: String?
    }
    let models: [Entry]
  }

  static func request(_ path: String, body: Data? = nil) async throws -> Data {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/" + path)!)
    request.timeoutInterval = body == nil ? 5 : 120
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let body {
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = body
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      struct Problem: Decodable { let error: String }
      throw Failure(
        (try? JSONDecoder().decode(Problem.self, from: data))?.error ?? "Ollama request failed.")
    }
    return data
  }

  static func list() async throws -> [Resource] {
    async let tags = request("tags")
    async let ps = request("ps")
    return try await merge(tags: tags, ps: ps)
  }

  static func merge(tags: Data, ps: Data) throws -> [Resource] {
    let installed = try JSONDecoder().decode(Inventory.self, from: tags).models
    let loaded = try JSONDecoder().decode(Inventory.self, from: ps).models
    return installed.compactMap { entry in
      guard entry.remote_model == nil, entry.remote_host == nil, !entry.name.hasSuffix(":cloud")
      else { return nil }
      let active = loaded.first { $0.name == entry.name }
      let size = Instance.formatBytes(active?.size ?? entry.size)
      let title = entry.name.hasSuffix(":latest") ? String(entry.name.dropLast(7)) : entry.name
      return Resource(
        id: .model(entry.name), name: title, group: "Ollama",
        detail: size + (active == nil ? " on disk" : " in memory"), running: active != nil)
    }
  }

  static func change(_ name: String, load: Bool) async throws {
    struct Action: Encodable {
      let model: String
      let stream = false
      let keep_alive: Int?
    }
    let body = try JSONEncoder().encode(Action(model: name, keep_alive: load ? nil : 0))
    _ = try await request("generate", body: body)
  }
}
