import SwiftUI
import UIKit

struct PhoneDashboard: View {
  let report: MacReport
  let clear: (Set<String>) -> Void

  private var systemMetrics: [Metric] {
    report.metrics.filter { !$0.label.localizedCaseInsensitiveContains("pressure") }
  }

  private var allReplyKeys: Set<String> {
    Set(report.activities.flatMap(\.replies.keys))
  }

  private var activeAgentCount: Int {
    report.agents.filter { $0.running > 0 }.count
  }

  private var unreadActivityCount: Int {
    report.activities.filter { !$0.replies.isEmpty }.count
  }

  private var activityUnreadByAgent: [String: Int] {
    report.activities.reduce(into: [:]) { counts, activity in
      guard !activity.replies.isEmpty else { return }
      counts[activity.agent, default: 0] += activity.replies.count
    }
  }

  private var totalUnread: Int {
    let activityTotal = activityUnreadByAgent.values.reduce(0, +)
    return max(report.unread, activityTotal)
  }

  private func unreadCount(for agent: AgentCount) -> Int? {
    if let activityUnread = activityUnreadByAgent[agent.name], activityUnread > 0 {
      return max(agent.unread ?? 0, activityUnread)
    }
    return agent.unread
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      summarySection
      agentsSection
      metricsSection
      activitySection
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("phoneDashboard")
  }

  // MARK: - Hero Summary

  private var summarySection: some View {
    HStack(spacing: 12) {
      SummaryMetricTile(
        title: "Running",
        count: report.running,
        subtitle: runningSubtitle,
        systemImage: "bolt.fill",
        accent: Palette.teal,
        ink: Palette.tealInk,
        tint: Palette.tealTint,
        isActive: report.running > 0,
        accessibilityID: "dashboard.runningCard"
      )

      SummaryMetricTile(
        title: "Unread",
        count: totalUnread,
        subtitle: unreadSubtitle,
        systemImage: totalUnread > 0 ? "bell.badge.fill" : "checkmark.circle.fill",
        accent: Palette.orange,
        ink: Palette.orangeInk,
        tint: Palette.orangeTint,
        isActive: totalUnread > 0,
        accessibilityID: "dashboard.unreadCard"
      )
    }
  }

  private var runningSubtitle: String {
    guard report.running > 0 else { return "All agents idle" }
    if activeAgentCount == 0 { return "Active tasks" }
    return activeAgentCount == 1 ? "1 active agent" : "\(activeAgentCount) active agents"
  }

  private var unreadSubtitle: String {
    guard totalUnread > 0 else { return "All caught up" }
    return unreadActivityCount == 1 ? "1 thread" : "\(unreadActivityCount) threads"
  }

  // MARK: - Agent Breakdown

