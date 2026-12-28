<p align="center">
  <img src="website/art/caravan.png" width="360" alt="Codemon">
</p>

<h1 align="center">Codemon</h1>

<p align="center">
  <strong>哪个智能体在等你回复？</strong><br>
  在 macOS 菜单栏查看 Codex、Claude Code 和 Antigravity 的进度。免费开源。
</p>

<p align="center">
  <a href="https://github.com/Lingfei-Li/Codemon/releases/latest"><img src="https://img.shields.io/github/v/release/Lingfei-Li/Codemon?label=release&color=5a34e8" alt="最新版本"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0f7a44" alt="MIT 许可证"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-1a1638" alt="macOS 14+">
  <a href="https://codemon.io/"><img src="https://img.shields.io/badge/website-codemon.io-2563eb" alt="官网"></a>
  <a href="https://upstar.dev/r/Lingfei-Li/Codemon"><img src="https://upstar.dev/badge/Lingfei-Li/Codemon.svg" alt="Upstar"></a>
</p>

<p align="center">
  <a href="README.md">English</a> &nbsp; · &nbsp; <a href="https://github.com/Lingfei-Li/Codemon/releases/latest"><strong>下载 Mac 版 ↗</strong></a> &nbsp; · &nbsp; <a href="#快速上手">安装</a> &nbsp; · &nbsp; <a href="#功能导览">功能导览</a> &nbsp; · &nbsp; <a href="https://codemon.io/">交互演示</a> &nbsp; · &nbsp; <a href="https://github.com/Lingfei-Li/Codemon/issues">反馈问题</a>
</p>

<p align="center">
  <img src="docs/assets/tour/overview.png" width="40%" alt="Mac 面板显示四个运行中的会话、一个未读问题和 82% 的上下文预警">
  &nbsp;
  <img src="docs/assets/tour/light-top.png" width="30%" alt="Codemon · iPhone">
  <br><sub>Mac 和 iPhone 面板分别展示两组虚构会话。</sub>
</p>

## 快速上手

