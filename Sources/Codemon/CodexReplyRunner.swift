import Foundation

enum CodexReplyRunner {
  enum Failure: LocalizedError {
    case unavailable, stale, invalidPrompt, failed, timeout, openThread, queueUnconfirmed

    var errorDescription: String? {
      switch self {
      case .unavailable: return "Install the Codex CLI on this Mac to use Chat."
      case .stale: return "This conversation is busy, changed, or unavailable. Refresh and try again."
      case .invalidPrompt: return "Enter a message of up to 4,000 characters."
      case .failed: return "Codex exited without a reply. Check the conversation and CLI sign-in on your Mac."
      case .openThread: return QuickReplyRequest.openThreadMessage
      case .queueUnconfirmed: return "Couldn’t confirm the queued reply. Check Codex Desktop before sending again."
      case .timeout: return "Codex timed out. Check the conversation before sending again."
      }
    }
  }

  // Finder launches don't inherit the interactive shell's PATH. Include Node for npm installations.
  private static let locations = [
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
    "/opt/homebrew/bin", "/usr/local/bin", "/Applications/Codex.app/Contents/Resources",
    "/usr/bin", "/bin", "/usr/sbin", "/sbin"
  ]
  private static var executable: URL? {
    locations.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent("codex") }
      .first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }
  static var isAvailable: Bool { executable != nil }

  static func run(request: QuickReplyRequest, advertised: Session?) async throws -> String {
    let scanner = Scanner()
    guard request.status == .running,
      let session = try? scanner.codex(quickReply: true, deliverySession: request.sessionID).first,
      session.id == request.sessionID, session.quickReplyMarker == request.marker else { throw Failure.stale }
    if let advertised, advertised.id != session.id || advertised.quickReplyMarker != request.marker {
      throw Failure.stale
    }
    let prompt = request.prompt
    guard let executable else { throw Failure.unavailable }
    do {
      return try await execute(session: advertised ?? session, prompt: prompt, executable: executable,
        scanner: scanner, timeout: .seconds(300))
    } catch Failure.openThread {
      guard request.allowOpenSession == true, UserDefaults.standard.bool(forKey: "quickReply.openSessions")
      else { throw Failure.openThread }
      return try await queue(request, session: session, scanner: scanner, executable: executable)
    }
  }

  static func execute(session: Session, prompt: String, executable: URL, scanner: Scanner,
    timeout: Duration) async throws -> String {
    guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      prompt.count <= 4000, prompt.utf8.count <= 16_384 else { throw Failure.invalidPrompt }
    guard session.provider == .codex, UUID(uuidString: session.key) != nil, !session.running,
      let marker = session.quickReplyMarker, session.markers.last == marker,
      let directory = session.quickReplyDirectory, directory.hasPrefix("/"),
      URL(fileURLWithPath: directory, isDirectory: true).resolvingSymlinksInPath().path == directory,
      let current = try? scanner.codex(quickReply: true, deliverySession: session.id).first,
      current.quickReplyMarker == marker, current.quickReplyDirectory == directory,
      current.preview == session.preview else { throw Failure.stale }

    do {
      let fm = FileManager.default
      let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: scratch, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      defer { try? fm.removeItem(at: scratch) }
      // Unlink before launch. No prompt in argv, shell interpretation or pipe backpressure.
      let input = scratch.appendingPathComponent("in")
      try Data(prompt.utf8).write(to: input)
      let stdin = try FileHandle(forReadingFrom: input)
      defer { try? stdin.close() }
      try fm.removeItem(at: input)
      let output = scratch.appendingPathComponent("out")
      let process = Process()
      process.executableURL = executable
      process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
      process.environment = [
        "PATH": locations.joined(separator: ":"),
        "HOME": scanner.home.path,
        "CODEX_HOME": scanner.home.appendingPathComponent(".codex").path
      ]
      // The existing local thread determines the workspace, including non-Git
      // directories. Keep the read-only sandbox and ignore project configuration.
      process.arguments = [
        "exec", "--sandbox", "read-only", "--ignore-user-config", "--skip-git-repo-check",
        "resume", "--output-last-message", output.path, session.key, "-"
      ]
      process.standardInput = stdin
      process.standardOutput = FileHandle.nullDevice
      // Read only the final diagnostic. Do not expose stderr, prompts or paths.
      let diagnostics = scratch.appendingPathComponent("diagnostics")
      try Data().write(to: diagnostics)
      let errors = try FileHandle(forUpdating: diagnostics)
      defer { try? errors.close() }
      try fm.removeItem(at: diagnostics)
      process.standardError = errors
      try Task.checkCancellation()
      try process.run()
      defer { if process.isRunning { process.terminate() } }
      let deadline = ContinuousClock.now + timeout
      while process.isRunning {
        guard ContinuousClock.now < deadline else { throw Failure.timeout }
        try await Task.sleep(for: .milliseconds(200))
      }
      guard process.terminationStatus == 0 else {
        let size = try errors.seekToEnd()
        try errors.seek(toOffset: size > 4096 ? size - 4096 : 0)
        let tail = String(decoding: try errors.readToEnd() ?? Data(), as: UTF8.self)
        if tail.contains("thread \(session.key) already has an active writer") { throw Failure.openThread }
        throw Failure.failed
      }
      let answer = try String(contentsOf: output, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !answer.isEmpty else { throw Failure.failed }
      return answer
    } catch let failure as Failure {
      throw failure
    } catch {
      // Never relay stderr, paths or provider errors via iCloud.
      throw Failure.failed
    }
  }
}

