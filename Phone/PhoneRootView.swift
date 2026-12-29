import SwiftUI
import StoreKit
import UIKit

struct PhoneRootView: View {
  @ObservedObject var controller: PhoneController
  @Binding var appearanceID: String
  @Binding var darkMode: AppearanceColorScheme
  @Environment(\.appearanceStyle) private var style
  @Environment(\.requestReview) private var requestReview
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("review.activeDays") private var reviewActiveDays = 0
  @AppStorage("review.lastActiveDay") private var reviewLastActiveDay = 0.0
  @AppStorage("review.requestedVersion") private var reviewRequestedVersion = ""
  @State private var visitStarted: Date?
  @State private var settingsRecap: RecapSelection?
  @State private var showingSettings = false
  @State private var replyTarget: ReplyTarget?

  private struct ReplyTarget: Identifiable {
    let deviceID: String
    let activity: Activity?
    var id: String { deviceID + "/" + (activity?.id ?? "recent") }
  }

  var body: some View {
    NavigationStack {
      ZStack {
        AppearanceCanvasBackground(style: style)
          .ignoresSafeArea()

        if let report = controller.selectedReport {
          dashboardScrollView(report: report)
        } else {
          statusScrollView
        }
      }
      .navigationTitle("Codemon")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
              .font(.subheadline.weight(style.typography.titleWeight.swiftUI))
              .foregroundStyle(style.accents.primary.color)
              .accessibilityHidden(true)
            Text("Codemon")
              .font(
                .system(
                  .headline,
                  design: style.typography.titleDesign.swiftUI,
                  weight: style.typography.titleWeight.swiftUI
                )
              )
              .foregroundStyle(style.text.primary.color)
          }
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(.isHeader)
        }

