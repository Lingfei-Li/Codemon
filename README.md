# Codemon

A native macOS 14+ menu-bar monitor for local AI coding sessions and Codex sessions on the Mac mini and in Codex Cloud. The waveform shows the number of running sessions, followed by a circle and the unread reply count. Click it for a breakdown by app, recent activity, and notification settings.

## Activity previews

The Mac panel keeps system readings above a scrolling Activity list. Click a message or its title to expand the latest available excerpt (up to 1,600 characters). Select text to copy it. Only the checkmark and **Mark all read** dismiss replies in the panel.

Local and Mac mini Codex sessions show the latest unread final reply or a running progress update. Claude Code uses assistant text blocks, and Antigravity uses the latest indexed agent message. Codex Cloud remains status-only for previews. If a source goes offline, the panel can display the last preview from this run. Previews stay in memory and are excluded from notifications, saved unread state, and iCloud reports.

## System usage

The panel shows CPU utilization across all cores since the previous sample, estimated physical RAM in use (non-purgeable internal pages, wired memory and compressed storage), and startup SSD usage (Data volume allocations less reclaimable space, divided by total APFS capacity). CPU needs two samples and may briefly show a dash at launch. RAM uses GiB and disk capacity uses decimal GB.

The RAM row shows a usage bar, percentage used and used/total GiB. The SSD estimate subtracts the difference between available capacity for important usage and physically free space.

Each CPU, RAM usage or SSD reading strictly above 90% appears beside the session counts in the menu bar. Each clears independently at 90% or below. Warnings appear in orange above 90% and turn red at exactly 100%. The panel uses the same colors.

## Build and run

With Xcode installed, run these commands from the repository root.

```sh
swift test
./build.sh
open .build/Codemon.app
```

The build script creates an ad hoc signed application for local use. Quit any running copy before installing a new build. To install, copy the app into ~/Applications. Launch the app bundle to register for macOS notifications. For a read-only console check, run `.build/Codemon.app/Contents/MacOS/Codemon --diagnose`.

## Configure Codemon with Codex

Codemon includes a local MCP server for changing the Mac app’s appearance, new-reply alerts, and five-minute reminders. After installing the app in `/Applications`, register it with Codex:

```sh
codex mcp add codemon -- /Applications/Codemon.app/Contents/MacOS/Codemon --mcp
```

If you installed it elsewhere, substitute the full path to its `Contents/MacOS/Codemon` executable. Restart Codex if needed, then ask, for example, “Turn off Codemon reminders” or “Set Codemon’s appearance to Linear.” The server runs locally over standard input and output; it does not read session data or credentials. It configures this Mac only. Notification permissions still need to be granted in macOS System Settings. iCloud sync is managed in the app.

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
