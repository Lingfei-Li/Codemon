import Foundation

/// Estimates standard OpenAI API text-token costs from a local, append-only Codex rollout.
struct CodexSessionSpend {
  private struct TokenUsage: Decodable, Equatable {
    let input_tokens: UInt64
    let cached_input_tokens: UInt64
    let cache_write_input_tokens: UInt64?
    let output_tokens: UInt64

    static let zero = TokenUsage(
      input_tokens: 0, cached_input_tokens: 0, cache_write_input_tokens: 0, output_tokens: 0)

    var writes: UInt64 { cache_write_input_tokens ?? 0 }

    func adding(_ other: Self) -> Self? {
      let input = input_tokens.addingReportingOverflow(other.input_tokens)
      let cached = cached_input_tokens.addingReportingOverflow(other.cached_input_tokens)
      let writes = writes.addingReportingOverflow(other.writes)
      let output = output_tokens.addingReportingOverflow(other.output_tokens)
      guard !input.overflow, !cached.overflow, !writes.overflow, !output.overflow else { return nil }
      return Self(input_tokens: input.partialValue, cached_input_tokens: cached.partialValue,
        cache_write_input_tokens: writes.partialValue, output_tokens: output.partialValue)
    }
  }

  private struct Event: Decodable {
    struct Payload: Decodable {
      struct TokenInfo: Decodable {
        let total_token_usage: TokenUsage
        let last_token_usage: TokenUsage
      }

      let type: String?
      let model: String?
      let to_model: String?
      let model_provider: String?
      let info: TokenInfo?
    }

    let type: String
    let payload: Payload
  }

  private struct Rates {
    let input: Int
    let cached: Int
    let write: Int?
    let output: Int
    let supportsLongRate: Bool

    // Nano-USD per token. Values reflect standard API pricing with 30-minute cache writes.
    // https://developers.openai.com/api/docs/pricing
    init(_ input: Int, _ cached: Int, _ write: Int?, _ output: Int, long: Bool = true) {
      self.input = input
      self.cached = cached
      self.write = write
      self.output = output
      supportsLongRate = long
    }

    func estimate(_ usage: TokenUsage) -> Decimal? {
      let cache = usage.cached_input_tokens.addingReportingOverflow(usage.writes)
      guard !cache.overflow, cache.partialValue <= usage.input_tokens,
        usage.writes == 0 || write != nil else { return nil }

      let long = supportsLongRate && usage.input_tokens > 272_000
      let inputMultiplier: Decimal = long ? 2 : 1
      let outputMultiplier: Decimal = long ? Decimal(15) / 10 : 1
      let inputCost = Decimal(usage.input_tokens - cache.partialValue) * Decimal(input)
      let cacheCost =
        Decimal(usage.cached_input_tokens) * Decimal(cached) + Decimal(usage.writes) * Decimal(write ?? 0)
      let outputCost = Decimal(usage.output_tokens) * Decimal(output)
      return (inputMultiplier * (inputCost + cacheCost) + outputMultiplier * outputCost)
        / 1_000_000_000
    }
  }

  private static let telemetryMarkers = ["\"session_meta\"", "\"turn_context\"", "\"token_count\"", "\"model_rerouted\""]
    .map { Data($0.utf8) }

  private static let rates: [String: Rates] = [
    "gpt-6.3-astra": Rates(8_000, 400, 10_000, 40_000),
    "gpt-6.1-terra": Rates(1_000, 50, 1_250, 5_000),
    "gpt-6-luna": Rates(100, 10, 125, 500),
    "gpt-6.2-sol": Rates(2_000, 100, 2_500, 10_000),
    "gpt-5.4": Rates(2_500, 250, nil, 15_000),
    "gpt-5.4-2026-03-05": Rates(2_500, 250, nil, 15_000),
    "gpt-5.3-codex": Rates(1_750, 175, nil, 14_000, long: false),
  ]