        if let report = controller.selectedReport, report.quickReplyEnabled == true, !controller.isFixtureMode {
          ToolbarItem(placement: .topBarLeading) {
            Button {
              replyTarget = ReplyTarget(deviceID: report.id, activity: nil)
            } label: {
              Image(systemName: "bubble.left.and.bubble.right")
            }
            .accessibilityLabel("Chat")
            .accessibilityIdentifier("phone.chat")
          }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          Button {
            Task { await controller.refresh(reason: .manual) }
          } label: {
            if controller.isRefreshing {
              ProgressView()
                .controlSize(.small)
            } else {
              Image(systemName: "arrow.clockwise")
            }
          }
          .disabled(controller.isRefreshing)
          .accessibilityLabel("Refresh")
          .accessibilityIdentifier("phone.refreshButton")

          Button {
            showingSettings = true
          } label: {
            Image(systemName: "gearshape")
          }
          .accessibilityLabel("Settings and notifications")
          .accessibilityIdentifier("phone.settingsButton")
        }
      }
      .onChange(of: controller.openRecap?.id) {
        if controller.openRecap != nil { showingSettings = false; replyTarget = nil }
      }
      .fullScreenCover(item: $controller.openRecap) { selection in
        PhoneRecapView(controller: controller, selection: selection)
      }
      .sheet(isPresented: $showingSettings, onDismiss: {
        if let settingsRecap, controller.openRecap == nil { controller.openRecap = settingsRecap }
        settingsRecap = nil
      }) {
        PhoneSettingsView(controller: controller, appearanceID: $appearanceID, darkMode: $darkMode) {
          settingsRecap = $0
          showingSettings = false
        }
      }
      .sheet(item: $replyTarget) { target in
        NavigationStack {
          QuickReplyView(controller: controller, deviceID: target.deviceID, activity: target.activity, isSheet: true)
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      controller.recapPreview.clear()
    }
    .onChange(of: scenePhase, initial: true) { _, phase in
      guard !controller.isFixtureMode else { return }
      if phase == .active, visitStarted == nil {
        controller.reviewGate.enterForeground()
        visitStarted = Date()
      } else if phase == .background {
        controller.reviewGate.enterBackground()
        visitStarted = nil
      }
    }
    .task(id: canConsiderReview) {
      guard canConsiderReview else { return }
      let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
      if reviewLastActiveDay != today {
        reviewLastActiveDay = today
        reviewActiveDays += 1
      }
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
      guard reviewActiveDays >= 3, reviewRequestedVersion != version,
        controller.reviewGate.allowsRequest() else { return }
      try? await Task.sleep(for: .seconds(10))
      guard !Task.isCancelled, canConsiderReview, controller.reviewGate.allowsRequest() else { return }
      reviewRequestedVersion = version
      requestReview()
    }
  }

  private var canConsiderReview: Bool {
    guard scenePhase == .active, !showingSettings, replyTarget == nil, !controller.isFixtureMode,
      let visitStarted, let fetched = controller.lastSuccessfulFetch, fetched >= visitStarted,
      controller.accountStatus == .available, !controller.isRefreshing,
      controller.syncIssue == nil, controller.writeError == nil,
      let report = controller.selectedReport else { return false }
    return !report.stale
  }

  // MARK: - Dashboard Content

  private func dashboardScrollView(report: MacReport) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: CGFloat(style.typography.sectionSpacing)) {
          if controller.isFixtureMode {
            FixtureModeBanner()
          }

          if let mac = controller.readyQuickReplyMac {
            InlineAlertBanner(
              systemImage: "bubble.left.fill",
              text: "Chat update from \(mac.name)",
              tint: style.accents.primary.color,
              ink: style.accents.primaryInk.color,
              fill: style.accents.primaryTint.color,
              actionTitle: "View",
              action: { replyTarget = ReplyTarget(deviceID: mac.id, activity: nil) }
            )
            .accessibilityIdentifier("phone.quickReplyBanner")
          }

          if let writeError = controller.writeError {
            InlineAlertBanner(
              systemImage: "exclamationmark.triangle.fill",
              text: writeError,
              tint: style.accents.warning.color,
              ink: style.accents.warningInk.color,
              fill: style.accents.warningTint.color,
              actionTitle: "Dismiss",
              action: { controller.dismissWriteError() }
            )
            .accessibilityIdentifier("phone.writeErrorBanner")
          }

          if let issue = controller.syncIssue {
            InlineAlertBanner(
              systemImage: issue.systemImage,
              text: issue.compactBannerText,
              tint: style.accents.warning.color,
              ink: style.accents.warningInk.color,
              fill: style.accents.warningTint.color,
              actionTitle: "Retry",
              action: {
                Task { await controller.refresh(reason: .manual) }
              }
            )
            .accessibilityIdentifier("phone.syncIssueBanner")
          }

          if controller.sortedDevices.count > 1 {
            DevicePickerStrip(
              devices: controller.sortedDevices,
              selectedID: report.id,
              onSelect: { controller.selectDevice($0) }
            )
          }

          DeviceHeaderCard(
            report: report,
            devices: controller.sortedDevices,
            isRefreshing: controller.isRefreshing,
            onSelectDevice: { controller.selectDevice($0) }
          )

          if let notice = report.recap, let file = notice.latestFile,
            !controller.openedRecaps.contains(file.id.uuidString) {
            PhoneRecapCard(file: file) {
              controller.openRecap = RecapSelection(file: file, history: notice.files ?? [file])
            }
            .task(id: file.id) { await controller.prepareRecap(file) }
          }

          PhoneDashboard(report: report, scroll: proxy, targets: controller.state.chatTargets(for: report),
            reply: { target in
              replyTarget = ReplyTarget(deviceID: target.deviceID, activity: target.activity)
            }) { ids in
            controller.markRead(deviceID: report.id, ids: ids)
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .refreshable {
        await controller.refresh(reason: .manual)
      }
      .accessibilityIdentifier("phone.dashboardScrollView")
    }
  }

  // MARK: - Empty / Account / Offline States

  private var statusScrollView: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 14) {
          if controller.isFixtureMode {
            FixtureModeBanner()
              .padding(.horizontal, 16)
              .padding(.top, 12)
          }

          Spacer(minLength: 24)
          emptyOrStatusContent
            .padding(.horizontal, 20)
          Spacer(minLength: 40)
        }
        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
      }
      .refreshable {
        await controller.refresh(reason: .manual)
      }
    }
  }

  @ViewBuilder
  private var emptyOrStatusContent: some View {
    if controller.isLoading && controller.syncIssue == nil {
      VStack(spacing: 12) {
        ProgressView()
          .controlSize(.large)
        Text(controller.isFixtureMode ? "Loading fixture…" : "Checking iCloud…")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(style.text.secondary.color)
      }
      .accessibilityIdentifier("phone.loadingState")
    } else if controller.accountStatus == .noAccount {
      macSetupView
        .accessibilityIdentifier("phone.accountUnavailableState")
    } else if !controller.isFixtureMode && controller.accountStatus != .available
      && controller.accountStatus != .checking
    {
      accountUnavailableView
    } else if let issue = controller.syncIssue {
      ContentUnavailableView {
        Label(issue.title, systemImage: issue.systemImage)
      } description: {
        Text(issue.message)
      } actions: {
        Button("Try Again") {
          Task { await controller.refresh(reason: .manual) }
        }
        .buttonStyle(.borderedProminent)
        .disabled(controller.isRefreshing)
      }
      .accessibilityIdentifier("phone.syncIssueState")
    } else if controller.isFixtureMode {
      ContentUnavailableView {
        Label("No Macs Synced Yet", systemImage: "laptopcomputer.and.iphone")
      } description: {
        Text("The fixture file has no Mac reports. Add a device report to Documents/dashboard.json and pull to refresh.")
      } actions: {
        refreshButton
      }
      .accessibilityIdentifier("phone.emptyState")
    } else {
      macSetupView
        .accessibilityIdentifier("phone.emptyState")
    }
  }

  private var macSetupView: some View {
    VStack(spacing: 20) {
      Image(systemName: "laptopcomputer.and.iphone")
        .font(.system(size: 48))
        .foregroundStyle(style.accents.primary.color)
        .accessibilityHidden(true)

      Text("Start on your Mac")
        .font(.title.bold())
        .accessibilityAddTraits(.isHeader)

      VStack(alignment: .leading, spacing: 20) {
        setupStep(1, "Install Codemon for Mac",
          "On your Mac, visit codemon.io and select Download DMG. Open the disk image and drag Codemon to Applications.") {
          ShareLink(item: URL(string: "https://codemon.io/")!) {
            Label("Share Mac download link", systemImage: "square.and.arrow.up")
              .foregroundStyle(style.text.onAccent.color)
          }
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("phone.shareMacLink")
        }

        setupStep(2, "Use the same Apple Account",
          controller.accountStatus == .noAccount
            ? "You’re signed out of iCloud on this iPhone. Open Settings and sign in with the Apple Account you use on your Mac."
            : "Check that your Mac and iPhone are signed in to iCloud with the same Apple Account.")

        setupStep(3, "Turn on Sync via iCloud",
          "Open Codemon from Applications. Click its menu bar icon, open Settings and turn on Sync via iCloud. Then refresh here.")
      }

      refreshButton
    }
    .foregroundStyle(style.text.primary.color)
    .frame(maxWidth: 440)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func setupStep<Content: View>(
    _ number: Int, _ title: String, _ detail: String,
    @ViewBuilder action: () -> Content = { EmptyView() }
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text("\(number)")
        .font(.subheadline.bold())
        .foregroundStyle(style.text.onAccent.color)
        .frame(width: 28, height: 28)
        .background(style.accents.primaryFill.color, in: Circle())
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.headline)
        Text(detail)
          .fixedSize(horizontal: false, vertical: true)
          .font(.subheadline)
          .foregroundStyle(style.text.secondary.color)
        action()
      }
    }
  }

  private var refreshButton: some View {
    Button("Refresh") {
      Task { await controller.refresh(reason: .manual) }
    }
    .buttonStyle(.bordered)
    .disabled(controller.isRefreshing)
  }

  private var accountUnavailableView: some View {
    let info = accountStatusCopy(controller.accountStatus)
    return ContentUnavailableView {
      Label(info.title, systemImage: info.symbol)
    } description: {
      Text(info.description)
    } actions: {
      Button("Retry") {
        Task { await controller.refresh(reason: .manual) }
      }
      .buttonStyle(.borderedProminent)
      .disabled(controller.isRefreshing)
    }
    .accessibilityIdentifier("phone.accountUnavailableState")
  }

  private func accountStatusCopy(_ status: CloudAccountState) -> (
    title: String, symbol: String, description: String
  ) {
    switch status {
    case .noAccount:
      return (
        "Sign in to iCloud",
        "icloud.slash",
        "Codemon reads your private iCloud database to sync Mac status. Sign in to iCloud in Settings using the same Apple Account as your Mac."
      )
    case .restricted:
      return (
        "iCloud Restricted",
        "lock.icloud",
        "iCloud access is restricted on this iPhone by Screen Time or device management."
      )
    case .temporarilyUnavailable:
      return (
        "iCloud Temporarily Unavailable",
        "exclamationmark.icloud",
        "Apple iCloud is temporarily unavailable on this device. Pull to refresh in a moment."
      )
    case .couldNotDetermine:
      return (
        "iCloud Status Unavailable",
        "exclamationmark.icloud",
        "Codemon couldn't verify your iCloud account status. Check your connection and try again."
      )
    case .available, .checking, .fixture:
      return ("Checking iCloud", "icloud", "Connecting to iCloud…")
    }
  }
}

