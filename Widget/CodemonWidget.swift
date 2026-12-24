import SwiftUI
import WidgetKit

@main
struct CodemonWidgetBundle: WidgetBundle {
  var body: some Widget {
    CodemonWidget()
    CodemonLiveActivity()
  }
}

struct CodemonWidget: Widget {
  static let kind = "com.lingfei-li.Codemon.Widget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: Self.kind, provider: CodemonWidgetProvider()) { entry in
      CodemonWidgetView(entry: entry)
    }
    .configurationDisplayName("Codemon")
    .description("Track running AI coding agents, unread replies, and Mac status via iCloud.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

// MARK: - Timeline Entry

struct CodemonWidgetEntry: TimelineEntry {
  enum Content: Equatable {
    case report(MacReport, deviceCount: Int, isStale: Bool)
    case empty
    case signedOut
    case restricted
    case offline
    case unavailable(String)
  }

  let date: Date
  let content: Content
  let isPlaceholder: Bool

  static func sample(at date: Date = Date(), stale: Bool = false) -> CodemonWidgetEntry {
    let updated = stale ? date.addingTimeInterval(-420) : date.addingTimeInterval(-35)
    let report = MacReport(
      id: "sample-mac",
      name: "MacBook Pro",
      updated: updated,
      metrics: [
        Metric(label: "CPU", fraction: 0.34, detail: "All cores"),
        Metric(label: "RAM", fraction: 0.62, detail: "19.8 / 32.0 GiB"),
        Metric(label: "SSD", fraction: 0.48, detail: "480 / 1000 GB"),
      ],
      agents: [
        AgentCount(name: "Codex", running: 1, unread: 2, issue: nil),
        AgentCount(name: "Claude", running: 1, unread: 0, issue: nil),
        AgentCount(name: "Antigravity", running: 0, unread: 1, issue: nil),
      ],
      activities: [
        Activity(
          id: "Codex/a",
          agent: "Codex",
          title: "Implement iOS companion widget",
          running: true,
          replies: [
            "Codex/a/r1": date.addingTimeInterval(-90),
            "Codex/a/r2": date.addingTimeInterval(-25),
          ]
        ),
        Activity(
          id: "Claude/b",
          agent: "Claude",
          title: "Refactor CloudKit sync retries",
          running: true,
          replies: [:]
        ),
        Activity(
          id: "Antigravity/c",
          agent: "Antigravity",
          title: "Verify simulator snapshots",
          running: false,
          replies: ["Antigravity/c/r1": date.addingTimeInterval(-160)]
        ),
      ]
    )
    return CodemonWidgetEntry(
      date: date,
      content: .report(report, deviceCount: 1, isStale: stale),
      isPlaceholder: false
    )
  }
}

// MARK: - Timeline Provider

struct CodemonWidgetProvider: TimelineProvider {
  private static let staleThreshold: TimeInterval = 180

  func placeholder(in context: Context) -> CodemonWidgetEntry {
    let base = CodemonWidgetEntry.sample()
    return CodemonWidgetEntry(date: base.date, content: base.content, isPlaceholder: true)
  }

  func getSnapshot(in context: Context, completion: @escaping (CodemonWidgetEntry) -> Void) {
    if context.isPreview {
      completion(CodemonWidgetEntry.sample())
      return
    }
    Task {
      let (entries, _) = await loadTimelineEntries()
      completion(entries.first ?? CodemonWidgetEntry(date: Date(), content: .empty, isPlaceholder: false))
    }
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<CodemonWidgetEntry>) -> Void) {
    Task {
      let (entries, policy) = await loadTimelineEntries()
      completion(Timeline(entries: entries, policy: policy))
    }
  }

  private func loadTimelineEntries() async -> ([CodemonWidgetEntry], TimelineReloadPolicy) {
    let now = Date()
    do {
      let state = try await SyncStore.fetch()
      guard let primary = selectPrimaryReport(from: state) else {
        let entry = CodemonWidgetEntry(date: now, content: .empty, isPlaceholder: false)
        return ([entry], .after(now.addingTimeInterval(10 * 60)))
      }

      let deviceCount = state.devices.count
      let staleAt = primary.updated.addingTimeInterval(Self.staleThreshold + 1)
      let currentlyStale = now >= staleAt

      var entries = [
        CodemonWidgetEntry(
          date: now,
          content: .report(primary, deviceCount: deviceCount, isStale: currentlyStale),
          isPlaceholder: false
        )
      ]

      if !currentlyStale {
        entries.append(
          CodemonWidgetEntry(
            date: staleAt,
            content: .report(primary, deviceCount: deviceCount, isStale: true),
            isPlaceholder: false
          )
        )
      }

      return (entries, .after(now.addingTimeInterval(5 * 60)))
    } catch let syncError as SyncError {
      let content: CodemonWidgetEntry.Content
      let retryDelay: TimeInterval
      switch syncError {
      case .noAccount:
        content = .signedOut
        retryDelay = 15 * 60
      case .restricted:
        content = .restricted
        retryDelay = 30 * 60
      case .offline:
        content = .offline
        retryDelay = 5 * 60
      case .temporarilyUnavailable, .conflictExhausted:
        content = .unavailable(syncError.localizedDescription)
        retryDelay = 5 * 60
      case .notConfigured, .quotaExceeded, .corruptPayload, .cloudKit:
        content = .unavailable(syncError.localizedDescription)
        retryDelay = 15 * 60
      }
      let entry = CodemonWidgetEntry(date: now, content: content, isPlaceholder: false)
      return ([entry], .after(now.addingTimeInterval(retryDelay)))
    } catch {
      let entry = CodemonWidgetEntry(
        date: now,
        content: .unavailable(error.localizedDescription),
        isPlaceholder: false
      )
      return ([entry], .after(now.addingTimeInterval(10 * 60)))
    }
  }

  private func selectPrimaryReport(from state: SyncState) -> MacReport? {
    state.devices.values.max { lhs, rhs in
      if lhs.updated != rhs.updated {
        return lhs.updated < rhs.updated
      }
      return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
    }
  }
}

