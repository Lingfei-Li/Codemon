#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PHONE_ID_FILE="$ROOT/.build/phone-id"
ICLOUD_STATUS_FILE="$ROOT/.build/icloud-status.txt"
VERIFY_STATUS_FILE="$ROOT/.build/verify-status.txt"
DERIVED_DATA="$ROOT/.build/phone-verify"
UITEST_PROJECT_DIR="$ROOT/.build/phone-verify-uitests"
UITEST_DERIVED_DATA="$ROOT/.build/phone-verify-uitests-derived"
BUNDLE_ID="com.lingfei-li.Codemon.Phone"

SKIP_LIVE=0
SKIP_UI_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --skip-live) SKIP_LIVE=1 ;;
    --skip-ui-tests) SKIP_UI_TESTS=1 ;;
    -h|--help)
      echo "Usage: $0 [--skip-live] [--skip-ui-tests]"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

CURRENT_STAGE="init"
LAST_LOG=""

write_failure_status() {
  local exit_code=$?
  local icloud_status="unknown"
  if [[ -f "$ICLOUD_STATUS_FILE" ]]; then
    icloud_status="$(tr -d '\r\n' < "$ICLOUD_STATUS_FILE")"
  fi
  {
    echo "status: failed"
    echo "stage: $CURRENT_STAGE"
    echo "exit_code: $exit_code"
    echo "icloud: $icloud_status"
    if [[ -n "${UDID:-}" ]]; then
      echo "simulator: $UDID"
    fi
    if [[ -n "$LAST_LOG" && -f "$LAST_LOG" ]]; then
      echo "log: $LAST_LOG"
      echo "errors:"
      grep -E "error:|BUILD FAILED|Test Case .* failed|Assertion Failure" "$LAST_LOG" | tail -n 30 || tail -n 30 "$LAST_LOG"
    fi
  } > "$VERIFY_STATUS_FILE"
  echo "Verification failed at stage '$CURRENT_STAGE' (exit $exit_code). See $VERIFY_STATUS_FILE" >&2
  exit "$exit_code"
}
trap write_failure_status ERR

mkdir -p "$ROOT/.build" "$DERIVED_DATA"

CURRENT_STAGE="check-simulator"
if [[ ! -f "$PHONE_ID_FILE" ]]; then
  echo "Missing dedicated simulator UDID file: $PHONE_ID_FILE" >&2
  exit 1
fi
UDID="$(tr -d '[:space:]' < "$PHONE_ID_FILE")"
if [[ -z "$UDID" ]]; then
  echo "Empty simulator UDID in $PHONE_ID_FILE" >&2
  exit 1
fi

SIM_LINE="$(xcrun simctl list devices | grep "$UDID" || true)"
if [[ -z "$SIM_LINE" ]]; then
  echo "Dedicated simulator $UDID not found in simctl device list" >&2
  exit 1
fi
if [[ "$SIM_LINE" != *"(Booted)"* ]]; then
  echo "Dedicated simulator $UDID is not Booted ($SIM_LINE). Refusing to boot/modify simulators automatically." >&2
  exit 1
fi
echo "==> Verified dedicated Codemon simulator is booted: $UDID"

CURRENT_STAGE="xcodegen"
echo "==> Running xcodegen generate..."
LAST_LOG="$DERIVED_DATA/xcodegen.log"
xcodegen generate > "$LAST_LOG" 2>&1

CURRENT_STAGE="xcodebuild-phone"
echo "==> Building CodemonPhone (simulator, no device signing)..."
LAST_LOG="$DERIVED_DATA/xcodebuild-phone.log"
xcodebuild \
  -project "$ROOT/Codemon.xcodeproj" \
  -scheme CodemonPhone \
  -sdk iphonesimulator \
  -destination "id=$UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= \
  build > "$LAST_LOG" 2>&1

APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/Codemon.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Built app not found at $APP_PATH" >&2
  exit 1
fi
echo "==> Built $APP_PATH"

CURRENT_STAGE="swift-build-and-test"
echo "==> Running swift build and swift test for Mac Codemon..."
LAST_LOG="$DERIVED_DATA/swift-test.log"
swift build > "$LAST_LOG" 2>&1
swift test >> "$LAST_LOG" 2>&1
MAC_BIN="$(swift build --show-bin-path)/Codemon"
if [[ ! -x "$MAC_BIN" ]]; then
  echo "Mac executable not found at $MAC_BIN" >&2
  exit 1
fi

