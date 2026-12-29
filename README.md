<p align="center">
  <img src="website/art/caravan.png" width="360" alt="Codemon">
</p>

<h1 align="center">Codemon</h1>

<p align="center">
  <strong>Which agent is waiting for you?</strong><br>
  Track Codex, Claude Code, and Antigravity from the macOS menu bar. Free and open source.
</p>

<p align="center">
  <a href="https://github.com/Lingfei-Li/Codemon/releases/latest"><img src="https://img.shields.io/github/v/release/Lingfei-Li/Codemon?label=release&color=5a34e8" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0f7a44" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-1a1638" alt="macOS 14+">
  <a href="https://codemon.io/"><img src="https://img.shields.io/badge/website-codemon.io-2563eb" alt="Website"></a>
  <a href="https://upstar.dev/r/Lingfei-Li/Codemon"><img src="https://upstar.dev/badge/Lingfei-Li/Codemon.svg" alt="Upstar"></a>
</p>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> &nbsp; · &nbsp; <a href="https://github.com/Lingfei-Li/Codemon/releases/latest"><strong>Download for Mac ↗</strong></a> &nbsp; · &nbsp; <a href="#quick-start">Install</a> &nbsp; · &nbsp; <a href="#feature-tour">Feature tour</a> &nbsp; · &nbsp; <a href="https://codemon.io/">Live demo</a> &nbsp; · &nbsp; <a href="https://github.com/Lingfei-Li/Codemon/issues">Feedback</a>
</p>

<p align="center">
  <img src="docs/assets/tour/overview.png" width="40%" alt="Mac dashboard with four running sessions, one unread question, and an 82% context warning">
  &nbsp;
  <img src="docs/assets/tour/light-top.png" width="30%" alt="Codemon · iPhone">
  <br><sub>Mac and iPhone dashboards with separate sets of fictional sessions.</sub>
</p>

## Quick start