  private var model: String?
  private var isOpenAI = false
  private var previous = TokenUsage.zero
  private var amount: Decimal = 0
  private var hasUsage = false
  private var incomplete = false
  private(set) var isPartial = false
  private var device: NSNumber?
  private var inode: NSNumber?
  private var offset: UInt64 = 0
  private var partialLine = Data()

  mutating func read(at url: URL) -> Decimal? {
    do {
      let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
      guard let size = (attributes[.size] as? NSNumber)?.uint64Value,
        let device = attributes[.systemNumber] as? NSNumber,
        let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
      if self.device != device || self.inode != inode || size < offset {
        self = Self()
        self.device = device
        self.inode = inode
      }
      guard !incomplete else { return nil }

      if size > offset {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: offset)
        while offset < size, let chunk = try file.read(upToCount: Int(min(size - offset, 65_536))),
          !chunk.isEmpty
        {
          offset += UInt64(chunk.count)
          partialLine.append(chunk)
          if let lastNewline = partialLine.lastIndex(of: 10) {
            for line in partialLine[..<lastNewline].split(separator: 10) {
              consume(line)
            }
            partialLine.removeSubrange(...lastNewline)
          }
          if incomplete { return nil }
        }
      }
      return hasUsage && partialLine.isEmpty ? amount : nil
    } catch {
      return nil
    }
  }

  private mutating func consume(_ line: Data) {
    // Skip message content entirely. Decode only telemetry records.
    guard Self.telemetryMarkers.contains(where: { line.range(of: $0) != nil }) else { return }
    guard let header = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
      let type = header["type"] as? String
    else {
      incomplete = true
      return
    }
    let subtype = (header["payload"] as? [String: Any])?["type"] as? String
    guard type == "session_meta" || type == "turn_context"
      || (type == "event_msg" && (subtype == "token_count" || subtype == "model_rerouted"))
    else { return }

    // A null info field is a valid rate-limit-only token event.
    guard let event = try? JSONDecoder().decode(Event.self, from: line) else {
      incomplete = true
      return
    }
    switch event.type {
    case "session_meta":
      isOpenAI = event.payload.model_provider == "openai"
      model = event.payload.model
    case "turn_context":
      model = event.payload.model
    case "event_msg" where event.payload.type == "model_rerouted":
      model = event.payload.to_model
    case "event_msg" where event.payload.type == "token_count":
      guard let info = event.payload.info else { return }
      let total = info.total_token_usage
      if previous.input_tokens == total.input_tokens,
        previous.cached_input_tokens == total.cached_input_tokens,
        previous.writes == total.writes,
        previous.output_tokens == total.output_tokens
      { return }

      // A gap or reset could hide another model or context tier. Never price it as one request.
      guard isOpenAI, let model, let modelRates = Self.rates[model],
        let expected = previous.adding(info.last_token_usage),
        expected.input_tokens == total.input_tokens,
        expected.cached_input_tokens == total.cached_input_tokens,
        expected.writes == total.writes,
        expected.output_tokens == total.output_tokens,
        let estimate = modelRates.estimate(info.last_token_usage)
      else {
        // Continued threads can begin with inherited usage. Resume from the
        // reported total and count only subsequent verifiable requests.
        previous = total
        isPartial = true
        return
      }
      previous = total
      amount += estimate
      hasUsage = true
    default:
      break
    }
  }
}

enum SessionSpendAlert {
  static let budgetKey = "sessionSpendBudgetUSD"
  static let watchesKey = "sessionSpendWatches"
  static let defaultBudget = 5
  static let budgets = 1...1_000

  static func crossings(_ sessions: [Session], watches: inout [String: Bool], budget: Int)
    -> [Session]
  {
    var crossed = [Session]()
    guard budgets.contains(budget) else { return crossed }
    for session in sessions {
      guard session.provider == .codex, watches[session.id] == false,
        let estimate = session.estimatedSpendUSD, estimate >= Decimal(budget)
      else { continue }
      watches[session.id] = true
      crossed.append(session)
    }
    return crossed
  }
}