// MARK: - Device Chooser & Header

private struct DevicePickerStrip: View {
  let devices: [MacReport]
  let selectedID: String
  let onSelect: (String) -> Void
  @Environment(\.appearanceStyle) private var style

  private var chipCornerRadius: CGFloat {
    style.badgeCornerRadius(height: 36)
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 15)) { context in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(devices) { device in
            let isSelected = device.id == selectedID
            let isStale = context.date.timeIntervalSince(device.updated) > 180
            Button {
              onSelect(device.id)
            } label: {
              HStack(spacing: 6) {
                Image(systemName: DeviceIcon.symbol(for: device.name))
                  .font(.caption.weight(.semibold))
                  .accessibilityHidden(true)

                Text(device.name)
                  .font(.subheadline.weight(style.typography.rowTitleWeight.swiftUI))
                  .lineLimit(1)

                if device.unreadThreadCount > 0 {
                  Text("\(device.unreadThreadCount)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? style.accents.primaryInk.color : style.accents.warningInk.color)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                      isSelected ? style.surfaces.card.color : style.accents.warningTint.color,
                      in: RoundedRectangle(cornerRadius: style.badgeCornerRadius(height: 18), style: .continuous)
                    )
                } else if isStale {
                  Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(isSelected ? style.text.onAccent.color.opacity(0.9) : style.accents.warning.color)
                    .accessibilityLabel("Stale")
                }
              }
              .foregroundStyle(isSelected ? style.text.onAccent.color : style.text.primary.color)
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
              .background(
                isSelected ? style.accents.primaryFill.color : style.surfaces.card.color,
                in: RoundedRectangle(cornerRadius: chipCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: chipCornerRadius, style: .continuous)
                  .strokeBorder(
                    isSelected ? Color.clear : style.borders.subtle.color,
                    lineWidth: CGFloat(style.borders.width)
                  )
              )
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("phone.deviceChip.\(device.id)")
          }
        }
        .padding(.vertical, 1)
      }
      .accessibilityIdentifier("phone.deviceChooser")
    }
  }
}