  private var agentsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        SectionHeading(title: "Agents")
        Spacer()
        if !report.agents.isEmpty {
          Text("\(activeAgentCount)/\(report.agents.count) active")
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Palette.secondaryText)
        }
      }
      .padding(.horizontal, 4)

      DashboardCard {
        if report.agents.isEmpty {
          EmptyCardRow(
            systemImage: "bolt.fill",
            title: "No agents reporting",
            subtitle: "Connected coding agents will appear here."
          )
        } else {
          VStack(spacing: 0) {
            ForEach(Array(report.agents.enumerated()), id: \.element.id) { index, agent in
              if index > 0 {
                Divider()
                  .padding(.leading, 32)
              }
              AgentRow(agent: agent, unreadCount: unreadCount(for: agent))
            }
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.agentsSection")
  }

  // MARK: - System Metrics (CPU / RAM / SSD)

  private var metricsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionHeading(title: "System")
        .padding(.horizontal, 4)

      DashboardCard {
        if systemMetrics.isEmpty {
          EmptyCardRow(
            systemImage: "cpu",
            title: "No system metrics",
            subtitle: "CPU, RAM, and SSD usage will appear here."
          )
        } else {
          VStack(spacing: 13) {
            ForEach(systemMetrics) { metric in
              MetricBarRow(metric: metric)
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 13)
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.metricsSection")
  }

  // MARK: - Activity

  private var activitySection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 8) {
        SectionHeading(title: "Activity")
        Spacer()
        if !allReplyKeys.isEmpty {
          Button {
            clear(allReplyKeys)
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "checkmark.circle")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
              Text("Mark All Read")
                .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Palette.orangeInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Palette.orangeTint, in: Capsule())
            .overlay(
              Capsule()
                .strokeBorder(Palette.orange.opacity(0.28), lineWidth: 0.75)
            )
          }
          .buttonStyle(.plain)
          .fixedSize(horizontal: true, vertical: false)
          .contentShape(Capsule())
          .accessibilityHint("Marks all \(allReplyKeys.count) unread replies as read")
          .accessibilityIdentifier("dashboard.clearAllButton")
        }
      }
      .padding(.horizontal, 4)

      DashboardCard {
        if report.activities.isEmpty {
          EmptyCardRow(
            systemImage: "tray",
            title: "No recent activity",
            subtitle: "Active sessions and unread replies will appear here."
          )
        } else {
          VStack(spacing: 0) {
            ForEach(Array(report.activities.enumerated()), id: \.element.id) { index, activity in
              if index > 0 {
                Divider()
                  .padding(.leading, 14)
              }
              ActivityRow(activity: activity) {
                clear(Set(activity.replies.keys))
              }
            }
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.activitySection")
  }
}

// MARK: - Palette

private enum Palette {
  static let teal = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.22, green: 0.78, blue: 0.85, alpha: 1)
        : UIColor(red: 0.05, green: 0.58, blue: 0.65, alpha: 1)
    }
  )

  static let tealInk = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.35, green: 0.85, blue: 0.90, alpha: 1)
        : UIColor(red: 0.00, green: 0.45, blue: 0.52, alpha: 1)
    }
  )

  static let tealTint = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.22, green: 0.78, blue: 0.85, alpha: 0.18)
        : UIColor(red: 0.05, green: 0.58, blue: 0.65, alpha: 0.12)
    }
  )

  static let orange = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1.00, green: 0.62, blue: 0.16, alpha: 1)
        : UIColor(red: 0.92, green: 0.45, blue: 0.05, alpha: 1)
    }
  )

  static let orangeInk = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1.00, green: 0.68, blue: 0.26, alpha: 1)
        : UIColor(red: 0.74, green: 0.33, blue: 0.00, alpha: 1)
    }
  )

  static let orangeTint = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1.00, green: 0.62, blue: 0.16, alpha: 0.20)
        : UIColor(red: 0.92, green: 0.45, blue: 0.05, alpha: 0.13)
    }
  )

  static let red = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1.00, green: 0.32, blue: 0.28, alpha: 1)
        : UIColor(red: 0.84, green: 0.16, blue: 0.16, alpha: 1)
    }
  )

  static let redInk = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1.00, green: 0.42, blue: 0.38, alpha: 1)
        : UIColor(red: 0.72, green: 0.11, blue: 0.11, alpha: 1)
    }
  )

  static let label = Color(uiColor: .label)
  static let secondaryText = Color(uiColor: .secondaryLabel)
  static let tertiaryText = Color(uiColor: .tertiaryLabel)
  static let quaternaryText = Color(uiColor: .quaternaryLabel)

  static let cardSurface = Color(uiColor: .secondarySystemGroupedBackground)

  static let cardBorder = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.08)
        : UIColor.black.withAlphaComponent(0.05)
    }
  )

  static let barTrack = Color(uiColor: .systemFill)
}

// MARK: - Reusable Surfaces

private struct SectionHeading: View {
  let title: String

  var body: some View {
    Text(title)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Palette.secondaryText)
  }
}

private struct DashboardCard<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .strokeBorder(Palette.cardBorder, lineWidth: 0.75)
      )
  }
}

private struct EmptyCardRow: View {
  let systemImage: String
  let title: String
  let subtitle: String

  var body: some View {
    HStack(spacing: 11) {
      Image(systemName: systemImage)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Palette.tertiaryText)
        .frame(width: 28, height: 28)
        .background(Palette.barTrack, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(Palette.label)
        Text(subtitle)
          .font(.caption)
          .foregroundStyle(Palette.secondaryText)
      }

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
  }
}

// MARK: - Hero Summary Tile

