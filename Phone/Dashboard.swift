import SwiftUI
import UIKit

enum DashboardSection: String, CaseIterable, Identifiable {
  case system, sessions, agentLimits, contextWarnings, activity

  var id: String { rawValue }
  var title: String {
    switch self {
    case .system: "System"
    case .sessions: "Sessions"
    case .agentLimits: "Agent limits"
    case .contextWarnings: "Large Context Window"
    case .activity: "Activity"
    }
  }

  static let storageKey = "phone.dashboardSectionOrder"
  static let hiddenKey = "phone.hiddenDashboardSections"

  static func visible(order stored: String, hidden: String) -> [Self] {
    let excluded = Set(hidden.split(separator: ",").map(String.init))
    return order(from: stored).filter { !excluded.contains($0.rawValue) }
  }

  static var defaultOrder: String { allCases.map(\.rawValue).joined(separator: ",") }

  static func order(from stored: String) -> [Self] {
    var result: [Self] = []
    for value in stored.split(separator: ",") {
      if let section = Self(rawValue: String(value)), !result.contains(section) {
        result.append(section)
      }
    }
    return result + allCases.filter { !result.contains($0) }
  }
}

struct PhoneDashboard: View {
  var previewSection: DashboardSection? = nil
  let report: MacReport
  let scroll: ScrollViewProxy
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let targets: [String: SyncState.ChatTarget]
  let reply: (SyncState.ChatTarget) -> Void
  let clear: (Set<String>) -> Void
  @Environment(\.appearanceStyle) private var style
  @AppStorage(DashboardSection.storageKey) private var sectionOrder = DashboardSection.defaultOrder
  @AppStorage(DashboardSection.hiddenKey) private var hiddenSections = ""

  private var visibleSections: [DashboardSection] {
    DashboardSection.visible(order: sectionOrder, hidden: hiddenSections)
  }

  private var systemMetrics: [Metric] {
    report.metrics.filter { !$0.label.localizedCaseInsensitiveContains("pressure") }
  }

  private var allReplyKeys: Set<String> {
    Set(report.activities.flatMap(\.replies.keys))
  }

  private var activeAgentCount: Int {
    report.agents.filter { $0.running > 0 }.count
  }

  private var unreadThreadsByAgent: [String: Int] {
    report.activities.reduce(into: [:]) { counts, activity in
      guard !activity.replies.isEmpty else { return }
      counts[activity.agent, default: 0] += 1
    }
  }

  private func unreadCount(for agent: AgentCount) -> Int? {
    unreadThreadsByAgent[agent.name] ?? (agent.unread == nil ? nil : 0)
  }

  var body: some View {
    if let previewSection {
      content(for: previewSection)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(previewSection.title)
    } else {
      VStack(alignment: .leading, spacing: CGFloat(style.typography.sectionSpacing)) {
        ForEach(visibleSections) { section in
          content(for: section)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("phoneDashboard")
    }
  }

  @ViewBuilder
  private func content(for section: DashboardSection) -> some View {
    switch section {
    case .system: metricsSection
    case .sessions: sessionsSection
    case .agentLimits: agentLimitsSection
    case .contextWarnings: contextWarningsSection
    case .activity: activitySection.id("activity")
    }
  }

  // MARK: - Hero Summary

  private var summarySection: some View {
    let totalUnread = report.unreadThreadCount
    let questions = report.activities.lazy.filter(\.hasUnreadQuestion).count
    let hasQuestions = questions > 0
    return HStack(spacing: style.elevation == .crisp ? 10 : 12) {
      Button {
        let target = report.activities.first { $0.running }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) {
          scroll.scrollTo(target?.id ?? "activity", anchor: .top)
        }
      } label: {
        SummaryMetricTile(
          title: "Running",
          count: report.running,
          subtitle: runningSubtitle,
          systemImage: "bolt.fill",
          accent: style.accents.primary.color,
          ink: style.accents.primaryInk.color,
          tint: style.accents.primaryTint.color,
          isActive: report.running > 0,
          accessibilityID: "dashboard.runningCard"
        )
      }
      .buttonStyle(.plain)
      .disabled(!visibleSections.contains(.activity))
      .accessibilityHint(visibleSections.contains(.activity) ? "Jump to running conversations" : "")

      Button {
        let target = report.activities.first { !$0.replies.isEmpty }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) {
          scroll.scrollTo(target?.id ?? "activity", anchor: .top)
        }
      } label: {
        SummaryMetricTile(
          title: "Unread",
          count: totalUnread,
          subtitle: hasQuestions ? "\(questions) \(questions == 1 ? "needs" : "need") a reply" : unreadSubtitle,
          systemImage: hasQuestions
            ? "questionmark.bubble.fill" : (totalUnread > 0 ? "bell.badge.fill" : "checkmark.circle.fill"),
          accent: hasQuestions ? style.accents.info.color : style.accents.warning.color,
          ink: hasQuestions ? style.accents.infoInk.color : style.accents.warningInk.color,
          tint: hasQuestions ? style.accents.infoTint.color : style.accents.warningTint.color,
          isActive: totalUnread > 0,
          accessibilityID: "dashboard.unreadCard"
        )
      }
      .buttonStyle(.plain)
      .disabled(!visibleSections.contains(.activity))
      .accessibilityHint(visibleSections.contains(.activity) ? "Jump to unread conversations" : "")
    }
  }