private struct DeviceHeaderCard: View {
  let report: MacReport
  let devices: [MacReport]
  let isRefreshing: Bool
  let onSelectDevice: (String) -> Void
  @Environment(\.appearanceStyle) private var style

  private var cardCornerRadius: CGFloat {
    CGFloat(style.radii.card)
  }

  private var pillCornerRadius: CGFloat {
    style.badgeCornerRadius(height: 24)
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 15)) { context in
      let isStale = context.date.timeIntervalSince(report.updated) > 180

      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .center, spacing: 10) {
          Image(systemName: DeviceIcon.symbol(for: report.name))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isStale ? style.accents.warningInk.color : style.accents.primaryInk.color)
            .frame(width: 32, height: 32)
            .background(
              isStale ? style.accents.warningTint.color : style.accents.primaryTint.color,
              in: RoundedRectangle(cornerRadius: CGFloat(style.radii.control), style: .continuous)
            )
            .accessibilityHidden(true)

          VStack(alignment: .leading, spacing: 2) {
            if devices.count > 1 {
              Menu {
                ForEach(devices) { device in
                  Button {
                    onSelectDevice(device.id)
                  } label: {
                    let deviceStale = context.date.timeIntervalSince(device.updated) > 180
                    let detail =
                      "\(device.running) running · \(device.unreadThreadCount) unread"
                      + (deviceStale ? " · Stale" : "")
                    Label {
                      Text(device.name)
                      Text(detail)
                    } icon: {
                      Image(systemName: device.id == report.id ? "checkmark" : DeviceIcon.symbol(for: device.name))
                    }
                  }
                }
              } label: {
                HStack(spacing: 4) {
                  Text(report.name)
                    .font(
                      .system(
                        .headline,
                        design: style.typography.titleDesign.swiftUI,
                        weight: style.typography.titleWeight.swiftUI
                      )
                    )
                    .foregroundStyle(style.text.primary.color)
                    .lineLimit(1)
                  Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(style.text.secondary.color)
                }
              }
              .accessibilityLabel("Switch Mac, currently \(report.name)")
              .accessibilityIdentifier("phone.deviceMenu")
            } else {
              Text(report.name)
                .font(
                  .system(
                    .headline,
                    design: style.typography.titleDesign.swiftUI,
                    weight: style.typography.titleWeight.swiftUI
                  )
                )
                .foregroundStyle(style.text.primary.color)
                .lineLimit(1)
                .accessibilityIdentifier("phone.deviceName")
            }

            HStack(spacing: 5) {
              Text(FreshnessFormatter.summary(updated: report.updated, now: context.date))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(isStale ? style.accents.warningInk.color : style.text.secondary.color)
                .lineLimit(1)
            }
            .accessibilityIdentifier("phone.freshnessLabel")
          }

          Spacer(minLength: 8)

          statusPill(isStale: isStale)
        }

        if isStale {
          HStack(spacing: 7) {
            Image(systemName: "clock.badge.exclamationmark")
              .font(.caption.weight(.semibold))
              .foregroundStyle(style.accents.warningInk.color)
              .accessibilityHidden(true)
            Text(
              "Last update was over 3 minutes ago. Check that Codemon is running on \(report.name)."
            )
            .font(.caption)
            .foregroundStyle(style.accents.warningInk.color)
            .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            style.accents.warningTint.color,
            in: RoundedRectangle(cornerRadius: CGFloat(style.radii.control), style: .continuous)
          )
          .accessibilityIdentifier("phone.staleBanner")
        }
      }
      .padding(.horizontal, CGFloat(style.typography.cardPaddingHorizontal))
      .padding(.vertical, CGFloat(style.typography.cardPaddingVertical))
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        ZStack(alignment: .topLeading) {
          style.surfaces.card.color
          if style.elevation == .layered, let glow = style.surfaces.ambientGlow {
            LinearGradient(
              colors: [glow.color.opacity(0.08), Color.clear],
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
            isStale ? style.accents.warning.color.opacity(0.36) : style.borders.subtle.color,
            lineWidth: isStale ? CGFloat(style.borders.emphasizedWidth) : CGFloat(style.borders.width)
          )
      )
      .shadow(
        color: style.elevation == .airy ? Color.black.opacity(0.06) : .clear,
        radius: style.elevation == .airy ? 10 : 0,
        x: 0,
        y: style.elevation == .airy ? 4 : 0
      )
      .accessibilityIdentifier("phone.deviceHeader")
    }
  }

  @ViewBuilder
  private func statusPill(isStale: Bool) -> some View {
    if isRefreshing {
      HStack(spacing: 5) {
        ProgressView()
          .controlSize(.mini)
        Text("Refreshing")
          .font(.caption.weight(.semibold))
      }
      .foregroundStyle(style.accents.primaryInk.color)
      .padding(.horizontal, 9)
      .padding(.vertical, 4)
      .background(
        style.accents.primaryTint.color,
        in: RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
      )
      .accessibilityIdentifier("phone.refreshingBadge")
    } else if isStale {
      HStack(spacing: 4) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.caption2.weight(.bold))
          .accessibilityHidden(true)
        Text("Stale")
          .font(.caption.weight(.semibold))
      }
      .foregroundStyle(style.accents.warningInk.color)
      .padding(.horizontal, 9)
      .padding(.vertical, 4)
      .background(
        style.accents.warningTint.color,
        in: RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
      )
      .accessibilityIdentifier("phone.staleBadge")
    } else {
      HStack(spacing: 5) {
        Circle()
          .fill(style.accents.primary.color)
          .frame(width: 6, height: 6)
          .accessibilityHidden(true)
        Text("Live")
          .font(.caption.weight(.semibold))
      }
      .foregroundStyle(style.accents.primaryInk.color)
      .padding(.horizontal, 9)
      .padding(.vertical, 4)
      .background(
        style.accents.primaryTint.color,
        in: RoundedRectangle(cornerRadius: pillCornerRadius, style: .continuous)
      )
      .accessibilityIdentifier("phone.liveBadge")
    }
  }
}