private struct SummaryMetricTile: View {
  let title: String
  let count: Int
  let subtitle: String
  let systemImage: String
  let accent: Color
  let ink: Color
  let tint: Color
  let isActive: Bool
  let accessibilityID: String

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 7) {
        Image(systemName: systemImage)
          .font(.caption.weight(.bold))
          .foregroundStyle(isActive ? ink : Palette.secondaryText)
          .frame(width: 24, height: 24)
          .background(isActive ? tint : Palette.barTrack, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .accessibilityHidden(true)

        Text(title)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Palette.secondaryText)
          .lineLimit(1)

        Spacer(minLength: 4)

        if isActive {
          Circle()
            .fill(accent)
            .frame(width: 7, height: 7)
            .overlay(
              Circle()
                .stroke(accent.opacity(0.32), lineWidth: 3)
            )
            .accessibilityHidden(true)
        }
      }

      Text("\(count)")
        .font(.system(size: 36, weight: .bold, design: .rounded))
        .monospacedDigit()
        .contentTransition(.numericText())
        .foregroundStyle(isActive ? ink : Palette.secondaryText)
        .lineLimit(1)
        .minimumScaleFactor(0.75)

      Text(subtitle)
        .font(.caption)
        .foregroundStyle(Palette.secondaryText)
        .lineLimit(1)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      ZStack(alignment: .topLeading) {
        Palette.cardSurface
        LinearGradient(
          colors: [
            accent.opacity(isActive ? 0.13 : 0.03),
            Color.clear
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(isActive ? accent.opacity(0.28) : Palette.cardBorder, lineWidth: isActive ? 1 : 0.75)
    )
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(title), \(count), \(subtitle)")
    .accessibilityIdentifier(accessibilityID)
  }
}

// MARK: - Agent Row

private struct AgentRow: View {
  let agent: AgentCount
  let unreadCount: Int?

  private var resolvedUnreadCount: Int {
    unreadCount ?? 0
  }

  private var hasIssue: Bool {
    guard let issue = agent.issue else { return false }
    return !issue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var indicatorColor: Color {
    if agent.running > 0 { return Palette.teal }
    if hasIssue || resolvedUnreadCount > 0 { return Palette.orange }
    return Palette.tertiaryText
  }

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Circle()
        .fill(indicatorColor)
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(agent.name)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Palette.label)
          .lineLimit(1)

        if let issue = agent.issue, !issue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
              .font(.caption2)
              .accessibilityHidden(true)
            Text(issue)
              .font(.caption2.weight(.medium))
              .lineLimit(2)
          }
          .foregroundStyle(Palette.orangeInk)
        }
      }

      Spacer(minLength: 8)

      HStack(spacing: 6) {
        if agent.running > 0 {
          StatusBadge(
            text: "\(agent.running) running",
            foreground: Palette.tealInk,
            background: Palette.tealTint
          )
        }

        if resolvedUnreadCount > 0 {
          StatusBadge(
            text: "\(resolvedUnreadCount) unread",
            foreground: Palette.orangeInk,
            background: Palette.orangeTint
          )
        }

        if agent.running == 0 && unreadCount == 0 && !hasIssue {
          Text("Idle")
            .font(.caption.weight(.medium))
            .foregroundStyle(Palette.tertiaryText)
        }
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("dashboard.agent.\(agent.id)")
  }
}

private struct StatusBadge: View {
  let text: String
  let foreground: Color
  let background: Color

  var body: some View {
    Text(text)
      .font(.caption.weight(.semibold))
      .monospacedDigit()
      .foregroundStyle(foreground)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(background, in: Capsule())
      .lineLimit(1)
  }
}

// MARK: - Metric Bar Row

private struct MetricBarRow: View {
  let metric: Metric

  private var clampedFraction: Double? {
    guard let fraction = metric.fraction else { return nil }
    return min(max(fraction, 0), 1)
  }

  private var isHigh: Bool {
    (clampedFraction ?? 0) > 0.9
  }

  private var isFull: Bool {
    clampedFraction == 1
  }

  private var percentText: String? {
    guard let clampedFraction else { return nil }
    let rounded = Int((clampedFraction * 100).rounded())
    if rounded == 100 && clampedFraction < 1 { return ">99%" }
    return isHigh && rounded == 90 ? ">90%" : "\(rounded)%"
  }

  private var rawAmountText: String? {
    let trimmed = metric.detail.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let percentText, trimmed == percentText { return nil }
    return trimmed
  }

  private var iconName: String {
    let lower = metric.label.lowercased()
    if lower.contains("cpu") { return "cpu" }
    if lower.contains("ram") || lower.contains("mem") { return "memorychip" }
    if lower.contains("ssd") || lower.contains("disk") || lower.contains("storage") {
      return "internaldrive"
    }
    return "gauge.with.needle"
  }

  private var barAccent: Color {
    if isFull { return Palette.red }
    return isHigh ? Palette.orange : Palette.teal
  }

  private var barInk: Color {
    if isFull { return Palette.redInk }
    return isHigh ? Palette.orangeInk : Palette.tealInk
  }

  private var percentColor: Color {
    if isFull { return Palette.redInk }
    return isHigh ? Palette.orangeInk : Palette.label
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: iconName)
          .font(.caption.weight(.semibold))
          .foregroundStyle(barInk)
          .frame(width: 16, alignment: .center)
          .accessibilityHidden(true)

