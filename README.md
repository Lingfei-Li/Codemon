<h1 align="center">Codemon</h1>

<p align="center">
  <strong>Free, open-source macOS menu-bar monitor for AI coding agents — Codex, Claude Code, and Antigravity.</strong><br>
  Local-only, zero sign-up, with unread reply reminders, context-window alerts, usage limit projections, Mac system stats, and a local MCP server.
</p>

<p align="center">
  <a href="https://github.com/Lingfei-Li/Codemon/releases/latest"><img src="https://img.shields.io/github/v/release/Lingfei-Li/Codemon?label=release&color=5a34e8" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0f7a44" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-1a1638" alt="macOS 14+">
  <a href="https://codemon.io/"><img src="https://img.shields.io/badge/website-codemon.io-2563eb" alt="Website"></a>
  <a href="https://upstar.dev/r/Lingfei-Li/Codemon"><img src="https://upstar.dev/badge/Lingfei-Li/Codemon.svg" alt="Upstar"></a>
</p>

<p align="center">
  <a href="https://codemon.io/">
    <img src="docs/assets/codemon-portrait.gif" width="324" alt="Codemon demo showing agent limits, context alerts, unread reminders, the upcoming iPhone companion, and Mac resource warnings">
  </a>
</p>

---

## Why Codemon?

Running multiple **Codex**, **Claude Code**, and **Antigravity** sessions in parallel means constantly juggling tabs, missing finished replies, and hitting context or quota limits unexpectedly.

**Codemon** sits quietly in your macOS menu bar, reads local agent state read-only, and tells you the moment something needs your attention—with no account, no Codemon server, and no code or prompts ever leaving your Mac.

### Key Features

- **Multi-agent monitoring:** Track running sessions and unread replies across **Codex** (local, Codex Cloud, and optional SSH remote Mac such as a Mac mini), **Claude Code**, and **Antigravity**.
- **Smart reply notifications & 5-minute reminders:** One tidy notification updates as agents finish and reminds you again if a reply stays unread for five minutes.
- **Codex context-window alerts:** Watches running local Codex sessions and warns when context usage hits your threshold (default **80%**, adjustable in Settings).
- **Agent usage limits & exhaustion projections (v1.4):** Shows remaining quota and reset countdowns for Codex and Antigravity, with predicted exhaustion times highlighted if a limit may run out before reset.
- **One-click conversation links:** Jump straight from Activity to supported Codex conversations.
- **Mac system usage monitor:** Live CPU, RAM, and SSD usage with `>90%` menu-bar warnings.
- **Local MCP server (`--mcp`):** Ask Codex CLI, Claude Code, or Gemini CLI to change Codemon's appearance, reply alerts, or five-minute reminders in plain language.
- **Built-in updates & appearances:** Automatic in-app update checks and four menu-bar styles (**Gaming** default, Native, Dark, Paper).
- **Optional private iCloud sync:** Mirror session titles, counts, read status, and Mac stats to the upcoming iPhone companion & widget via your private Apple iCloud account.

---

## Quick Start (macOS 14+)

### Option 1: Install via Homebrew

```bash
brew install --cask lingfei-li/tap/codemon
```

### Option 2: Download the DMG