// Codex Desktop owns the writer for a loaded thread. Its app-server can consume
// messages submitted through thread/queue/add without starting a second writer.
extension CodexReplyRunner {
  static func queue(_ request: QuickReplyRequest, session: Session, scanner: Scanner,
    executable: URL) async throws -> String {
    guard request.allowOpenSession == true, request.sessionID == session.id,
      let directory = session.quickReplyDirectory else { throw Failure.openThread }
    do {
      let server = Process()
      server.executableURL = executable
      server.arguments = ["app-server", "--listen", "stdio://"]
      server.currentDirectoryURL = scanner.home
      server.environment = ["PATH": locations.joined(separator: ":"), "HOME": scanner.home.path,
        "CODEX_HOME": scanner.home.appendingPathComponent(".codex").path]
      let input = Pipe(), output = Pipe()
      server.standardInput = input
      server.standardOutput = output
      server.standardError = FileHandle.nullDevice
      try server.run()
      defer {
        try? input.fileHandleForWriting.close()
        if server.isRunning { server.terminate() }
      }
      let descriptor = output.fileHandleForReading.fileDescriptor
      guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.queueUnconfirmed }
      var pending = Data()
      func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
      }
      func response(_ id: Int) async throws -> [String: Any] {
        let deadline = ContinuousClock.now + .seconds(20)
        var buffer = [UInt8](repeating: 0, count: 8192)
        while ContinuousClock.now < deadline && server.isRunning {
          try Task.checkCancellation()
          while let newline = pending.firstIndex(of: 10) {
            let line = pending[..<newline]
            pending.removeSubrange(...newline)
            guard let json = try JSONSerialization.jsonObject(with: line) as? [String: Any],
              json["id"] as? Int == id else { continue }
            guard let result = json["result"] as? [String: Any] else { throw Failure.queueUnconfirmed }
            return result
          }
          let count = read(descriptor, &buffer, buffer.count)
          if count > 0 {
            pending.append(contentsOf: buffer.prefix(count))
            guard pending.count < 1_000_000 else { throw Failure.queueUnconfirmed }
          } else if count < 0 && (errno == EAGAIN || errno == EINTR) {
            try await Task.sleep(for: .milliseconds(100))
          } else { break }
        }
        throw Failure.queueUnconfirmed
      }
      try send(["id": 1, "method": "initialize", "params": [
        "clientInfo": ["name": "codemon", "version": "2"],
        "capabilities": ["experimentalApi": true]]])
      _ = try await response(1)
      try send(["method": "initialized", "params": [:]])
      guard let current = try scanner.codex(quickReply: true, deliverySession: session.id).first,
        current.quickReplyMarker == request.marker, current.quickReplyDirectory == directory,
        !current.running, current.preview == session.preview else { throw Failure.stale }
      try Task.checkCancellation()
      try send(["id": 2, "method": "thread/queue/add", "params": [
        "threadId": session.key, "clientUserMessageId": request.id,
        "input": [["type": "text", "text": request.prompt]]]])
      let ack = try await response(2)
      guard let submitted = ack["queuedSubmission"] as? [String: Any],
        submitted["clientUserMessageId"] as? String == request.id else { throw Failure.queueUnconfirmed }
      try input.fileHandleForWriting.close()
      if server.isRunning { server.terminate() }
      let deadline = ContinuousClock.now + .seconds(300)
      while ContinuousClock.now < deadline {
        try await Task.sleep(for: .seconds(2))
        if let answer = try scanner.queuedAnswer(session: session, requestID: request.id) {
          return answer
        }
      }
      throw Failure.queueUnconfirmed
    } catch let failure as Failure { throw failure }
    catch { throw Failure.queueUnconfirmed }
  }
}