CURRENT_STAGE="export-dashboard"
EXPORT_JSON="$ROOT/.build/exported-dashboard.json"
echo "==> Exporting Mac SyncState JSON (no upload) to $EXPORT_JSON..."
LAST_LOG="$DERIVED_DATA/export-dashboard.log"
"$MAC_BIN" --export-dashboard "$EXPORT_JSON" > "$LAST_LOG" 2>&1
eval "$(python3 "$ROOT/scripts/fixture_helper.py" validate "$EXPORT_JSON" --shell)"
EXPORT_DEVICE_COUNT="$FIXTURE_DEVICE_COUNT"
EXPORT_RUNNING="$FIXTURE_RUNNING"
EXPORT_UNREAD="$FIXTURE_UNREAD"
echo "==> Exported fixture summary: devices=$EXPORT_DEVICE_COUNT running=$EXPORT_RUNNING unread=$EXPORT_UNREAD metrics=$FIXTURE_METRICS agents=$FIXTURE_AGENTS activities=$FIXTURE_ACTIVITIES"

CURRENT_STAGE="simctl-install"
echo "==> Installing CodemonPhone onto dedicated simulator $UDID..."
LAST_LOG="$DERIVED_DATA/simctl-install.log"
xcrun simctl install "$UDID" "$APP_PATH" > "$LAST_LOG" 2>&1

LIVE_RESULT="skipped"
if [[ "$SKIP_LIVE" -eq 0 ]]; then
  CURRENT_STAGE="live-launch"
  echo "==> Launching CodemonPhone in normal (live iCloud) mode..."
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  LAST_LOG="$DERIVED_DATA/simctl-launch-live.log"
  xcrun simctl launch "$UDID" "$BUNDLE_ID" > "$LAST_LOG" 2>&1
  sleep 4
  xcrun simctl io "$UDID" screenshot "$ROOT/.build/phone-live.png" >> "$LAST_LOG" 2>&1
  LIVE_RESULT="captured (.build/phone-live.png)"
  echo "==> Captured live screenshot: $ROOT/.build/phone-live.png"
fi

CURRENT_STAGE="fixture-container"
DATA_CONTAINER="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)"
DOCS_DIR="$DATA_CONTAINER/Documents"
mkdir -p "$DOCS_DIR"
FIXTURE_DEST="$DOCS_DIR/dashboard.json"

UI_EXPORT_RESULT="skipped"
UI_SYNTHETIC_RESULT="skipped"
POST_MARK_READ_SUMMARY="skipped"