1. Download [**Codemon-v1.5.dmg**](https://github.com/Lingfei-Li/Codemon/releases/download/v1.5/Codemon-v1.5.dmg) (or browse the [latest release](https://github.com/Lingfei-Li/Codemon/releases/latest)).
2. Open the DMG and drag **Codemon** into `/Applications`.
3. Launch **Codemon** from Applications and allow macOS notifications.

Optional read-only diagnostic check:

```bash
/Applications/Codemon.app/Contents/MacOS/Codemon --diagnose
```

### Option 3: Build from Source (SwiftPM)

```bash
git clone https://github.com/Lingfei-Li/Codemon.git
cd Codemon
swift test
./build.sh
open .build/Codemon.app
```

> **Note:** SwiftPM builds do not include CloudKit iCloud sync. To enable private iCloud sync from source, run `xcodegen generate && open Codemon.xcodeproj`, sign in under **Xcode → Settings → Accounts**, enable automatic signing for your team, and run `CodemonMac`. See [`Apple/README.md`](Apple/README.md) for details.

To build the drag-to-Applications DMG installer yourself, see [`installer/README.md`](installer/README.md).

---

## Customize Codemon with MCP

With `Codemon.app` installed in `/Applications`, register the local MCP server with your coding agent:

```bash
# Codex CLI
codex mcp add codemon -- "/Applications/Codemon.app/Contents/MacOS/Codemon" --mcp

# Claude Code
claude mcp add --scope user codemon -- "/Applications/Codemon.app/Contents/MacOS/Codemon" --mcp

# Gemini CLI
gemini mcp add --scope user codemon "/Applications/Codemon.app/Contents/MacOS/Codemon" -- --mcp
```

Restart your coding assistant if needed, then ask it in plain language to change Codemon's appearance, reply alerts, or five-minute reminders. The MCP server runs locally and configures only this Mac.

---

## What Codemon Reads (Privacy & Data Sources)

Codemon requires **no account**, runs **no servers**, and reads local agent files strictly **read-only**. Message previews stay in memory on your Mac and are never sent in notifications or iCloud.

| Source | Session detection | Unread tracking |
| --- | --- | --- |
| **Codex** (local) | Active turns in `~/.codex/thread_history_1.sqlite` mapped to unarchived threads | Native read receipts; reading in Codex clears Codemon automatically |
| **Codex · Mac mini** (optional SSH example) | Optional read-only SSH query via a user-supplied custom `mini-run` helper | Independent native receipts combined into menu-bar totals |
| **Codex · Cloud** | Read-only ListThreads & ListTurns via ephemeral HTTPS using existing Codex auth | Native first-unread positions with status-only previews |
| **Claude Code** | Top-level UUID transcripts in `~/.claude/projects` (last 256 KiB) | Detects new final replies; clear locally in Codemon |
| **Antigravity** | Top-level running sessions in `~/.gemini/antigravity/conversation_summaries.db` | Tracks idle step changes after your input; clear locally in Codemon |

---

## FAQ

**Does Codemon send my code or chats anywhere?**
No. Codemon runs locally with zero sign-up and no Codemon servers. Optional iCloud sync shares session titles, counts, read status, and Mac system stats through your private Apple iCloud account. Codemon v1.5 also shares agent limits and context window warnings.

**Does marking a reply read modify Claude Code or Antigravity?**
No. Clicking the checkmark or **Mark all read** only clears the item inside Codemon and never edits those apps' files. For Codex, Codemon reads native read receipts so reading a reply in Codex clears it here too.

**Where can I see release notes and the interactive demo?**
Try the live interactive menu-bar panel at [codemon.io](https://codemon.io/) and check full version history at [codemon.io/releases/](https://codemon.io/releases/).

**Is Codemon free and open source?**
Yes. Codemon is free and open source under the [MIT license](LICENSE).

---

## Links

- **Website & live demo:** [https://codemon.io/](https://codemon.io/)
- **Release notes:** [https://codemon.io/releases/](https://codemon.io/releases/)
- **Latest DMG (v1.5):** [Codemon-v1.5.dmg](https://github.com/Lingfei-Li/Codemon/releases/download/v1.5/Codemon-v1.5.dmg)
- **Installer instructions:** [`installer/README.md`](installer/README.md)
- **Apple / iCloud / iPhone build notes:** [`Apple/README.md`](Apple/README.md)

---

<p align="center">
  <a href="https://codemon.io/">
    <img src="website/assets/homepage-readme.png" alt="Codemon — macOS menu-bar monitor for Codex, Claude Code, and Antigravity" width="100%">
  </a>
</p>