// MARK: - Widget Views

struct CodemonWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: CodemonWidgetEntry

  var body: some View {
    Group {
      switch entry.content {
      case .report(let report, let deviceCount, let isStale):
        switch family {
        case .systemMedium:
          MediumReportView(report: report, deviceCount: deviceCount, isStale: isStale)
        default:
          SmallReportView(report: report, deviceCount: deviceCount, isStale: isStale)
        }
      case .empty:
        WidgetStatusView(
          symbol: "laptopcomputer.and.iphone",
          title: "No Macs Synced",
          message: "Open Codemon on your Mac to sync.",
          tint: WidgetPalette.teal
        )
      case .signedOut:
        WidgetStatusView(
          symbol: "icloud.slash",
          title: "Sign in to iCloud",
          message: "Private iCloud is required for sync.",
          tint: WidgetPalette.orange
        )
      case .restricted:
        WidgetStatusView(
          symbol: "lock.icloud",
          title: "iCloud Restricted",
          message: "iCloud is restricted on this device.",
          tint: WidgetPalette.orange
        )
      case .offline:
        WidgetStatusView(
          symbol: "wifi.slash",
          title: "Offline",
          message: "Unable to reach iCloud.",
          tint: WidgetPalette.orange
        )
      case .unavailable(let detail):
        WidgetStatusView(
          symbol: "exclamationmark.icloud",
          title: "Sync Unavailable",
          message: detail,
          tint: WidgetPalette.orange
        )
      }
    }
    .containerBackground(.fill.tertiary, for: .widget)
  }
}

// MARK: - Small Widget