// MARK: - Banners & Helpers

private struct FixtureModeBanner: View {
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "doc.badge.gearshape.fill")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(style.accents.infoInk.color)
        .frame(width: 28, height: 28)
        .background(
          style.accents.infoTint.color,
          in: RoundedRectangle(cornerRadius: CGFloat(style.radii.control), style: .continuous)
        )
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text("Fixture Mode")
          .font(.caption.weight(.bold))
          .foregroundStyle(style.accents.infoInk.color)
        Text("Using local Documents/dashboard.json · iCloud & notifications skipped")
          .font(.caption2)
          .foregroundStyle(style.text.secondary.color)
          .fixedSize(horizontal: false, vertical: true)
      }

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      style.surfaces.card.color,
      in: RoundedRectangle(cornerRadius: CGFloat(style.radii.compactCard), style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: CGFloat(style.radii.compactCard), style: .continuous)
        .strokeBorder(style.accents.info.color.opacity(0.32), lineWidth: CGFloat(style.borders.emphasizedWidth))
    )
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("phone.fixtureBanner")
  }
}

private struct InlineAlertBanner: View {
  let systemImage: String
  let text: String
  let tint: Color
  let ink: Color
  let fill: Color
  let actionTitle: String
  let action: () -> Void
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: systemImage)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(ink)
        .accessibilityHidden(true)

      Text(text)
        .font(.caption.weight(.medium))
        .foregroundStyle(ink)
        .fixedSize(horizontal: false, vertical: true)

      Spacer(minLength: 4)

      Button(actionTitle, action: action)
        .font(.caption.weight(.semibold))
        .foregroundStyle(ink)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
          style.surfaces.card.color,
          in: RoundedRectangle(cornerRadius: style.badgeCornerRadius(height: 24), style: .continuous)
        )
        .buttonStyle(.plain)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      fill,
      in: RoundedRectangle(cornerRadius: CGFloat(style.radii.compactCard), style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: CGFloat(style.radii.compactCard), style: .continuous)
        .strokeBorder(tint.opacity(0.28), lineWidth: CGFloat(style.borders.width))
    )
  }
}

