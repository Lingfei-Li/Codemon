# Codemon

A native macOS 14+ menu-bar monitor for local AI coding sessions. The waveform shows the number of running sessions, followed by a circle and the unread reply count. Click it for a breakdown by app, recent activity, and notification settings.

## System usage

The panel shows CPU utilization across all cores since the previous sample, estimated physical RAM in use (non-purgeable internal pages, wired memory and compressed storage), and occupied space on the startup SSD (total capacity less available space on the Data volume). CPU needs two samples and may briefly show a dash at launch. RAM uses GiB and disk capacity uses decimal GB.

Every metric strictly above 80% appears beside the session counts in the menu bar. Each clears independently at 80% or below. These warnings are visual only.

## Build and run

With Xcode installed, run these commands from the repository root.

```sh
swift test
./build.sh
open .build/Codemon.app
```

The build script creates an ad hoc signed application for local use. Quit any running copy before installing a new build. To install, copy the app into ~/Applications. Launch the app bundle to register for macOS notifications. For a read-only console check, run `.build/Codemon.app/Contents/MacOS/Codemon --diagnose`.

## How counting works

Codemon checks local data every five seconds while running. A running session means a turn in progress. An unread message means a completed reply, excluding individual streaming updates.

| Source | Session detection | Unread behavior |
| --- | --- | --- |
| Codex | Active turns from ~/.codex/thread_history_1.sqlite mapped to unarchived top-level threads in state_5.sqlite | Uses native read receipts and completed turns. Falls back to one per unread thread if turn history cannot be matched. |
| Antigravity | Top-level running or non-idle sessions in ~/.gemini/antigravity/conversation_summaries.db | A changed idle step count after user input signals a possible reply. |
| Claude Code | Top-level UUID transcripts in ~/.claude/projects. Activity without a final assistant response expires after 30 minutes of inactivity. | Detects a new final assistant response in the last 256 KiB of a transcript. |

Claude Code and Antigravity use local acknowledgements. Click the checkmark beside a session to clear it, or use **Mark all read**. These controls only change Codemon. Reading a Codex reply in its original app also clears the corresponding item here. Cloud-only chats, including regular Claude chats, are outside coverage. The local file formats can change. Interrupted work, background steps, and multiple completions between scans may affect counts.

## Alerts and privacy

Allow notifications when macOS asks. The gear menu independently controls alerts for new replies and one reminder per reply still unread five minutes after detection. The initial scan quietly imports existing Codex unread items and establishes a baseline for other apps. Reminders resume after sleep or relaunch on the next successful check. Dismissing a banner leaves the reply unread.

The app uses read-only SQLite connections and reads Claude transcript tails locally. It keeps identifiers, completion markers, and reminder state in user defaults. Both new-reply and five-minute reminder banners show the coding agent and the session title. Untitled sessions use a short ID. Notification previews can expose session titles on the lock screen depending on macOS settings. No network service, API keys, or accessibility permissions are required.