Install on **macOS 14 or later** with Homebrew, or open the [latest DMG](https://github.com/Lingfei-Li/Codemon/releases/latest) and drag **Codemon** into **Applications**.

```bash
brew install --cask lingfei-li/tap/codemon
```

Open **Codemon**, allow notifications, then click the waveform in the menu bar. Start a task in any supported agent. Codemon checks local activity every five seconds. Click the refresh arrow for an immediate check.

**Menu bar icon missing?** Open Codemon again from Spotlight or Applications. The dashboard opens in a separate window. Closing the window keeps monitoring active.

Click the version number for [release notes](https://codemon.io/releases/). Builds with Sparkle offer automatic checks and **Check Now** in Settings. This tour covers the current source tree. Some features may be ahead of the packaged release.

## Feature tour

[Sessions](#sessions) · [Replies](#replies) · [Limits and spend](#limits-and-spend) · [Mac resources](#mac-resources) · [Themes](#themes) · [iPhone](#iphone) · [MCP](#mcp) · [Privacy](#privacy)

### Sessions

<p align="center">
  <img src="docs/assets/tour/overview-bar.png" width="340" alt="4 running, 1 unread, 1 context warning, upload and download speeds">
</p>

Read the menu bar from left to right. **4** sessions are running, **● 1** conversation has unread replies, and the orange brain flags **1** large context window. A hollow circle means your inbox is clear. The last two numbers show optional network speeds.

Open **Sessions** to see the breakdown. Several replies in the same conversation count once.

| Source | How Codemon tracks it | How to clear unread replies |
| --- | --- | --- |
| Codex on this Mac | Active turns and unarchived threads in local SQLite databases | Read in Codex or clear in Codemon |
| Codex on a Mac mini | Optional SSH helper queries the remote Mac | Remote Codex read receipts or clear in Codemon |
| Codex Cloud | Lists threads and turns using your existing Codex sign-in | Native read receipts when available. A dash means unavailable |
| Claude Code | Watches top-level transcripts for final replies | Clear in Codemon |
| Antigravity | Watches for new steps when a conversation goes idle after your input | Clear in Codemon |

**Monitoring a second Mac?** Codemon detects an executable at `~/.local/bin/mini-run` and passes it one shell command. Your helper runs it on the remote Mac over SSH and returns standard output. The [read-only query](Sources/Codemon/Mini.swift) runs every 15 seconds. The helper is optional and supplied by you.

### Replies

<p align="center">
  <img src="docs/assets/tour/activity.png" width="480" alt="Fix cart totals asks “Round before tax?” while Refactor checkout has an estimated cost of $3.72">
</p>

- **Find the question.** In Activity, “Round before tax?” gets a **Needs reply** badge. Codemon checks for direct questions at the end of unread local and remote Mac Codex replies. Click a title to expand the available preview.
- **Jump back in.** Click the arrow to open a supported local or remote Codex thread. Clicking a reply notification opens the corresponding app or falls back to Codemon.
- **Clear the inbox.** Use the checkmark for one conversation or **Mark all read** for everything. This changes Codemon’s inbox only. Nothing is written back to the agent files.

One macOS notification updates as replies arrive. For the example above, **Codex · New reply** becomes **Codex · Unread for 5 min** if you leave it unread. You can toggle the initial alert and the five-minute reminder independently.

### Limits and spend

<p align="center">
  <img src="docs/assets/tour/limits.png" width="480" alt="82% context used and 20% of a five-hour quota left, with exhaustion predicted in 50 minutes">
</p>

**Will my quota last?** Here, Codex has **20%** left for the next **1 h 40 min**. Based on recent usage and longer-term trends, it will run out in **50 min**. Orange highlights a projected shortfall. Codemon shows remaining quota, sample age and reset countdowns for Codex and Antigravity when available.

**Is the conversation getting too long?** “Refactor checkout” has used **82%** of its context. Running local Codex sessions trigger an alert at **80%** by default. Change **Context window alarm** in Settings. Sessions with the highest usage appear first. Click the arrow beside a warning to open the thread.

**What might this session cost?** Activity shows the estimated API value of recorded local Codex usage by default. The example above shows **$3.72**. Estimates use standard OpenAI text-token rates and can differ from subscription charges. A **partial** estimate omits unverified requests. Hide estimates under **Settings → Session cost**.

### Mac resources

<p align="center">
  <img src="docs/assets/tour/hot-bar.png" width="340" alt="CPU at 99% and RAM at 96% in the menu bar">
  <br>
  <img src="docs/assets/tour/resources.png" width="420" alt="CPU and RAM exceed their limits while SSD usage is 58%">
</p>

CPU and RAM have crossed **90%**, so both appear in the menu bar. SSD usage stays in the panel. In **Settings → Resource warnings**, set each threshold separately, use **100%** to silence one warning, or reset all three to **90%**. Enable **Network activity in menu bar** for upload ↑ and download ↓ speeds.

**View another Mac.** Sign in to the same Apple Account and enable **Settings → Sync via iCloud** on each Mac using a CloudKit-enabled build. Once another Mac syncs, use the **Mac** menu at the top of the dashboard to switch between its read-only report and **This Mac**. Refresh retrieves the latest synced report. **Stale** means the report is over three minutes old. Menu bar stats and alerts always follow this Mac.

### Themes

Open **Settings → Home layout** to resize the dashboard, reorder sections or set their heights. Choose **Auto** to fit the content. Hidden sections still send alerts. Use **Reset layout** to restore the defaults.

Open **Appearance** to change the theme. **Gaming** is the default. Both Gaming and System can follow the OS or stay light or dark. The Mac and iPhone have separate appearance controls.

<p align="center">
  <img src="docs/assets/tour/settings.png" width="43%" alt="Dashboard layout and section controls">
  &nbsp;
  <img src="docs/assets/tour/preferences.png" width="43%" alt="Seven themes, reply alerts, reminders and iCloud sync">
</p>

<p align="center">
  <img src="docs/assets/tour/codemon.png" width="30%" alt="System theme">
  <img src="docs/assets/tour/ember.png" width="30%" alt="Ember theme">
  <img src="docs/assets/tour/dusk.png" width="30%" alt="Dusk theme">
  <br><sub>System &nbsp; · &nbsp; Ember &nbsp; · &nbsp; Dusk</sub>
</p>

<p align="center">
  <img src="docs/assets/tour/paper.png" width="30%" alt="Paper theme">
  <img src="docs/assets/tour/pulse.png" width="30%" alt="Pulse theme">
  <img src="docs/assets/tour/bloom.png" width="30%" alt="Bloom theme">
  <br><sub>Paper &nbsp; · &nbsp; Pulse &nbsp; · &nbsp; Bloom</sub>
</p>

### Monthly recaps

Open the gift menu in Codemon to generate this month’s recap or the previous month’s. Automatic generation runs at 8 PM local time on the last day of the month. If the Mac is asleep, Codemon catches up on its next refresh. A star in the menu bar marks an unread recap. Open the notification or the gift menu to view it.

The Mac saves reports in `~/Library/Application Support/Codemon/Recaps`. The standalone HTML contains timestamps rounded to the minute and source categories, so share the PNG or GIF if you prefer to keep the underlying activity private. Coverage depends on accessible local history, the configured Mac mini helper and the signed-in Codex Cloud account. Activity gaps are estimates and cannot establish sleep or hours worked.

When iCloud sync is enabled, the Mac uploads each standalone HTML report to your Apple Account’s private CloudKit database. The dashboard lists the report after the upload succeeds. Tap the recap card on iPhone or turn on **Notify when a Mac recap is ready** in the companion settings and tap the alert. The first download requires a connection. Opened reports are cached for offline use until iOS clears the cache or you switch accounts.

Use the history menu to revisit synced months. The latest version of each month is shown. The toolbar share button exports the full HTML, including the activity data. Use PNG or GIF on the last slide for a visual summary. The cover animation follows Reduce Motion.

### iPhone

[**Download Codemon for iPhone**](https://apps.apple.com/app/codemon/id6850115373) · iOS 17+

Install Codemon on your Mac, sign in to the same Apple Account on both devices and turn on **Settings → iCloud sync → Sync via iCloud** on the Mac. The iPhone setup screen walks you through these steps. Sync requires a CloudKit-enabled Mac build.

<p align="center">
  <img src="docs/assets/tour/light-top.png" width="30%" alt="Mac usage and agent counts on iPhone">
  <img src="docs/assets/tour/light-bottom.png" width="30%" alt="Read controls and context warnings">
  <img src="docs/assets/tour/dark-read.png" width="30%" alt="Dark mode with no unread conversations">
  <br><sub>Check your Mac → review activity → mark a reply read</sub>
</p>

- **Multiple Macs.** Switch between reports, check the last update or refresh manually. **Stale** flags a report older than three minutes. Mark one or all conversations read and the change syncs back to Codemon on the Mac.
- **Away from your desk.** Enable new replies, five-minute reminders and context alerts separately. Regular phone notifications wait until the reporting Mac has been idle for five minutes and iOS allows a refresh.
- **At a glance.** Add a small or medium Home Screen widget. Enable **Live Activity** for running and unread counts on the Lock Screen and Dynamic Island on supported devices.

### Chat (v2 preview)

Follow up on an idle **local Codex** conversation from iPhone. Both devices need a CloudKit-enabled v2 build on the same Apple Account. Keep Codemon running on an awake Mac with the Codex CLI installed and signed in.

1. On Mac, open **Settings → iCloud sync**, enable sync, then choose **Chat → Enable Chat**. This covers all local Codex projects.
2. Choose **Copy pairing key**. On iPhone, select that Mac, open **Settings → Chat**, paste the key and tap **Pair with Mac**. Keep this key private. Codemon stores it in Keychain.
3. Tap **Running** or **Unread** to jump to the first matching activity. Tap a local Codex row to open Chat. Send with Face ID, Touch ID or your passcode. If Codex is working, your message waits for that turn to finish. **Mark Read** remains a separate action.
4. Tap the chat icon to reopen recent conversations, including ones marked read. You can send consecutive messages. Each waits for the answer to the previous one. If Codemon cannot verify that answer, it stops the remaining messages. Unclaimed messages expire five minutes after becoming ready.

Codemon uses the signed-in Mac’s Codex CLI with a read-only shell sandbox in the original working directory, including folders without Git. The sandbox does not restrict reads to that directory. Messages use Codex quota and can add to thread history.

If you enable **Allow replies to open sessions** on Mac, authenticating a send on iPhone also authorizes delivery through Codex Desktop when it owns the thread. Codemon chooses the route automatically. Desktop can edit files or run commands with the conversation’s existing permissions. Queued messages may still run after disconnecting the phone.

Opening Chat requests up to six recent turns for that conversation. This encrypted view expires after ten minutes and is refreshed while open. Chat encrypts up to 24 conversation previews (1,600 characters each) and 10 recent exchanges (up to 4,000 characters per message) in a separate private CloudKit record. Exchanges expire from view after 24 hours and are pruned on the next mailbox update. **Revoke access** on Mac disconnects all paired phones and attempts to clear that record. **Forget Pairing** on iPhone removes only its local key. Neither action undoes a turn already submitted to Codex.

## MCP

With Codemon installed in `/Applications`, run the command for your client. Restart the client if needed.

```bash
# Codex CLI
codex mcp add codemon -- "/Applications/Codemon.app/Contents/MacOS/Codemon" --mcp

# Claude Code
claude mcp add --scope user codemon -- "/Applications/Codemon.app/Contents/MacOS/Codemon" --mcp

# Gemini CLI
gemini mcp add --scope user codemon "/Applications/Codemon.app/Contents/MacOS/Codemon" -- --mcp
```

> “Show my Codemon settings, switch to Paper, turn on network speeds and warn me when context reaches 75%. Keep new reply alerts but turn off the five-minute reminder.”

The local server exposes **`get_settings`** and **`update_settings`**. They cover appearance, reply alerts, reminders, network speeds, CPU/RAM/SSD and context thresholds, and iCloud sync on supported builds. A request with an invalid value changes nothing. These tools manage settings on this Mac and do not expose conversations.

## Privacy

Codemon requires no Codemon account or backend. Monitoring reads agent files without modifying them. Unless you enable Chat, message previews stay in memory on the Mac. **Session titles can appear in notifications and iCloud reports**, so treat titles as potentially sensitive.

| Source | Data access |
| --- | --- |
| Local Codex | `~/.codex/state_5.sqlite`, `thread_history_1.sqlite` and session JSONL files |
| Claude Code | Recent transcript data in `~/.claude/projects/` |
| Antigravity | `~/.gemini/antigravity/conversation_summaries.db` and, when installed, `~/.local/bin/agy usage --json` for limits |
| Codex Cloud | Read-only HTTPS requests to OpenAI using existing credentials in `~/.codex/auth.json` |
| Remote Mac | Your optional SSH helper returns session metadata, read receipts and available previews |
| Optional iCloud sync | Your private CloudKit database stores device and session identifiers, names, timestamps, counts, read state, system metrics, quota, context warnings and phone alert eligibility |

## Diagnostics and source builds

If an agent is missing, run the read-only diagnostic. You can also export a local dashboard snapshot for testing. Review output and exported titles before sharing.

```bash
/Applications/Codemon.app/Contents/MacOS/Codemon --diagnose
/Applications/Codemon.app/Contents/MacOS/Codemon --export-dashboard "$HOME/Desktop/codemon-dashboard.json"
```

Build and test the standalone Mac app with SwiftPM. This build omits CloudKit and Sparkle.

```bash
git clone https://github.com/Lingfei-Li/Codemon.git
cd Codemon
swift test
./build.sh
open .build/Codemon.app
```

For iCloud, iPhone and widget development, run `xcodegen generate && open Codemon.xcodeproj` and follow the [Apple signing guide](Apple/README.md). See the [DMG packaging guide](installer/README.md) to build an installer.

---

[Website](https://codemon.io/) · [Release history](https://codemon.io/releases/) · [Report an issue](https://github.com/Lingfei-Li/Codemon/issues) · [Security](SECURITY.md) · [MIT license](LICENSE)