enum DeviceIcon {
  static func symbol(for name: String) -> String {
    let lower = name.lowercased()
    if lower.contains("mini") { return "macmini.fill" }
    if lower.contains("studio") { return "macstudio.fill" }
    if lower.contains("imac") { return "desktopcomputer" }
    if lower.contains("mac pro") { return "macpro.gen3.fill" }
    return "laptopcomputer"
  }
}

enum FreshnessFormatter {
  static func summary(updated: Date, now: Date) -> String {
    let elapsed = max(0, now.timeIntervalSince(updated))
    let clock = updated.formatted(date: .omitted, time: .shortened)
    if elapsed < 15 {
      return "Updated just now · \(clock)"
    }
    if elapsed < 60 {
      return "Updated \(Int(elapsed))s ago · \(clock)"
    }
    if elapsed < 3_600 {
      let mins = Int(elapsed / 60)
      return "Updated \(mins)m ago · \(clock)"
    }
    if elapsed < 86_400 {
      let hours = Int(elapsed / 3_600)
      return "Updated \(hours)h ago · \(clock)"
    }
    let dateStamp = updated.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    return "Updated \(dateStamp)"
  }
}

enum ShellPalette {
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

  static let indigo = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.56, green: 0.58, blue: 0.98, alpha: 1)
        : UIColor(red: 0.32, green: 0.34, blue: 0.80, alpha: 1)
    }
  )

  static let indigoInk = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.68, green: 0.70, blue: 1.00, alpha: 1)
        : UIColor(red: 0.24, green: 0.26, blue: 0.68, alpha: 1)
    }
  )

  static let indigoTint = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.56, green: 0.58, blue: 0.98, alpha: 0.20)
        : UIColor(red: 0.32, green: 0.34, blue: 0.80, alpha: 0.12)
    }
  )

  static let cardBorder = Color(
    uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.08)
        : UIColor.black.withAlphaComponent(0.05)
    }
  )
}