  private var runningSubtitle: String {
    guard report.running > 0 else { return "All agents idle" }
    if activeAgentCount == 0 { return "Active tasks" }
    return activeAgentCount == 1 ? "1 active agent" : "\(activeAgentCount) active agents"
  }

  private var unreadSubtitle: String {
    switch report.unreadThreadCount {
    case 0: "All caught up"
    case 1: "1 thread"
    default: "\(report.unreadThreadCount) threads"
    }
  }

  @ViewBuilder
  private var contextWarningsSection: some View {
    if !report.contextWarnings.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        SectionHeading(title: "Large Context Window")
          .padding(.horizontal, 4)
        DashboardCard {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(report.contextWarnings) { activity in
              if let percent = activity.contextWarningPercent {
                LabeledContent(activity.title, value: "\(percent)% used")
                  .foregroundStyle(style.accents.warningInk.color)
              }
            }
          }
          .font(.subheadline)
          .padding(CGFloat(style.typography.cardPaddingHorizontal))
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("dashboard.contextWarningsSection")
    }
  }

  @ViewBuilder
  private var agentLimitsSection: some View {
    if let limits = report.agentLimits, !limits.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        SectionHeading(title: "Agent limits")
          .padding(.horizontal, 4)
        DashboardCard {
          TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 10) {
              ForEach(limits) { limit in
                agentLimitRow(limit, now: context.date)
              }
            }
            .padding(CGFloat(style.typography.cardPaddingHorizontal))
          }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("dashboard.agentLimitsSection")
    }
  }

  private func agentLimitRow(_ limit: AgentLimit, now: Date) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      LabeledContent("\(limit.provider) · \(limit.window)", value: "\(limit.remaining)% left")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(style.text.primary.color)
      if let observed = limit.observed {
        Text("Recorded \(AgentLimit.observationDescription(observed, now: now))")
      }
      if let reset = limit.reset, !(limit.remaining == 100 && reset <= now) {
        Text(AgentLimit.resetDescription(reset, now: now))
      }
      if let forecast = limit.forecastStatus(at: now) {
        Text(forecast)
          .foregroundStyle(limit.upcomingExhaustion(at: now) != nil || limit.remaining == 0 ? style.accents.warningInk.color : style.text.secondary.color)
      }
    }
    .font(.caption)
    .foregroundStyle(style.text.secondary.color)
  }

  // MARK: - Sessions

  private var sessionsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        SectionHeading(title: "Sessions")
        Spacer()
        if !report.agents.isEmpty {
          Text("\(activeAgentCount)/\(report.agents.count) active")
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(style.text.secondary.color)
        }
      }
      .padding(.horizontal, 4)

      summarySection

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
                CardDivider(leadingInset: 32)
              }
              AgentRow(agent: agent, unreadCount: unreadCount(for: agent))
            }
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.sessionsSection")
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
          VStack(spacing: style.elevation == .crisp ? 11 : 13) {
            ForEach(systemMetrics) { metric in
              MetricBarRow(metric: metric)
            }
          }
          .padding(.horizontal, CGFloat(style.typography.cardPaddingHorizontal))
          .padding(.vertical, CGFloat(style.typography.cardPaddingVertical) + 1)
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
          let buttonCorner = style.badgeCornerRadius(height: 26)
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
            .foregroundStyle(style.accents.warningInk.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
              style.accents.warningTint.color,
              in: RoundedRectangle(cornerRadius: buttonCorner, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: buttonCorner, style: .continuous)
                .strokeBorder(
                  style.accents.warning.color.opacity(0.28),
                  lineWidth: CGFloat(style.borders.width)
                )
            )
          }
          .buttonStyle(.plain)
          .fixedSize(horizontal: true, vertical: false)
          .contentShape(RoundedRectangle(cornerRadius: buttonCorner, style: .continuous))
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
                CardDivider(leadingInset: CGFloat(style.typography.cardPaddingHorizontal))
              }
              ActivityRow(activity: activity, openChat: targets[activity.id].map { target in
                { reply(target) }
              }) {
                clear(Set(activity.replies.keys))
              }
              .id(activity.id)
            }
          }
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.activitySection")
  }
}

