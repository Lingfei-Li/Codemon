<div align="center">
  <img src="website/assets/app-icon-128.png" alt="Codemon app icon" width="96">

  # Codemon

  **Keep an eye on your coding agents. Get back to building.**

  A native menu-bar monitor for macOS, with an optional iPhone companion.
  See running sessions, unread replies, and system stats at a glance.

  [Explore codemon.io](https://codemon.io) · [Try the demo](https://codemon.io/#demo) · [Get started](#get-started) · [iPhone setup](#iphone-and-icloud)

  <img src="website/art/caravan.png" alt="Codemon's pixel-art caravan of coding agents" width="720">
</div>

---

## Your agents, all in one place

Codemon lives in your menu bar and brings together Codex, Claude Code, and Antigravity. It is free and open source, needs no Codemon account, and reads local agent data on your Mac. Optional private iCloud sync brings a snapshot to iPhone.

- **Know what's running.** See active sessions and unread replies across supported agents, plus CPU, RAM, and SSD usage.
- **Catch the next reply.** Get optional alerts and five-minute reminders; expand activity previews in the Mac panel.
- **Take a glance on iPhone.** View synced counts and Mac stats in the app, Home Screen widget, and Live Activity.
- **Make it yours.** Pick an appearance and configure alerts in the app or through the local Codex MCP server.
- **Keep control of your data.** Local monitoring works without a Codemon server. iCloud sync is optional; message previews stay on your Mac.

## Get started

You need macOS 14 or later and Xcode. From the repository root:

```sh
swift test
./build.sh
open .build/Codemon.app
```

This creates an ad hoc signed Mac app for local monitoring; it does **not** enable iCloud sync. Quit any running copy before installing a new build. Copy the app to `~/Applications` if you want to keep it there, then open it and allow notifications if you want alerts.

## iPhone and iCloud

The iPhone app, widget, and Live Activity require a signed CloudKit build and the same iCloud account on both devices. The iPhone app is built from source; it is not currently offered as a public download on the website.

1. Set up an Apple Developer team, signing, and the shared CloudKit container as described in the [Apple development guide](Apple/README.md).
2. Generate and open the Xcode project with `xcodegen generate` and `open Codemon.xcodeproj`.
3. Build and run the signed **CodemonMac** and **CodemonPhone** targets. Enable **Sync via iCloud** on the Mac and add the Codemon widget on iPhone if desired.
4. Use the iPhone **Live Activity** setting to turn the Lock Screen and Dynamic Island display on or off. Background updates depend on iOS scheduling; a stale report means the Mac's last update is old.

Local monitoring requires no iCloud account. Sync shares session titles, counts, read markers, and Mac metrics through your private iCloud database; activity message previews are not included. Signed builds must use the same CloudKit container and environment.

---

## How it works

## Activity previews

The Mac panel keeps system readings above a scrolling Activity list. Click a message or its title to expand the latest available excerpt (up to 1,600 characters). Select text to copy it. Only the checkmark and **Mark all read** dismiss replies in the panel.

Local and Mac mini Codex sessions show the latest unread final reply or a running progress update. Claude Code uses assistant text blocks, and Antigravity uses the latest indexed agent message. Codex Cloud remains status-only for previews. If a source goes offline, the panel can display the last preview from this run. Previews stay in memory and are excluded from notifications, saved unread state, and iCloud reports.

## System usage

The panel shows CPU utilization across all cores since the previous sample, estimated physical RAM in use (non-purgeable internal pages, wired memory and compressed storage), and startup SSD usage (Data volume allocations less reclaimable space, divided by total APFS capacity). CPU needs two samples and may briefly show a dash at launch. RAM uses GiB and disk capacity uses decimal GB.

The RAM row shows a usage bar, percentage used and used/total GiB. The SSD estimate subtracts the difference between available capacity for important usage and physically free space.

CPU, RAM, and SSD warnings appear in the menu bar when usage exceeds their configured thresholds. The limits can be changed in settings; set a limit to 100% to turn off that warning.

### Local diagnostics

For a read-only console check, run `.build/Codemon.app/Contents/MacOS/Codemon --diagnose`.

## Configure Codemon with Codex

Codemon includes a local MCP server for changing the Mac app’s appearance, new-reply alerts, and five-minute reminders. After installing the app in `/Applications`, register it with Codex:

```sh
codex mcp add codemon -- /Applications/Codemon.app/Contents/MacOS/Codemon --mcp
```

If you installed it elsewhere, substitute the full path to its `Contents/MacOS/Codemon` executable. Restart Codex if needed, then ask, for example, “Turn off Codemon reminders” or “Set Codemon’s appearance to Dusk.” The server runs locally over standard input and output; it does not read session data or credentials. It configures this Mac only. Notification permissions still need to be granted in macOS System Settings. iCloud sync is managed in the app.

## How counting works

Codemon checks local data every five seconds while running. A running session means a turn in progress. An unread message means a completed reply, excluding individual streaming updates.

| Source | Session detection | Unread behavior |
| --- | --- | --- |
| Codex | Active turns from ~/.codex/thread_history_1.sqlite mapped to unarchived top-level threads in state_5.sqlite | Uses native read receipts and completed turns. Falls back to one per unread thread if turn history cannot be matched. |
| Codex · Mac mini | Read-only SSH query of the mini’s Codex databases via the executable ~/.local/bin/mini-run helper when present | Independent native receipts, included in the combined menu-bar totals. |
| Codex · Cloud | Unarchived top-level Codex Cloud sessions with active status | Native first-unread positions and completed turn IDs when available. A dash means the service omitted read receipts. |
| Antigravity | Top-level running or non-idle sessions in ~/.gemini/antigravity/conversation_summaries.db | A changed idle step count after user input signals a possible reply. |
| Claude Code | Top-level UUID transcripts in ~/.claude/projects. Activity without a final assistant response expires after 30 minutes of inactivity. | Detects a new final assistant response in the last 256 KiB of a transcript. |

Codex Cloud uses the read-only ListThreads and ListTurns operations of the [Codex Cloud client protocol](https://github.com/openai/codex/tree/main/codex-rs/cloud-client). It checks about every 15 seconds, with a one-minute retry delay after an error. The app reads the existing Codex CLI access token and account ID from ~/.codex/auth.json for requests to codex-cloud-backend.chatgpt.com. It uses an ephemeral HTTPS session, rejects redirects, and does not save credentials or refresh tokens. Sign in again through Codex if that login expires. Cloud status and read receipt availability are independent. Missing receipts pause unread updates and reminders without blocking running counts. The protocol may change with Codex updates.

The mini is checked about every 15 seconds independently of local scans. A failed check preserves unread state, pauses remote reminders and excludes unverified running sessions. Session IDs, titles, running flags, turn identifiers and a bounded assistant message excerpt return over SSH. No project files or credentials are copied.

Claude Code and Antigravity use local acknowledgements. Click the checkmark beside a session to clear it, or use **Mark all read**. These controls only change Codemon. Reading a Codex reply in its original app also clears the corresponding item here. Ordinary ChatGPT and Claude web chats are outside coverage. The local file formats can change. Interrupted work, background steps, and multiple completions between scans may affect counts.

## Alerts and privacy

Allow notifications when macOS asks. The gear menu independently controls alerts for new replies and one reminder per reply still unread five minutes after detection. The initial scan quietly imports existing Codex unread items and establishes a baseline for other apps. Reminders resume after sleep or relaunch on the next successful check. All agents share one notification. New alerts and reminders replace it with the latest agent, session title and unread total. Reading replies updates an existing notification quietly. Clearing the last one removes it. Dismissing a banner leaves the reply unread.

The app uses read-only SQLite connections and reads Claude transcript tails locally. It keeps identifiers, completion markers, and reminder state in user defaults. Both new-reply and five-minute reminder banners show the coding agent and the session title. Untitled sessions use a short ID. Notification previews can expose session titles on the lock screen depending on macOS settings. Remote monitoring needs the configured SSH helper. Cloud checks require connectivity. Local monitoring works offline.

## License

Codemon is open source under the [MIT License](LICENSE).
