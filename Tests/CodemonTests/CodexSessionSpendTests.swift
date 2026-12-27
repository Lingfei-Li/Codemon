import SQLite3
import XCTest

@testable import Codemon

final class CodexSessionSpendTests: XCTestCase {
  private let meta = #"{"type":"session_meta","payload":{"model_provider":"openai"}}"#

  func testIncrementalReadIgnoresDuplicatesAndPricesTheModelForEachRequest() throws {
    let url = try rollout([
      meta,
      model("gpt-5.3-codex"),
      usage(total: tokens(100_000, 20_000, 0, 10_000), last: tokens(100_000, 20_000, 0, 10_000)),
      usage(total: tokens(100_000, 20_000, 0, 10_000), last: tokens(100_000, 20_000, 0, 10_000)),
    ])
    var reader = CodexSessionSpend()
    XCTAssertEqual(reader.read(at: url), Decimal(string: "0.2835"))
    XCTAssertEqual(reader.read(at: url), Decimal(string: "0.2835"))

    let next = usage(
      total: tokens(400_000, 40_000, 10_000, 30_000),
      last: tokens(300_000, 20_000, 10_000, 20_000))
    try append(model("gpt-6.2-sol") + "\n" + next, to: url)
    XCTAssertNil(reader.read(at: url), "An incomplete write should retry on the next scan")
    try append("\n", to: url)
    // Sol's long-context rates apply to 270k ordinary input, 20k cache reads,
    // 10k cache writes, and 20k output. Reasoning is already included in output.
    XCTAssertEqual(reader.read(at: url), Decimal(string: "1.7175"))
  }

  func testAstraAndTerraAfterInheritedUsage() throws {
    let request = tokens(100_000, 20_000, 10_000, 10_000)
    let url = try rollout([
      meta, model("gpt-6.3-astra"),
      usage(total: tokens(200_000, 40_000, 20_000, 20_000), last: request),
      usage(total: tokens(300_000, 60_000, 30_000, 30_000), last: request),
      model("gpt-6.1-terra"),
      usage(total: tokens(400_000, 80_000, 40_000, 40_000), last: request)
    ])
    var reader = CodexSessionSpend()
    XCTAssertEqual(reader.read(at: url), Decimal(string: "1.2015"))
    XCTAssertTrue(reader.isPartial)
  }

  func testMissingPricingAndGapsAreUnavailable() throws {
    let complete = usage(total: tokens(200, 0, 0, 50), last: tokens(200, 0, 0, 50))
    let gap = usage(total: tokens(200, 0, 0, 50), last: tokens(100, 0, 0, 25))
    for lines in [
      [meta, model("unknown-model"), complete],
      [meta, model("gpt-6.2-sol"), gap],
      [meta, complete],
      [#"{"type":"session_meta","payload":{"model_provider":"custom"}}"#, model("gpt-6.2-sol"), complete],
    ] {
      var reader = CodexSessionSpend()
      XCTAssertNil(reader.read(at: try rollout(lines)))
    }
  }

  func testCostSwitchLeavesRunningSessionsVisible() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = home.appendingPathComponent(".codex")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let request = tokens(1000, 0, 0, 100)
    let file = try rollout([meta, model("gpt-6.3-astra"), usage(total: request, last: request)])
    func create(_ name: String, _ sql: String) {
      var db: OpaquePointer?
      XCTAssertEqual(sqlite3_open(folder.appendingPathComponent(name).path, &db), SQLITE_OK)
      defer { sqlite3_close(db) }
      XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }
    create("state_5.sqlite", """
      CREATE TABLE threads(id,rollout_path,name,title,first_user_message,archived,source,agent_role);
      INSERT INTO threads VALUES('id','\(file.path)','Demo','','',0,'local',NULL);
      CREATE TABLE thread_read_receipts(thread_id,first_unread_turn,last_published_turn,revision);
      """)
    create("thread_history_1.sqlite", """
      CREATE TABLE thread_turns(thread_id,status);
      INSERT INTO thread_turns VALUES('id','inProgress');
      """)
    let scanner = Codemon.Scanner(home: home)
    for enabled in [true, false, true] {
      let session = try XCTUnwrap(scanner.codex(estimateCosts: enabled).first)
      XCTAssertTrue(session.running)
      XCTAssertEqual(session.estimatedSpendUSD, enabled ? Decimal(string: "0.012") : nil)
    }
  }

  private func model(_ model: String) -> String {
    #"{"type":"turn_context","payload":{"model":"\#(model)"}}"#
  }

  private func tokens(_ input: Int, _ cached: Int, _ writes: Int, _ output: Int) -> String {
    #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"cache_write_input_tokens":\#(writes),"output_tokens":\#(output),"reasoning_output_tokens":1}"#
  }

  private func usage(total: String, last: String) -> String {
    #"{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":\#(total),"last_token_usage":\#(last)}}}"#
  }

  private func rollout(_ lines: [String]) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    addTeardownBlock { try FileManager.default.removeItem(at: url) }
    return url
  }

  private func append(_ text: String, to url: URL) throws {
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.seekToEnd()
    try file.write(contentsOf: Data(text.utf8))
  }
}