// MARK: - Reusable Surfaces

private struct SectionHeading: View {
  let title: String
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    Text(style.headingText(title))
      .font(
        .system(
          style.typography.headingUppercase ? .caption : .subheadline,
          design: style.typography.titleDesign.swiftUI,
          weight: style.typography.headingWeight.swiftUI
        )
      )
      .tracking(style.typography.headingTracking)
      .foregroundStyle(style.text.secondary.color)
      .accessibilityAddTraits(.isHeader)
  }
}

private struct CardDivider: View {
  let leadingInset: CGFloat
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    if style.isSystemDefault {
      Divider()
        .padding(.leading, leadingInset)
    } else {
      Rectangle()
        .fill(style.borders.divider.color)
        .frame(height: 1)
        .padding(.leading, leadingInset)
    }
  }
}

private struct DashboardCard<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @Environment(\.appearanceStyle) private var style

  private var cardCornerRadius: CGFloat {
    CGFloat(style.radii.card)
  }

  var body: some View {
    content()
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        style.surfaces.card.color,
        in: RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
          .strokeBorder(style.borders.subtle.color, lineWidth: CGFloat(style.borders.width))
      )
      .shadow(
        color: style.elevation == .airy ? Color.black.opacity(0.05) : .clear,
        radius: style.elevation == .airy ? 10 : 0,
        x: 0,
        y: style.elevation == .airy ? 3 : 0
      )
  }
}

