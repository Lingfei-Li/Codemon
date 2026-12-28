import SQLite3
import XCTest

@testable import Codemon

final class CodexReplyRunnerTests: XCTestCase {
  private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  private let thread = UUID().uuidString
  private var scanner: Codemon.Scanner { Codemon.Scanner(home: home) }
  private var cli: URL { home.appendingPathComponent("codex") }

  private func sql(_ file: String, _ statement: String) throws {
    var db: OpaquePointer?
    let url = home.appendingPathComponent(".codex/\(file).sqlite")
    XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
  }

  override func setUpWithError() throws {
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"),
      withIntermediateDirectories: true)
    try sql("state_5", """
      CREATE TABLE threads(id,rollout_path,name,title,first_user_message,archived,source,agent_role,cwd);
      INSERT INTO threads VALUES('\(thread)','rollout-\(thread).jsonl','Title','','',0,'local',NULL,'\(home.path)');
      CREATE TABLE thread_read_receipts(thread_id,first_unread_turn,last_published_turn,revision);
      INSERT INTO thread_read_receipts VALUES('\(thread)','a','b',1);
      """)
    try sql("thread_history_1", """
      CREATE TABLE thread_turns(thread_id,turn_id,status,rollout_ordinal,final_agent_item_id);
      INSERT INTO thread_turns VALUES('\(thread)','a','completed',1,'first'), ('\(thread)','b','completed',2,'last');
      CREATE TABLE thread_items(thread_id,turn_id,item_type,item_id,item_json,rollout_ordinal);
      INSERT INTO thread_items VALUES('\(thread)','b','agentMessage','last','{"text":"Should I continue?"}',2);
      """)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: home)
  }

  func testEligibilityNeedsOptInAndLatestCompletedUnreadPreview() throws {
    let normal = try XCTUnwrap(scanner.codex().first)
    XCTAssertEqual(normal.questionMarker, "b")
    XCTAssertNil(normal.quickReplyDirectory)
    XCTAssertNil(normal.quickReplyMarker)
    let idle = try XCTUnwrap(scanner.codex(quickReply: true).first)
    XCTAssertEqual(idle.markers, ["a", "b"])
    XCTAssertEqual(idle.quickReplyDirectory, home.resolvingSymlinksInPath().path)
    XCTAssertEqual(idle.quickReplyMarker, "b")
    XCTAssertEqual(idle.preview, "Should I continue?")
    try sql("thread_history_1", "INSERT INTO thread_turns VALUES('\(thread)','c','interrupted',3,NULL);")
    XCTAssertNil(try scanner.codex(quickReply: true).first?.quickReplyMarker)
    try sql("thread_history_1", "DELETE FROM thread_turns WHERE turn_id='c'; DELETE FROM thread_items;")
    XCTAssertNil(try scanner.codex(quickReply: true).first?.quickReplyMarker)
  }

  func testQueuedReplyCanResumeReadThreadButNeverANewerTurn() async throws {
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    try sql("state_5", "UPDATE thread_read_receipts SET first_unread_turn=NULL;")
    XCTAssertTrue(try scanner.codex(quickReply: true).isEmpty)
    try stub("cat > \"$8\"")
    let answer = try await CodexReplyRunner.execute(session: session, prompt: "Test", executable: cli,
      scanner: scanner, timeout: .seconds(2))
    XCTAssertEqual(answer, "Test")
    try sql("thread_history_1", "INSERT INTO thread_turns VALUES('\(thread)','c','completed',3,'other');")
    do {
      _ = try await CodexReplyRunner.execute(session: session, prompt: "Test", executable: cli,
        scanner: scanner, timeout: .seconds(2))
      XCTFail("Cannot answer a superseded turn")
    } catch CodexReplyRunner.Failure.stale {}
  }

  func testRunnerRejectsBusyThreadEvenAfterSuccessfulScan() async throws {
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    try sql("thread_history_1", "INSERT INTO thread_turns VALUES('\(thread)','c','inProgress',3,NULL);")
    do {
      _ = try await CodexReplyRunner.execute(session: session, prompt: "Continue", executable: cli,
        scanner: scanner, timeout: .seconds(2))
      XCTFail("Should refuse a concurrent turn")
    } catch CodexReplyRunner.Failure.stale {}
  }

  func testRetargetedProjectLinkIsRejected() async throws {
    let link = home.appendingPathComponent("project")
    let fm = FileManager.default
    try fm.createSymbolicLink(at: link, withDestinationURL: home)
    try sql("state_5", "UPDATE threads SET cwd='\(link.path)';")
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    XCTAssertEqual(session.quickReplyDirectory, home.resolvingSymlinksInPath().path)
    try fm.removeItem(at: link)
    try fm.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent(".codex"))
    do {
      _ = try await CodexReplyRunner.execute(session: session, prompt: "Continue", executable: cli,
        scanner: scanner, timeout: .seconds(2))
      XCTFail("Must reject changed thread directories")
    } catch CodexReplyRunner.Failure.stale {}
  }

  func testRefuseDirectoryMismatchBeforeLaunch() async throws {
    var session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    session.quickReplyDirectory = home.appendingPathComponent("other").path
    do {
      _ = try await CodexReplyRunner.execute(session: session, prompt: "Continue", executable: cli,
        scanner: scanner, timeout: .seconds(2))
      XCTFail("The working directory must match the live thread")
    } catch CodexReplyRunner.Failure.stale {}
  }

  func testResumeUsesLocalSessionAndLiteralStdin() async throws {
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    try stub("""
      [ "$1 $2 $3 $4 $5 $6 $7" = "exec --sandbox read-only --ignore-user-config --skip-git-repo-check resume --output-last-message" ]
      [ "$9" = "\(thread)" ] && [ "${10}" = "-" ] && [ "$#" = 10 ] || exit 2
      [ "$PWD" -ef "$HOME" ]
      [ "$CODEX_HOME" = "$HOME/.codex" ]
      echo "Unrelated logs"
      cat > "$8"
      """)
    let prompt = "--help '$(echo hello)'\n你好"
    let answer = try await CodexReplyRunner.execute(session: session, prompt: prompt,
      executable: cli, scanner: scanner, timeout: .seconds(3))
    XCTAssertEqual(answer, prompt)
  }

  func testActiveWriterIsDifferentFromAnAmbiguousCLIError() async throws {
    let row = try XCTUnwrap(scanner.codex(quickReply: true).first)
    try stub("echo 'thread-store conflict: thread \(thread) already has an active writer' >&2; exit 1")
    do {
      _ = try await CodexReplyRunner.execute(session: row, prompt: "Test", executable: cli,
        scanner: scanner, timeout: .seconds(2))
      XCTFail("Must report that another process owns this thread")
    } catch CodexReplyRunner.Failure.openThread {}
    try stub("echo 'unrelated CLI failure' >&2; exit 1")
    do {
      _ = try await CodexReplyRunner.execute(session: row, prompt: "Test", executable: cli,
        scanner: scanner, timeout: .seconds(2))
      XCTFail("Must not offer a second delivery on an ambiguous error")
    } catch CodexReplyRunner.Failure.failed {}
  }

  func testQueueAnswerMustMatchOurClientMessage() throws {
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    try sql("thread_history_1", """
      ALTER TABLE thread_turns ADD COLUMN first_user_item_id;
      UPDATE thread_turns SET first_user_item_id='input' WHERE turn_id='b';
      INSERT INTO thread_items VALUES('\(thread)','b','userMessage','input','{"clientId":"ours"}',1);
      """)
    XCTAssertNil(try scanner.queuedAnswer(session: session, requestID: "unrelated"))
    XCTAssertEqual(try scanner.queuedAnswer(session: session, requestID: "ours"), "Should I continue?")
  }

  func testTimeoutStopsWaiting() async throws {
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    try stub("exec sleep 10")
    do {
      _ = try await CodexReplyRunner.execute(session: session, prompt: "Hello",
        executable: cli, scanner: scanner, timeout: .milliseconds(100))
      XCTFail("Expected timeout")
    } catch CodexReplyRunner.Failure.timeout {}
  }

  private func stub(_ body: String) throws {
    try ("#!/bin/sh\nset -eu\n" + body).write(to: cli, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
  }
}

