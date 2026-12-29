# Apple Development & Testing Guide

This directory contains the entitlements and `Info.plist` files used by the Xcode targets defined in [`project.yml`](../project.yml) (`CodemonMac`, `CodemonPhone`, and `CodemonWidget`).

## Build Modes

### 1. SwiftPM (Non-CloudKit Local Mac Build)
SwiftPM builds do **not** define `CLOUDKIT_BUILD`, so they require no Apple Developer signing or iCloud entitlements:

```sh
swift test
./build.sh
open .build/Codemon.app
```

In this mode `SyncStore.isLiveCloudKitAvailable` is `false` and CloudKit sync operations return `SyncError.notConfigured`.

### 2. XcodeGen + Xcode (Signed CloudKit Mac, iPhone, and Widget Builds)
`project.yml` defines `CLOUDKIT_BUILD` and configures automatic signing for:
- `CodemonMac` (`com.lingfei-li.Codemon`) — macOS menu-bar app using `Apple/Mac.entitlements` and `Resources/AppIcon.icns`
- `CodemonPhone` (`com.lingfei-li.Codemon.Phone`) — iPhone app using `Apple/Phone.entitlements`, `Apple/Phone.plist`, and `Phone/Assets.xcassets`
- `CodemonWidget` (`com.lingfei-li.Codemon.Phone.Widget`) — iOS WidgetKit extension embedded in `CodemonPhone`, using `Apple/Widget.entitlements` and `Apple/Widget.plist`

Generate or refresh `Codemon.xcodeproj` from a fresh checkout whenever `project.yml` or source files change:

```sh
xcodegen generate
open Codemon.xcodeproj
```

## Apple Account & Signing

- Sign in to your Apple Developer account in **Xcode → Settings → Accounts** (never commit credentials, API keys, certificates, or `.mobileprovision` files to the repository).
- Automatic signing is enabled (`CODE_SIGN_STYLE: Automatic`). If you are building under a different Apple Developer Team, override `DEVELOPMENT_TEAM` locally in Xcode or pass `DEVELOPMENT_TEAM=<YOUR_TEAM_ID>` to `xcodebuild` without committing personal credentials.
- Ensure the App IDs (`io.codemon.macos`, `com.lingfei-li.Codemon.Phone`, `com.lingfei-li.Codemon.Phone.Widget`) have the **iCloud (CloudKit)** capability enabled with container `iCloud.com.lingfei-li.Codemon`, and Push Notifications enabled on the Mac and iPhone apps.

## CloudKit Setup

All three targets share the private CloudKit database in container `iCloud.com.lingfei-li.Codemon`:
- **Record type:** `CodemonDashboard` (binary `payload` field). The shared dashboard uses `dashboard-v1`. Chat uses a separate encrypted `reply-v1-…` record for each paired Mac key. The dashboard stores references to monthly recap files.
- **Recap files** use a separate `CodemonRecap` record type with an `html` field of type Asset. Before releasing, deploy that schema from Development to Production in the CloudKit console. No query indexes are needed because the companion fetches each record by its ID. Use matching build configurations across devices. Debug uses Development and Release uses Production.
- **Subscription:** `codemon-dashboard-changes` (`CKQuerySubscription` with `shouldSendContentAvailable = true` for silent push updates; requires `UIBackgroundModes: remote-notification` in `Apple/Phone.plist`)
- Sign in to the same iCloud account on both the Mac and the iPhone (or iOS Simulator for live CloudKit testing). In Development environment, CloudKit creates the schema automatically on first save from `CodemonMac`.

## Chat device check

Use signed builds of both apps with the same CloudKit environment. Fixture mode disables Chat. Pair using the [Chat setup](../README.md#chat-v2-preview) and a disposable Git project.

1. Leave a completed local Codex turn unread. Verify that the phone displays the last excerpt only after pairing. Confirm a second local project also supports replies, and an active turn has no reply button.
2. Cancel device authentication and verify no new turn starts. Then authenticate and send a harmless question. Check that exactly one turn appears in the intended thread and compare the answer in Chat with the Mac.
3. Queue two messages and check their order. Mark the thread read and send another message from Chat.
4. Change the thread on the Mac while the composer is open. Verify a stale send is refused. Background the phone during another follow-up and check completion alerts with new reply alerts enabled.
5. Revoke access on Mac and verify the old key cannot deliver further requests. Confirm normal read receipts still sync.

## Local Testing

### iOS Simulator (Fixture Mode — No iCloud Account Required)
`CodemonPhone` supports a simulator-only fixture transport when launched with `-CodemonFixture`:
- Reads and writes `<App Documents>/dashboard.json` instead of CloudKit.
- Skips `UNUserNotificationCenter` registration and iCloud account checks so UI, metric thresholds, and mark-read flows can be tested offline.

### iOS Simulator & Device (Live CloudKit)
1. Run `CodemonMac` from Xcode (signed with `Apple/Mac.entitlements`) while signed into iCloud on macOS so it publishes `MacReport` snapshots.
2. Run `CodemonPhone` (which builds and embeds `CodemonWidget`) on an iPhone or iOS Simulator signed into the same iCloud account.
3. Add the **Codemon** widget on the iOS Home Screen to verify `CodemonWidget` timeline updates.

### Mac Read-Only Diagnostics
For local Mac session/metric verification without launching the UI:

```sh
.build/Codemon.app/Contents/MacOS/Codemon --diagnose
```