        Text(metric.label)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Palette.label)
          .lineLimit(1)

        Spacer(minLength: 8)

        if let rawAmountText {
          Text(rawAmountText)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(Palette.secondaryText)
            .lineLimit(1)
        }

        if let percentText {
          Text(percentText)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(percentColor)
            .frame(minWidth: 44, alignment: .trailing)
            .lineLimit(1)
        }
      }

      if let clampedFraction {
        GeometryReader { proxy in
          let width = proxy.size.width
          let fillWidth = clampedFraction > 0 ? max(6, width * clampedFraction) : 0

          ZStack(alignment: .leading) {
            Capsule()
              .fill(Palette.barTrack)

            Capsule()
              .fill(
                LinearGradient(
                  colors: [barAccent.opacity(0.82), barAccent],
                  startPoint: .leading,
                  endPoint: .trailing
                )
              )
              .frame(width: min(width, fillWidth))
              .animation(.snappy(duration: 0.35), value: clampedFraction)
          }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("dashboard.metric.\(metric.id)")
  }
}

// MARK: - Activity Row

private struct ActivityRow: View {
  let activity: Activity
  let markRead: () -> Void

  private var hasUnread: Bool {
    !activity.replies.isEmpty
  }

  private var latestReplyDate: Date? {
    activity.replies.values.max()
  }

  private var displayTitle: String {
    let trimmed = activity.title.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "Untitled" : trimmed
  }

  private var accentBarColor: Color {
    if hasUnread { return Palette.orange }
    if activity.running { return Palette.teal }
    return Palette.quaternaryText
  }

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Capsule()
        .fill(accentBarColor)
        .frame(width: 3, height: 34)
        .padding(.top, 2)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .top, spacing: 8) {
          Text(displayTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.label)
            .lineLimit(2)
            .multilineTextAlignment(.leading)

          Spacer(minLength: 4)

          HStack(spacing: 5) {
            if activity.running {
              StatusBadge(
                text: "Running",
                foreground: Palette.tealInk,
                background: Palette.tealTint
              )
            }

            if hasUnread {
              StatusBadge(
                text: "\(activity.replies.count)",
                foreground: Palette.orangeInk,
                background: Palette.orangeTint
              )
            }
          }
          .fixedSize(horizontal: true, vertical: false)
        }

        HStack(alignment: .center, spacing: 6) {
          Text(activity.agent)
            .font(.caption.weight(.medium))
            .foregroundStyle(Palette.secondaryText)
            .lineLimit(1)

          if let latestReplyDate {
            Text("·")
              .font(.caption)
              .foregroundStyle(Palette.tertiaryText)
              .accessibilityHidden(true)

            TimelineView(.periodic(from: .now, by: 30)) { context in
              Text(Self.compactTime(latestReplyDate, relativeTo: context.date))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
            }
          } else if activity.running {
            Text("·")
              .font(.caption)
              .foregroundStyle(Palette.tertiaryText)
              .accessibilityHidden(true)

            Text("Active")
              .font(.caption.weight(.medium))
              .foregroundStyle(Palette.tealInk)
              .lineLimit(1)
          }

          Spacer(minLength: 6)

          if hasUnread {
            Button(action: markRead) {
              HStack(spacing: 4) {
                Image(systemName: "checkmark")
                  .font(.caption2.weight(.bold))
                  .accessibilityHidden(true)
                Text("Mark Read")
                  .font(.caption.weight(.semibold))
              }
              .foregroundStyle(Palette.orangeInk)
              .padding(.horizontal, 9)
              .padding(.vertical, 5)
              .background(Palette.orangeTint, in: Capsule())
              .overlay(
                Capsule()
                  .strokeBorder(Palette.orange.opacity(0.28), lineWidth: 0.75)
              )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Capsule())
            .accessibilityHint("Marks \(activity.replies.count) replies in \(displayTitle) as read")
            .accessibilityIdentifier("dashboard.clearActivityButton.\(activity.id)")
          }
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.activity.\(activity.id)")
  }

  private static func compactTime(_ date: Date, relativeTo now: Date) -> String {
    let elapsed = max(0, now.timeIntervalSince(date))
    if elapsed < 45 {
      return "Just now"
    }
    if elapsed < 3_600 {
      return "\(max(1, Int(elapsed / 60)))m ago"
    }
    if elapsed < 86_400 {
      return "\(Int(elapsed / 3_600))h ago"
    }
    if elapsed < 604_800 {
      return "\(Int(elapsed / 86_400))d ago"
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}