private struct EmptyCardRow: View {
  let systemImage: String
  let title: String
  let subtitle: String
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    HStack(spacing: 11) {
      Image(systemName: systemImage)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(style.text.tertiary.color)
        .frame(width: 28, height: 28)
        .background(
          style.surfaces.barTrack.color,
          in: RoundedRectangle(cornerRadius: CGFloat(style.radii.control), style: .continuous)
        )
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.subheadline.weight(style.typography.rowTitleWeight.swiftUI))
          .foregroundStyle(style.text.primary.color)
        Text(subtitle)
          .font(.caption)
          .foregroundStyle(style.text.secondary.color)
      }

      Spacer(minLength: 0)
    }
    .padding(.horizontal, CGFloat(style.typography.cardPaddingHorizontal))
    .padding(.vertical, CGFloat(style.typography.cardPaddingVertical))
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
  @Environment(\.appearanceStyle) private var style

  private var cardCornerRadius: CGFloat {
    CGFloat(style.radii.card)
  }

  private var showsAmbientSheen: Bool {
    style.elevation != .flat && style.elevation != .crisp
  }

  var body: some View {
    VStack(alignment: .leading, spacing: style.elevation == .crisp ? 6 : 8) {
      HStack(spacing: 6) {
        Image(systemName: systemImage)
          .font(.caption.weight(.semibold))
          .foregroundStyle(isActive ? ink : style.text.secondary.color)
          .accessibilityHidden(true)

        Text(style.headingText(title))
          .font(
            .system(
              style.typography.headingUppercase ? .caption : .subheadline,
              design: style.typography.titleDesign.swiftUI,
              weight: style.typography.headingWeight.swiftUI
            )
          )
          .tracking(style.typography.headingTracking)
          .foregroundStyle(style.text.secondary.color)
          .lineLimit(1)

        Spacer(minLength: 4)

        if isActive {
          Circle()
            .fill(accent)
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
        }
      }

      Text("\(count)")
        .font(
          .system(
            size: style.elevation == .crisp ? 32 : 36,
            weight: style.typography.titleWeight.swiftUI,
            design: style.typography.numericDesign.swiftUI
          )
        )
        .monospacedDigit()
        .contentTransition(.numericText())
        .foregroundStyle(isActive ? ink : style.text.secondary.color)
        .lineLimit(1)
        .minimumScaleFactor(0.75)

      Text(subtitle)
        .font(.caption)
        .foregroundStyle(style.text.secondary.color)
        .lineLimit(1)
    }
    .padding(.horizontal, CGFloat(style.typography.cardPaddingHorizontal))
    .padding(.vertical, CGFloat(style.typography.cardPaddingVertical))
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      ZStack(alignment: .topLeading) {
        style.surfaces.card.color
        if showsAmbientSheen {
          LinearGradient(
            colors: [
              accent.opacity(isActive ? (style.elevation == .layered ? 0.16 : 0.12) : 0.03),
              Color.clear,
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
    }
    .overlay(
      RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
        .strokeBorder(
          isActive ? accent.opacity(style.elevation == .crisp ? 0.45 : 0.28) : style.borders.subtle.color,
          lineWidth: isActive ? CGFloat(style.borders.emphasizedWidth) : CGFloat(style.borders.width)
        )
    )
    .shadow(
      color: style.elevation == .airy ? Color.black.opacity(0.06) : .clear,
      radius: style.elevation == .airy ? 10 : 0,
      x: 0,
      y: style.elevation == .airy ? 4 : 0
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
  @Environment(\.appearanceStyle) private var style

  private var resolvedUnreadCount: Int {
    unreadCount ?? 0
  }

  private var hasIssue: Bool {
    guard let issue = agent.issue else { return false }
    return !issue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var indicatorColor: Color {
    if agent.running > 0 { return style.accents.primary.color }
    if hasIssue || resolvedUnreadCount > 0 { return style.accents.warning.color }
    return style.text.tertiary.color
  }

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Circle()
        .fill(indicatorColor)
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(agent.name)
          .font(.subheadline.weight(style.typography.rowTitleWeight.swiftUI))
          .foregroundStyle(style.text.primary.color)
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
          .foregroundStyle(style.accents.warningInk.color)
        }
      }

      Spacer(minLength: 8)

      HStack(spacing: 8) {
        if agent.running > 0 {
          Text("\(agent.running) running")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(style.accents.primaryInk.color)
        }

        if agent.running > 0 && resolvedUnreadCount > 0 {
          Text("·")
            .font(.caption)
            .foregroundStyle(style.text.tertiary.color)
            .accessibilityHidden(true)
        }

        if resolvedUnreadCount > 0 {
          Text("\(resolvedUnreadCount) unread")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(style.accents.warningInk.color)
        }

        if agent.running == 0 && resolvedUnreadCount == 0 && !hasIssue {
          Text("Idle")
            .font(.caption.weight(.medium))
            .foregroundStyle(style.text.tertiary.color)
        }
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, CGFloat(style.typography.cardPaddingHorizontal))
    .padding(.vertical, CGFloat(style.typography.cardPaddingVertical) - 1)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("dashboard.agent.\(agent.id)")
  }
}

private struct StatusBadge: View {
  let text: String
  let foreground: Color
  let background: Color
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    Text(text)
      .font(.caption.weight(.semibold))
      .monospacedDigit()
      .foregroundStyle(foreground)
      .padding(.horizontal, 8)
      .padding(.vertical, 3.5)
      .background(
        background,
        in: RoundedRectangle(cornerRadius: style.badgeCornerRadius(height: 22), style: .continuous)
      )
      .lineLimit(1)
  }
}

// MARK: - Metric Bar Row

private struct MetricBarRow: View {
  let metric: Metric
  @Environment(\.appearanceStyle) private var style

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
    if isFull { return style.accents.danger.color }
    return isHigh ? style.accents.warning.color : style.accents.primary.color
  }

  private var barInk: Color {
    if isFull { return style.accents.dangerInk.color }
    return isHigh ? style.accents.warningInk.color : style.accents.primaryInk.color
  }

  private var percentColor: Color {
    if isFull { return style.accents.dangerInk.color }
    return isHigh ? style.accents.warningInk.color : style.text.primary.color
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
          .font(.subheadline.weight(style.typography.rowTitleWeight.swiftUI))
          .foregroundStyle(style.text.primary.color)
          .lineLimit(1)

        Spacer(minLength: 8)

        if let rawAmountText {
          Text(rawAmountText)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(style.text.secondary.color)
            .lineLimit(1)
        }

        if let percentText {
          Text(percentText)
            .font(
              .system(
                .subheadline,
                design: style.typography.numericDesign.swiftUI,
                weight: .semibold
              )
            )
            .monospacedDigit()
            .foregroundStyle(percentColor)
            .frame(minWidth: 44, alignment: .trailing)
            .lineLimit(1)
        }
      }

      if let clampedFraction {
        let barCorner = min(CGFloat(style.radii.bar), 4)
        GeometryReader { proxy in
          let width = proxy.size.width
          let fillWidth = clampedFraction > 0 ? max(6, width * clampedFraction) : 0

          ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: barCorner, style: .continuous)
              .fill(style.surfaces.barTrack.color)

            if style.elevation == .flat || style.elevation == .crisp {
              RoundedRectangle(cornerRadius: barCorner, style: .continuous)
                .fill(barAccent)
                .frame(width: min(width, fillWidth))
                .animation(.snappy(duration: 0.35), value: clampedFraction)
            } else {
              RoundedRectangle(cornerRadius: barCorner, style: .continuous)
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
        }
        .frame(height: style.elevation == .crisp || style.elevation == .flat ? 6 : 7)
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
  let openChat: (() -> Void)?
  let markRead: () -> Void
  @Environment(\.appearanceStyle) private var style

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
    if activity.hasUnreadQuestion { return style.accents.info.color }
    if hasUnread { return style.accents.warning.color }
    if activity.running { return style.accents.primary.color }
    return style.borders.divider.color
  }

  var body: some View {
    HStack(spacing: 8) {
      if let openChat {
        Button(action: openChat) { rowContent }
          .buttonStyle(.plain)
          .accessibilityHint("Open conversation")
          .accessibilityIdentifier("dashboard.quickReply.\(activity.id)")
      } else {
        rowContent
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("dashboard.statusOnly.\(activity.id)")
      }
      if hasUnread {
        Button(action: markRead) {
          HStack(spacing: 4) {
            Image(systemName: "checkmark")
              .font(.caption2.weight(.bold))
              .accessibilityHidden(true)
            Text("Mark Read")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(style.accents.warningInk.color)
          .frame(minHeight: 44)
          .padding(.trailing, CGFloat(style.typography.cardPaddingHorizontal))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Rectangle())
        .accessibilityHint("Marks \(activity.replies.count) replies in \(displayTitle) as read")
        .accessibilityIdentifier("dashboard.clearActivityButton.\(activity.id)")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("dashboard.activity.\(activity.id)")
  }

  private var rowContent: some View {
    HStack(alignment: .top, spacing: 10) {
      RoundedRectangle(cornerRadius: style.typography.usePillIndicators ? 2 : 1, style: .continuous)
        .fill(accentBarColor)
        .frame(width: 3, height: 34)
        .padding(.top, 2)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 6) {
        Text(displayTitle)
          .font(.subheadline.weight(style.typography.rowTitleWeight.swiftUI))
          .foregroundStyle(style.text.primary.color)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)

        HStack(alignment: .center, spacing: 6) {
          Text(activity.agent)
            .font(.caption.weight(.medium))
            .foregroundStyle(style.text.secondary.color)
            .lineLimit(1)

          if let latestReplyDate {
            Text("·")
              .font(.caption)
              .foregroundStyle(style.text.tertiary.color)
              .accessibilityHidden(true)

            TimelineView(.periodic(from: .now, by: 30)) { context in
              Text(Self.compactTime(latestReplyDate, relativeTo: context.date))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(style.text.secondary.color)
                .lineLimit(1)
            }
          }

        }
        HStack(spacing: 6) {
          HStack(spacing: 6) {
            if activity.running {
              Text("Running")
                .font(.caption.weight(.semibold))
                .foregroundStyle(style.accents.primaryInk.color)
            }

            if activity.running && hasUnread {
              Text("·")
                .font(.caption)
                .foregroundStyle(style.text.tertiary.color)
                .accessibilityHidden(true)
            }

            if activity.hasUnreadQuestion {
              Label("Needs reply", systemImage: "questionmark.bubble.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(style.accents.infoInk.color)
            } else if hasUnread {
              Text("Unread")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(style.accents.warningInk.color)
            }
          }
          Spacer(minLength: 4)
          if openChat != nil {
            Label("Chat", systemImage: "bubble.left.fill")
              .font(.caption.weight(.semibold))
              .foregroundStyle(style.accents.primaryInk.color)
              .fixedSize()
          } else {
            Text("Status only")
              .font(.caption)
              .foregroundStyle(style.text.secondary.color)
              .fixedSize()
          }
        }
      }
    }
    .padding(.leading, CGFloat(style.typography.cardPaddingHorizontal))
    .padding(.trailing, hasUnread ? 0 : CGFloat(style.typography.cardPaddingHorizontal))
    .padding(.vertical, CGFloat(style.typography.cardPaddingVertical) - 1)
    .contentShape(Rectangle())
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