if [[ "$SKIP_UI_TESTS" -eq 0 ]]; then
  CURRENT_STAGE="uitest-project-gen"
  echo "==> Generating standalone UI test project under $UITEST_PROJECT_DIR..."
  mkdir -p "$UITEST_PROJECT_DIR"
  cp "$ROOT/scripts/ui-tests/project.yml" "$UITEST_PROJECT_DIR/project.yml"
  cp "$ROOT/scripts/ui-tests/HostApp.swift" "$UITEST_PROJECT_DIR/HostApp.swift"
  cp "$ROOT/scripts/ui-tests/CodemonPhoneUITests.swift" "$UITEST_PROJECT_DIR/CodemonPhoneUITests.swift"
  LAST_LOG="$DERIVED_DATA/uitest-xcodegen.log"
  xcodegen generate --spec "$UITEST_PROJECT_DIR/project.yml" --project "$UITEST_PROJECT_DIR" > "$LAST_LOG" 2>&1

  CURRENT_STAGE="uitest-exported-fixture"
  echo "==> Placing Mac-exported SyncState at $FIXTURE_DEST and verifying via XCTest UI..."
  cp "$EXPORT_JSON" "$FIXTURE_DEST"
  LAST_LOG="$DERIVED_DATA/uitest-exported.log"
  TEST_RUNNER_CODEMON_EXPECTED_DEVICES="$EXPORT_DEVICE_COUNT" \
  TEST_RUNNER_CODEMON_EXPECTED_RUNNING="$EXPORT_RUNNING" \
  TEST_RUNNER_CODEMON_EXPECTED_UNREAD="$EXPORT_UNREAD" \
  xcodebuild \
    -project "$UITEST_PROJECT_DIR/CodemonPhoneUITests.xcodeproj" \
    -scheme CodemonPhoneUITests \
    -sdk iphonesimulator \
    -destination "id=$UDID" \
    -derivedDataPath "$UITEST_DERIVED_DATA" \
    -only-testing:CodemonPhoneUITests/CodemonPhoneUITests/testExportedFixtureRenders \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY=- \
    DEVELOPMENT_TEAM= \
    PROVISIONING_PROFILE_SPECIFIER= \
    test > "$LAST_LOG" 2>&1
  UI_EXPORT_RESULT="passed (devices=$EXPORT_DEVICE_COUNT running=$EXPORT_RUNNING unread=$EXPORT_UNREAD)"
  echo "==> Exported fixture UI test passed!"

  CURRENT_STAGE="uitest-synthetic-mark-read"
  SYNTHETIC_JSON="$ROOT/.build/synthetic-dashboard.json"
  echo "==> Generating synthetic realistic fixture at $SYNTHETIC_JSON..."
  python3 "$ROOT/scripts/fixture_helper.py" generate-synthetic "$SYNTHETIC_JSON" > "$DERIVED_DATA/synthetic-fixture.log"
  cp "$SYNTHETIC_JSON" "$FIXTURE_DEST"

  echo "==> Running synthetic dashboard + Mark Read XCTest UI..."
  LAST_LOG="$DERIVED_DATA/uitest-synthetic.log"
  TEST_RUNNER_CODEMON_SCREENSHOT_BEFORE="$ROOT/.build/phone-dashboard.png" \
  TEST_RUNNER_CODEMON_SCREENSHOT_AFTER="$ROOT/.build/phone-after.png" \
  xcodebuild \
    -project "$UITEST_PROJECT_DIR/CodemonPhoneUITests.xcodeproj" \
    -scheme CodemonPhoneUITests \
    -sdk iphonesimulator \
    -destination "id=$UDID" \
    -derivedDataPath "$UITEST_DERIVED_DATA" \
    -only-testing:CodemonPhoneUITests/CodemonPhoneUITests/testSyntheticFixtureDashboardAndMarkRead \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY=- \
    DEVELOPMENT_TEAM= \
    PROVISIONING_PROFILE_SPECIFIER= \
    test > "$LAST_LOG" 2>&1

  POST_MARK_READ_SUMMARY="$(python3 "$ROOT/scripts/fixture_helper.py" validate "$FIXTURE_DEST")"
  eval "$(python3 "$ROOT/scripts/fixture_helper.py" validate "$FIXTURE_DEST" --shell)"
  if [[ "$FIXTURE_UNREAD" -ne 0 || "$FIXTURE_RUNNING" -ne 2 ]]; then
    echo "Unexpected post-mark-read fixture state: $POST_MARK_READ_SUMMARY" >&2
    exit 1
  fi
  UI_SYNTHETIC_RESULT="passed (single mark-read 3->1, mark-all-read 1->0, running preserved at 2)"
  echo "==> Synthetic fixture + Mark Read UI test passed! Post-mark-read JSON: $POST_MARK_READ_SUMMARY"

  # Restore Mac-exported fixture JSON into Documents/dashboard.json and restore normal non-fixture launch
  cp "$EXPORT_JSON" "$FIXTURE_DEST"
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" > "$DERIVED_DATA/simctl-restore-live.log" 2>&1 || true
else
  CURRENT_STAGE="fixture-launch-manual"
  cp "$EXPORT_JSON" "$FIXTURE_DEST"
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  LAST_LOG="$DERIVED_DATA/simctl-launch-fixture.log"
  xcrun simctl launch "$UDID" "$BUNDLE_ID" -CodemonFixture > "$LAST_LOG" 2>&1
  sleep 3
  xcrun simctl io "$UDID" screenshot "$ROOT/.build/phone-dashboard.png" >> "$LAST_LOG" 2>&1
fi

ICLOUD_STATUS="unknown"
if [[ -f "$ICLOUD_STATUS_FILE" ]]; then
  ICLOUD_STATUS="$(tr -d '\r\n' < "$ICLOUD_STATUS_FILE")"
fi

CURRENT_STAGE="write-status"
{
  echo "status: completed"
  echo "timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "simulator: $UDID"
  echo "icloud: $ICLOUD_STATUS"
  echo "xcodebuild_phone: passed (CodemonPhone + CodemonWidget, ad-hoc simulator signing, no team/device signing)"
  echo "mac_swift_tests: passed"
  echo "mac_export: passed (devices=$EXPORT_DEVICE_COUNT, running=$EXPORT_RUNNING, unread=$EXPORT_UNREAD, no upload)"
  echo "live_launch: $LIVE_RESULT"
  echo "uitest_exported_fixture: $UI_EXPORT_RESULT"
  echo "uitest_synthetic_mark_read: $UI_SYNTHETIC_RESULT"
  echo "fixture_disk_after_mark_read: $POST_MARK_READ_SUMMARY"
  echo "screenshots:"
  [[ -f "$ROOT/.build/phone-live.png" ]] && echo "  - .build/phone-live.png"
  [[ -f "$ROOT/.build/phone-dashboard.png" ]] && echo "  - .build/phone-dashboard.png"
  [[ -f "$ROOT/.build/phone-after.png" ]] && echo "  - .build/phone-after.png"
} > "$VERIFY_STATUS_FILE"

echo "==> Verification complete! Summary written to $VERIFY_STATUS_FILE"
cat "$VERIFY_STATUS_FILE"