需要 **macOS 14 或更高版本**。可以用 Homebrew 安装，也可以打开[最新版 DMG](https://github.com/Lingfei-Li/Codemon/releases/latest)，将 **Codemon** 拖入「应用程序」。

```bash
brew install --cask lingfei-li/tap/codemon
```

打开 **Codemon**，允许发送通知，然后点击菜单栏的波形图标。在任一支持的智能体里启动任务，Codemon 每 5 秒检查一次本机活动。点击面板左下角的刷新箭头可立即检查。

**找不到菜单栏图标？** 从聚焦搜索或“应用程序”再次打开 Codemon，面板会在独立窗口中显示。关闭窗口后，Codemon 仍会继续监控。

点击版本号可查看[更新日志](https://codemon.io/releases/)。集成 Sparkle 的版本支持自动检查更新，也可在设置中点击 **Check Now**。本文介绍当前源码中的功能，部分功能可能尚未包含在安装包中。

## 功能导览

[会话](#会话) · [回复](#回复) · [额度与费用](#额度与费用) · [Mac 资源](#mac-资源) · [主题](#主题) · [iPhone](#iphone) · [MCP](#mcp) · [隐私](#隐私)

### 会话

<p align="center">
  <img src="docs/assets/tour/overview-bar.png" width="340" alt="4 个运行中，1 个未读，1 个上下文预警，以及上下行速率">
</p>

从左往右看，**4** 表示运行中的会话数，**● 1** 表示有 1 个会话未读，橙色大脑旁的 **1** 表示有 1 个会话触发了上下文预警。未读清零后，实心圆变为空心圆。右侧还可显示上下行速率。

展开面板，在 **Sessions** 中按来源查看统计。同一会话有多条未读回复也只计一次。

| 来源 | 检测方式 | 如何清除未读 |
| --- | --- | --- |
| 本机 Codex | 读取本机 SQLite 数据库中的活跃轮次和未归档会话 | 在 Codex 中阅读，或在 Codemon 中清除 |
| Mac mini 上的 Codex | 可选的 SSH 辅助脚本查询远程 Mac | 同步远端 Codex 的已读状态，也可在 Codemon 中清除 |
| Codex Cloud | 使用现有 Codex 登录信息查询云端会话和轮次 | 同步原生已读状态，无法获取时显示横线 |
| Claude Code | 监听主会话记录中的最终回复 | 在 Codemon 中清除 |
| Antigravity | 用户输入后，检查会话回到空闲状态时是否有新步骤 | 在 Codemon 中清除 |

**想监控另一台 Mac？** 如果检测到可执行文件 `~/.local/bin/mini-run`，Codemon 会将一条命令作为单个参数传给它。这个可选脚本由你提供，负责通过 SSH 在远端 Mac 执行命令并返回标准输出。Codemon 每 15 秒发起一次[只读查询](Sources/Codemon/Mini.swift)。

### 回复

<p align="center">
  <img src="docs/assets/tour/activity.png" width="480" alt="购物车会话询问是否在计税前四舍五入，下方结账重构会话的预估费用为 3.72 美元">
</p>

- **先看谁在等你。** 图中「计税前要先四舍五入吗？」旁标有 **Needs reply**。Codemon 会检查本机和远程 Mac 上的 Codex 未读回复是否以直接提问结尾。点击标题可展开已有的消息预览。
- **回到原会话。** 点击箭头可打开支持直达的本机或远程 Codex 会话。点击回复通知会打开对应应用，无法打开时会回到 Codemon。
- **清理未读。** 点击勾号清除单个会话，或用 **Mark all read** 全部标为已读。此操作只影响 Codemon，不会改写智能体的文件。

新回复会更新同一条 macOS 通知。以上图为例，收到回复时显示 **Codex · New reply**，若 5 分钟后仍未读，会再次提醒 **Codex · Unread for 5 min**。新回复通知和 5 分钟提醒可分别开关。

### 额度与费用

<p align="center">
  <img src="docs/assets/tour/limits.png" width="480" alt="上下文已用 82%，5 小时额度剩余 20%，预计 50 分钟后用完">
</p>

**额度能撑到重置吗？** 图中 Codex 额度剩余 **20%**，距离重置还有 **1 小时 40 分钟**。结合近期用量和本周期的长期趋势推算，**50 分钟**后就会用完。橙色表示预计会在重置前耗尽。数据可用时，面板还会列出 Codex 和 Antigravity 各周期的剩余额度、采样时间和重置倒计时。

**会话是不是太长了？** 图中的结账重构任务已用掉 **82%** 的上下文。本机运行中的 Codex 会话默认在用量达到 **80%** 时触发提醒。可在 **Context window alarm** 中调整阈值。用量最高的会话排在最前，点击预警旁的箭头即可打开对应会话。

**这个会话大概要花多少钱？** Activity 默认显示本机 Codex 已记录用量对应的 API 预估费用。上方示例为 **3.72 美元**。估算采用 OpenAI 标准文本 token 费率，可能与订阅费用不同。标有 **partial** 的估算不包含无法核实的请求。可在 **Settings → Session cost** 中关闭显示。

### Mac 资源

<p align="center">
  <img src="docs/assets/tour/hot-bar.png" width="340" alt="菜单栏显示 CPU 99%、内存 96%">
  <br>
  <img src="docs/assets/tour/resources.png" width="420" alt="CPU 和内存超过阈值，硬盘使用率为 58%">
</p>

CPU 和内存使用率都超过了 **90%**，因此出现在菜单栏中。硬盘使用率仍只在面板里显示。进入 **Settings → Resource warnings** 可分别调整三项阈值，设为 **100%** 可关闭单项警告，也可一键全部恢复到 **90%**。开启 **Network activity in menu bar** 后可查看上传 ↑ 和下载 ↓ 速率。

**查看其他 Mac。** 在每台 Mac 上使用支持 CloudKit 的版本，登录同一个 Apple 账户并开启 **Settings → Sync via iCloud**。其他 Mac 同步后，在仪表盘顶部的 **Mac** 菜单中选择要查看的只读报告，或选择 **This Mac** 返回本机。刷新可获取最新的同步报告。**Stale** 表示报告已超过三分钟。菜单栏数据与提醒始终来自本机。

### 主题

在 **Settings → Home layout** 中可调整面板高度、各区块的顺序和高度。选择 **Auto** 可按内容自动调整。隐藏区块后仍会收到提醒。点击 **Reset layout** 即可恢复默认布局。

在 **Appearance** 中更换主题。默认主题为 **Gaming**。Gaming 和 System 均可跟随系统，也可固定为浅色或深色。Mac 和 iPhone 可以分别设置。

<p align="center">
  <img src="docs/assets/tour/settings.png" width="43%" alt="面板布局与区块设置">
  &nbsp;
  <img src="docs/assets/tour/preferences.png" width="43%" alt="七款主题、回复通知、未读提醒和 iCloud 同步">
</p>

<p align="center">
  <img src="docs/assets/tour/codemon.png" width="30%" alt="System 主题">
  <img src="docs/assets/tour/ember.png" width="30%" alt="Ember 主题">
  <img src="docs/assets/tour/dusk.png" width="30%" alt="Dusk 主题">
  <br><sub>System &nbsp; · &nbsp; Ember &nbsp; · &nbsp; Dusk</sub>
</p>

<p align="center">
  <img src="docs/assets/tour/paper.png" width="30%" alt="Paper 主题">
  <img src="docs/assets/tour/pulse.png" width="30%" alt="Pulse 主题">
  <img src="docs/assets/tour/bloom.png" width="30%" alt="Bloom 主题">
  <br><sub>Paper &nbsp; · &nbsp; Pulse &nbsp; · &nbsp; Bloom</sub>
</p>

### iPhone

[**在 App Store 下载 iPhone 版 Codemon**](https://apps.apple.com/app/codemon/id6850115373) · iOS 17 及以上

在 Mac 上安装支持 CloudKit 的 Codemon 版本，两台设备登录同一 Apple 账户，然后在 Mac 上开启 **Settings → iCloud sync → Sync via iCloud**。iPhone 的初始设置页面会引导你完成这些步骤。

<p align="center">
  <img src="docs/assets/tour/light-top.png" width="30%" alt="在 iPhone 查看 Mac 资源与会话统计">
  <img src="docs/assets/tour/light-bottom.png" width="30%" alt="已读操作与上下文预警">
  <img src="docs/assets/tour/dark-read.png" width="30%" alt="深色模式下未读已清零">
  <br><sub>查看 Mac 状态 → 浏览会话 → 标为已读</sub>
</p>

- **多台 Mac。** 切换设备查看报告，检查更新时间或手动刷新。超过 3 分钟未更新的报告标为 **Stale**。将单个或全部会话标为已读后，状态会同步回 Mac 上的 Codemon。
- **离开工位。** 新回复、5 分钟未读提醒和上下文预警可分别开关。对应的 Mac 空闲满 5 分钟，且 iOS 允许刷新时，手机才会发出常规通知。
- **快速查看。** 在主屏幕添加小号或中号小组件。开启 **Live Activity** 后，可以在锁定屏幕和支持灵动岛的设备上查看运行数和未读数。

### 聊天（v2 预览版）

在 iPhone 上继续本机 Codex 的空闲会话。两端都要使用支持 CloudKit 的 v2 版本并登录同一 Apple 账户。Mac 需保持唤醒并运行 Codemon，且已安装并登录 Codex CLI。

1. 在 Mac 的 **Settings → iCloud sync** 开启同步，选择 **Chat → Enable Chat**，适用于所有本机 Codex 项目。
2. 点击 **Copy pairing key**。在 iPhone 上选中这台 Mac，打开 **Settings → Chat**，粘贴密钥并点击 **Pair with Mac**。密钥保存在钥匙串中，请勿分享。
3. 点击 **Running** 或 **Unread** 跳转到第一条匹配的活动。点击本机 Codex 会话行打开聊天，使用面容 ID、触控 ID 或密码验证发送。若 Codex 正在工作，消息会等本轮完成后再发送。点击 **Mark Read** 可单独标为已读。
4. 点击聊天图标返回近期会话。标为已读后仍可继续聊天。连续发送的消息会按顺序处理。如果无法确认上一条回复，后续消息将停止发送。每条消息从可发送时起等待 Mac 接收，5 分钟后过期。

Mac 上的 Codex CLI 在原会话工作目录中使用只读 Shell 沙盒，支持非 Git 目录。追问会使用 Codex 额度，也可能写入会话历史。只读沙盒不会将文件读取范围限制在工作目录中。

如果在 Mac 上开启 **Allow replies to open sessions**，在 iPhone 上验证发送时也会授权 Codemon 在需要时自动通过 Codex 桌面端发送。桌面端会沿用会话原有权限，可能允许修改文件或执行命令。断开配对后，已排队的消息仍有可能执行。

打开聊天时，会加密同步当前会话最近的 6 轮对话，10 分钟后过期，保持打开时会刷新。聊天会将最多 24 条会话预览（每条 1,600 字符）和 10 组近期问答（每条最多 4,000 字符）加密后存入独立的私有 CloudKit 记录。问答在 24 小时后隐藏，并在下次更新时清理。Mac 上的 **Revoke access** 会撤销所有手机的访问权限并尝试清除云端记录。iPhone 上的 **Forget Pairing** 只移除本机密钥。两者都无法撤回已提交给 Codex 的追问。

## MCP

将 Codemon 安装到 `/Applications` 后，选择对应客户端的命令执行。如有需要，重启客户端。

```bash
# Codex CLI
codex mcp add codemon -- "/Applications/Codemon.app/Contents/MacOS/Codemon" --mcp

# Claude Code
claude mcp add --scope user codemon -- "/Applications/Codemon.app/Contents/MacOS/Codemon" --mcp

# Gemini CLI
gemini mcp add --scope user codemon "/Applications/Codemon.app/Contents/MacOS/Codemon" -- --mcp
```

> “先查看我的 Codemon 设置，然后切换到 Paper 主题，显示网速，上下文用到 75% 时提醒我。保留新回复通知，关闭 5 分钟未读提醒。”

本地服务提供 **`get_settings`** 和 **`update_settings`** 两个工具，可查看和调整主题、回复通知、未读提醒、网速显示、CPU／内存／硬盘和上下文阈值，以及受支持版本中的 iCloud 同步。只要有一项参数无效，整次修改都不会生效。工具仅管理这台 Mac 上的设置，无法读取会话内容。

## 隐私

无需注册 Codemon 账户，也不依赖 Codemon 后端。监控功能以只读方式访问智能体文件。未开启聊天时，消息预览仅保留在 Mac 内存中。**通知和 iCloud 报告可能包含会话标题**，请留意标题中的敏感信息。

| 来源 | 访问的数据 |
| --- | --- |
| 本机 Codex | `~/.codex/state_5.sqlite`、`thread_history_1.sqlite` 和会话 JSONL 文件 |
| Claude Code | `~/.claude/projects/` 中近期的会话记录 |
| Antigravity | `~/.gemini/antigravity/conversation_summaries.db`，如已安装命令行工具，还会运行 `~/.local/bin/agy usage --json` 查询额度 |
| Codex Cloud | 使用 `~/.codex/auth.json` 中已有的凭据，向 OpenAI 发起只读 HTTPS 请求 |
| 远程 Mac | 可选的 SSH 辅助脚本返回会话信息、已读状态和可用的预览 |
| 可选的 iCloud 同步 | 私有 CloudKit 数据库存储设备和会话标识、名称、时间戳、计数、已读状态、系统指标、额度、上下文预警和手机通知条件 |

## 诊断与源码构建

如果看不到某个智能体，可运行只读诊断。也可以导出本机面板快照用于测试。分享前请检查输出内容和导出的会话标题。

```bash
/Applications/Codemon.app/Contents/MacOS/Codemon --diagnose
/Applications/Codemon.app/Contents/MacOS/Codemon --export-dashboard "$HOME/Desktop/codemon-dashboard.json"
```

使用 SwiftPM 测试并构建独立 Mac 应用。此构建不包含 CloudKit 和 Sparkle。

```bash
git clone https://github.com/Lingfei-Li/Codemon.git
cd Codemon
swift test
./build.sh
open .build/Codemon.app
```

开发 iCloud、iPhone 和小组件功能时，运行 `xcodegen generate && open Codemon.xcodeproj`，再按照 [Apple 签名指南](Apple/README.md) 配置。制作安装包请参阅 [DMG 打包指南](installer/README.md)。

---

[官网](https://codemon.io/) · [版本历史](https://codemon.io/releases/) · [反馈问题](https://github.com/Lingfei-Li/Codemon/issues) · [安全说明](SECURITY.md) · [MIT 许可证](LICENSE)