private struct SmallReportView: View {
  let report: MacReport
  let deviceCount: Int
  let isStale: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 5) {
        Image(systemName: "waveform.path.ecg")
          .font(.caption.weight(.bold))
          .foregroundStyle(isStale ? WidgetPalette.orange : WidgetPalette.teal)

        Text(report.name)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)

        Spacer(minLength: 2)

        if isStale {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption2.weight(.bold))
            .foregroundStyle(WidgetPalette.orange)
        }
      }

      Spacer(minLength: 0)

      HStack(spacing: 10) {
        WidgetCountColumn(
          label: "Running",
          count: report.running,
          accent: WidgetPalette.teal,
          active: report.running > 0,
          dimmed: isStale
        )

        WidgetCountColumn(
          label: "Unread",
          count: report.unreadThreadCount,
          accent: WidgetPalette.orange,
          active: report.unreadThreadCount > 0,
          dimmed: isStale
        )
      }

      Spacer(minLength: 0)

      HStack(spacing: 4) {
        if isStale {
          Text("Stale")
            .font(.caption2.weight(.bold))
            .foregroundStyle(WidgetPalette.orange)
          Text("·")
            .font(.caption2)
            .foregroundStyle(.tertiary)
          Text(report.updated, style: .relative)
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(WidgetPalette.orange)
            .lineLimit(1)
        } else {
          Circle()
            .fill(WidgetPalette.teal)
            .frame(width: 5, height: 5)
          Text(report.updated, style: .time)
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
          if deviceCount > 1 {
            Spacer(minLength: 2)
            Text("\(deviceCount) Macs")
              .font(.caption2.weight(.medium))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

private struct WidgetCountColumn: View {
  let label: String
  let count: Int
  let accent: Color
  let active: Bool
  let dimmed: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("\(count)")
        .font(.system(size: 30, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(active ? accent.opacity(dimmed ? 0.72 : 1) : .secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)

      Text(label)
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - Medium Widget

private struct MediumReportView: View {
  let report: MacReport
  let deviceCount: Int
  let isStale: Bool

  private var prioritizedActivities: [Activity] {
    let interesting = report.activities.filter { !$0.replies.isEmpty || $0.running }
    return interesting.sorted { lhs, rhs in
      let lhsUnread = !lhs.replies.isEmpty
      let rhsUnread = !rhs.replies.isEmpty
      if lhsUnread != rhsUnread { return lhsUnread }
      let lhsDate = lhs.replies.values.max() ?? .distantPast
      let rhsDate = rhs.replies.values.max() ?? .distantPast
      if lhsDate != rhsDate { return lhsDate > rhsDate }
      if lhs.running != rhs.running { return lhs.running }
      return lhs.title < rhs.title
    }
  }

  private var compactMetrics: [Metric] {
    Array(
      report.metrics
        .filter { !$0.label.localizedCaseInsensitiveContains("pressure") && $0.fraction != nil }
        .prefix(3)
    )
  }

  var body: some View {
    HStack(spacing: 12) {
      leftSummaryColumn
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

      Divider()
        .padding(.vertical, 2)

      rightActivityColumn
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
  }

  private var leftSummaryColumn: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 5) {
        Image(systemName: "waveform.path.ecg")
          .font(.caption.weight(.bold))
          .foregroundStyle(isStale ? WidgetPalette.orange : WidgetPalette.teal)

        Text(report.name)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)

        if deviceCount > 1 {
          Text("+\(deviceCount - 1)")
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.quaternary, in: Capsule())
        }
      }

      Spacer(minLength: 0)

      HStack(spacing: 10) {
        WidgetCountColumn(
          label: "Running",
          count: report.running,
          accent: WidgetPalette.teal,
          active: report.running > 0,
          dimmed: isStale
        )

        WidgetCountColumn(
          label: "Unread",
          count: report.unreadThreadCount,
          accent: WidgetPalette.orange,
          active: report.unreadThreadCount > 0,
          dimmed: isStale
        )
      }

      if !compactMetrics.isEmpty {
        HStack(spacing: 8) {
          ForEach(compactMetrics) { metric in
            let pct = Int(((metric.fraction ?? 0) * 100).rounded())
            let elevated = (metric.fraction ?? 0) >= 0.8
            HStack(spacing: 2) {
              Text(metric.label)
                .foregroundStyle(.secondary)
              Text("\(pct)%")
                .fontWeight(.semibold)
                .foregroundStyle(elevated ? WidgetPalette.orange : .primary)
            }
            .font(.caption2)
            .monospacedDigit()
            .lineLimit(1)
          }
        }
      }

      Spacer(minLength: 0)

      HStack(spacing: 4) {
        if isStale {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(WidgetPalette.orange)
          Text("Stale ·")
            .font(.caption2.weight(.bold))
            .foregroundStyle(WidgetPalette.orange)
          Text(report.updated, style: .relative)
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(WidgetPalette.orange)
            .lineLimit(1)
        } else {
          Circle()
            .fill(WidgetPalette.teal)
            .frame(width: 5, height: 5)
          Text("Updated")
            .font(.caption2)
            .foregroundStyle(.secondary)
          Text(report.updated, style: .time)
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
    }
  }

  private var rightActivityColumn: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(prioritizedActivities.isEmpty ? "Agents" : "Activity")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer()
        if isStale {
          Text("Stale")
            .font(.caption2.weight(.bold))
            .foregroundStyle(WidgetPalette.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(WidgetPalette.orange.opacity(0.16), in: Capsule())
        }
      }

      if !prioritizedActivities.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(prioritizedActivities.prefix(3))) { activity in
            HStack(spacing: 6) {
              Circle()
                .fill(!activity.replies.isEmpty ? WidgetPalette.orange : WidgetPalette.teal)
                .frame(width: 6, height: 6)

              VStack(alignment: .leading, spacing: 1) {
                let title = activity.title.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(title.isEmpty ? "Untitled" : title)
                  .font(.caption.weight(.medium))
                  .foregroundStyle(.primary)
                  .lineLimit(1)

                Text(activity.agent)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }

              Spacer(minLength: 2)

              if !activity.replies.isEmpty {
                Text("Unread")
                  .font(.caption2.weight(.bold))
                  .monospacedDigit()
                  .foregroundStyle(WidgetPalette.orange)
                  .padding(.horizontal, 5.5)
                  .padding(.vertical, 1.5)
                  .background(WidgetPalette.orange.opacity(0.16), in: Capsule())
              } else if activity.running {
                Image(systemName: "bolt.fill")
                  .font(.caption2.weight(.bold))
                  .foregroundStyle(WidgetPalette.teal)
              }
            }
          }
        }
      } else if !report.agents.isEmpty {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(Array(report.agents.prefix(3))) { agent in
            HStack(spacing: 6) {
              Circle()
                .fill(agent.running > 0 ? WidgetPalette.teal : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
              Text(agent.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
              Spacer(minLength: 2)
              if let issue = agent.issue, !issue.isEmpty {
                Text(issue)
                  .font(.caption2)
                  .foregroundStyle(WidgetPalette.orange)
                  .lineLimit(1)
              } else {
                Text("Idle")
                  .font(.caption2)
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
      } else {
        Spacer(minLength: 0)
        Label("All caught up", systemImage: "checkmark.circle.fill")
          .font(.caption.weight(.medium))
          .foregroundStyle(WidgetPalette.teal)
      }

      Spacer(minLength: 0)
    }
  }
}

// MARK: - Status View & Palette

private struct WidgetStatusView: View {
  let symbol: String
  let title: String
  let message: String
  let tint: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 5) {
        Image(systemName: "waveform.path.ecg")
          .font(.caption.weight(.bold))
          .foregroundStyle(WidgetPalette.teal)
        Text("Codemon")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }

      Spacer(minLength: 0)

      Image(systemName: symbol)
        .font(.title3.weight(.semibold))
        .foregroundStyle(tint)

      Text(title)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(1)

      Text(message)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(2)

      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

private enum WidgetPalette {
  static let teal = Color(red: 0.08, green: 0.64, blue: 0.72)
  static let orange = Color(red: 0.94, green: 0.49, blue: 0.08)
}