extension CodexReplyRunnerTests {
  func testReadChatRequiresVerifiedParentAndLatestAnswer() throws {
    let session = try XCTUnwrap(scanner.codex(quickReply: true).first)
    let request = QuickReplyRequest(id: "phone", sessionID: session.id, marker: "b",
      prompt: "Continue", created: Date(), status: .running)
    try sql("state_5", "UPDATE thread_read_receipts SET first_unread_turn=NULL,last_published_turn='c';")
    try sql("thread_history_1", """
      ALTER TABLE thread_turns ADD COLUMN first_user_item_id;
      INSERT INTO thread_turns VALUES('\(thread)','c','completed',3,'answer','question');
      INSERT INTO thread_items VALUES('\(thread)','c','userMessage','question','{"clientId":"phone"}',3),
        ('\(thread)','c','agentMessage','answer','{"text":"Done"}',4);
      """)
    XCTAssertEqual(try scanner.chatOffers([session.id]).first?.marker, "c")
    XCTAssertEqual(try scanner.nextOffer(after: request, result: "Done")?.marker, "c")
    XCTAssertNil(try scanner.nextOffer(after: request, result: "Different"))
    try sql("thread_history_1", "UPDATE thread_items SET item_json='{}' WHERE item_id='question';")
    XCTAssertNil(try scanner.nextOffer(after: request, result: "Done"))
    try sql("thread_history_1", """
      UPDATE thread_items SET item_json='{"content":[{"text":"Continue"}]}' WHERE item_id='question';
      """)
    XCTAssertNotNil(try scanner.nextOffer(after: request, result: "Done"))
    let history = try scanner.chatWindow(ChatWindow(sessionID: session.id, opened: Date()))
    XCTAssertEqual(history.turns?.last, ChatTurn(id: "c", prompt: "Continue", answer: "Done", running: false))
    try sql("thread_history_1", "INSERT INTO thread_turns VALUES('\(thread)','d','inProgress',4,NULL,NULL);")
    XCTAssertNil(try scanner.nextOffer(after: request, result: "Done"))
  }
}
