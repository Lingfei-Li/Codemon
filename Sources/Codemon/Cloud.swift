import Foundation

enum CloudError: String, Error {
  case signIn = "Sign in to Codex"
  case format = "Format changed"
  case offline = "Offline"
  case limited = "Rate limited"
}

// Minimal reader for the length-delimited and integer fields of the Codex Cloud
// ThreadService. Field numbers follow openai/codex, codex-rs/cloud-client/src.
struct Wire {
  var fields: [UInt64: [Data]] = [:]
  var integers: [UInt64: UInt64] = [:]

  init(_ data: Data) throws {
    var input = data
    func integer() throws -> UInt64 {
      var value: UInt64 = 0
      for shift in stride(from: 0, through: 63, by: 7) {
        guard let byte = input.popFirst(), shift < 63 || byte <= 1 else { throw CloudError.format }
        value |= UInt64(byte & 127) << shift
        if byte < 128 { return value }
      }
      throw CloudError.format
    }
    while !input.isEmpty {
      let tag = try integer()
      let number = tag >> 3
      guard number > 0 else { throw CloudError.format }
      switch tag & 7 {
      case 0: integers[number] = try integer()
      case 2:
        let size = try integer()
        guard size <= input.count else { throw CloudError.format }
        fields[number, default: []].append(input.prefix(Int(size)))
        input = input.dropFirst(Int(size))
      case 1, 5:
        let count = tag & 7 == 1 ? 8 : 4
        guard input.count >= count else { throw CloudError.format }
        input = input.dropFirst(count)
      default: throw CloudError.format
      }
    }
  }

  func string(_ field: UInt64) -> String? {
    fields[field]?.last.flatMap { String(data: $0, encoding: .utf8) }
  }

  func child(_ field: UInt64) throws -> Wire {
    guard let data = fields[field]?.last else { throw CloudError.format }
    return try Wire(data)
  }

  static func text(_ field: UInt8, _ string: String?) -> Data {
    guard let string else { return Data() }
    var length = string.utf8.count
    var data = field < 16 ? Data([field << 3 | 2]) : Data([field << 3 | 130, field >> 4])
    while length >= 128 {
      data.append(UInt8(length & 127) | 128)
      length >>= 7
    }
    data.append(UInt8(length))
    data.append(contentsOf: string.utf8)
    return data
  }

  static func frame(_ data: Data) -> Data {
    var size = UInt32(data.count).bigEndian
    return Data([0]) + withUnsafeBytes(of: &size) { Data($0) } + data
  }

  static func response(_ data: Data) throws -> Wire {
    guard data.count >= 5, data.first == 0,
      data.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 1, as: UInt32.self).bigEndian })
        == data.count - 5
    else { throw CloudError.format }
    return try Wire(data.dropFirst(5))
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

enum Cloud {
  private struct SignIn: Decodable {
    struct Tokens: Decodable { let access_token, account_id: String }
    let tokens: Tokens
  }
  private static let auth = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    ".codex/auth.json")
  private static let session = URLSession(
    configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
  enum Method: String { case threads = "ListThreads", turns = "ListTurns" }
  typealias Request = (Method, Data) async throws -> Wire

  static func scan() async throws -> [Session] {
    try await collect(authenticatedRequest())
  }

  static func authenticatedRequest() throws -> Request {
    guard let login = try? JSONDecoder().decode(SignIn.self, from: Data(contentsOf: auth)).tokens,
      !login.access_token.isEmpty, !login.account_id.isEmpty
    else { throw CloudError.signIn }
    return { method, body in
      let origin =
        "https://codex-cloud-backend.chatgpt.com/oaiproto.codex_app_server_backend.ThreadService/"
      var request = URLRequest(url: URL(string: origin + method.rawValue)!, timeoutInterval: 12)
      request.httpMethod = "POST"
      request.setValue("application/grpc", forHTTPHeaderField: "Content-Type")
      request.setValue("trailers", forHTTPHeaderField: "TE")
      request.setValue("Bearer " + login.access_token, forHTTPHeaderField: "Authorization")
      request.setValue(login.account_id, forHTTPHeaderField: "ChatGPT-Account-ID")
      request.httpBody = Wire.frame(body)
      let (data, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else { throw CloudError.offline }
      let status = http.value(forHTTPHeaderField: "grpc-status") ?? "0"
      if [401, 403].contains(http.statusCode) || ["7", "16"].contains(status) {
        throw CloudError.signIn
      }
      if http.statusCode == 429 || status == "8" { throw CloudError.limited }
      guard http.statusCode == 200, status == "0", http.mimeType == "application/grpc" else {
        throw CloudError.offline
      }
      return try Wire.response(data)
    }
  }

  static func collect(_ request: Request) async throws -> [Session] {
    var result = [String: Session]()
    var cursors = Set<String>()
    var cursor: String?
    repeat {
      // 100 unarchived Codex Cloud threads, newest activity first. Exclude ChatGPT work sessions.
      let page = try await request(
        .threads,
        Wire.text(1, cursor) + Data([16, 100, 24, 3, 32, 2, 40, 0, 50, 13])
          + Wire.text(1, "codex_cloud"))
      var unread = [String: String]()
      let receipts = try page.fields[4]?.last.map { try Wire($0) }
      for raw in receipts?.fields[1] ?? [] {
        let entry = try Wire(raw)
        guard let id = entry.string(1) else { throw CloudError.format }
        let receipt = try entry.child(2)
        if receipt.fields[1] != nil {
          let position = try receipt.child(1)
          if position.fields[1] != nil {
            unread[id] = ""
          } else {
            guard let turn = try position.child(2).string(1) else { throw CloudError.format }
            unread[id] = turn
          }
        }
      }
      for raw in try page.child(1).fields[1] ?? [] {
        let row = try Wire(raw)
        guard let id = row.string(14), !id.isEmpty else { throw CloudError.format }
        guard row.string(18) == "codex_cloud", (row.string(19) ?? "").isEmpty, result[id] == nil
        else { continue }
        let running = try row.child(29).fields[4] != nil
        var markers = [String]()
        if let first = unread[id] {
          markers = try await replies(id, first: first, request: request)
        }
        result[id] = Session(
          provider: .cloud, key: id, title: row.string(17) ?? "", running: running,
          markers: markers, receiptsUnavailable: receipts == nil)
      }
      cursor = page.string(2)
      if let cursor, !cursors.insert(cursor).inserted { throw CloudError.format }
    } while !(cursor ?? "").isEmpty
    return Array(result.values)
  }

  static func replies(_ id: String, first: String, request: Request) async throws -> [String] {
    // Walk newest first, stopping at the native first-unread turn. No message bodies.
    var cursor: String?
    var cursors = Set<String>()
    var markers = [String]()
    var seen = Set<String>()
    repeat {
      let page = try await request(
        .turns, Wire.text(1, id) + Wire.text(2, cursor) + Data([24, 100, 32, 2]))
      for raw in try page.child(1).fields[1] ?? [] {
        let turn = try Wire(raw)
        guard let key = turn.string(4) else { throw CloudError.format }
        if turn.integers[8] == 1, seen.insert(key).inserted { markers.append(key) }
        if key == first { return markers.isEmpty ? [first] : markers.reversed() }
      }
      cursor = page.string(2)
      if let cursor, !cursors.insert(cursor).inserted { throw CloudError.format }
    } while !(cursor ?? "").isEmpty
    if !first.isEmpty { return [first] }
    return markers.isEmpty ? ["thread-start"] : markers.reversed()
  }
}
