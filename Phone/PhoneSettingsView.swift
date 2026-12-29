import SwiftUI
import UIKit
import UserNotifications

struct PhoneSettingsView: View {
  @ObservedObject var controller: PhoneController
  @Binding var appearanceID: String
  @Binding var darkMode: AppearanceColorScheme
  let reopenRecap: (RecapSelection) -> Void
  @Environment(\.appearanceStyle) private var style
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  var body: some View {
    NavigationStack {
      Form {
        if let notice = controller.selectedReport?.recap, let file = notice.latestFile {
          Section("Monthly recaps") {
            Button {
              reopenRecap(RecapSelection(file: file, history: notice.files ?? [file]))
            } label: {
              Label(file.cardTitle, systemImage: "gift")
            }
            .accessibilityIdentifier("phone.reopenRecap")
            .task(id: file.id) { await controller.prepareRecap(file) }
          }
          .listRowBackground(rowBackground)
        }
        appearanceSection
          .listRowBackground(rowBackground)
          .listRowSeparatorTint(rowSeparator)
        notificationsSection
          .listRowBackground(rowBackground)
          .listRowSeparatorTint(rowSeparator)
        syncSection
          .listRowBackground(rowBackground)
          .listRowSeparatorTint(rowSeparator)
        if !controller.isFixtureMode, let report = controller.selectedReport {
          Section {
            NavigationLink {
              QuickReplyView(controller: controller, deviceID: report.id, activity: nil)
                .id(report.id)
            } label: {
              Label("Chat", systemImage: "arrowshape.turn.up.left")
            }
            .accessibilityIdentifier("settings.quickReply")
          } footer: {
            Text("Manage pairing and recent replies for \(report.name).")
          }
          .listRowBackground(rowBackground)
        }
        Section {
          NavigationLink("Developer") {
            developerView
          }
          .accessibilityIdentifier("settings.developerButton")
        }
        aboutSection
          .listRowBackground(rowBackground)
          .listRowSeparatorTint(rowSeparator)
      }
      .scrollContentBackground(style.isSystemDefault ? .automatic : .hidden)
      .background {
        if !style.isSystemDefault {
          AppearanceCanvasBackground(style: style)
            .ignoresSafeArea()
        }
      }
      .foregroundStyle(style.isSystemDefault ? Color(uiColor: .label) : style.text.primary.color)
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .fontWeight(style.typography.headingWeight.swiftUI)
            .accessibilityIdentifier("settings.doneButton")
        }
      }
    }
    .preferredColorScheme(style.effectiveColorScheme(darkMode: darkMode).preferredColorScheme)
    .task {
      await controller.refreshNotificationStatus()
    }
  }

  private var rowBackground: Color? {
    style.isSystemDefault ? nil : style.surfaces.card.color
  }

  private var rowSeparator: Color? {
    style.isSystemDefault ? nil : style.borders.divider.color
  }

  private func sectionHeader(_ title: String) -> some View {
    Text(style.headingText(title))
      .font(
        .system(
          .footnote,
          design: style.typography.titleDesign.swiftUI,
          weight: style.typography.headingWeight.swiftUI
        )
      )
      .tracking(style.typography.headingTracking)
      .foregroundStyle(style.isSystemDefault ? Color(uiColor: .secondaryLabel) : style.text.secondary.color)
  }

  private var appearanceSection: some View {
    Section {
      if style.colorScheme == .system {
        AppearanceDarkModePicker(selection: $darkMode)
      }
      ForEach(AppearanceCatalog.all) { option in
        AppearanceStyleOptionRow(
          candidate: option,
          activeStyle: style,
          isSelected: option.id == style.id,
          compact: false
        ) {
          appearanceID = option.id
        }
      }
    } header: {
      sectionHeader("Appearance")
        .accessibilityIdentifier("settings.appearanceSection")
    }
  }

  private var notificationsSection: some View {
    Section {
      Toggle("Live Activity", isOn: Binding(
        get: { controller.liveActivityEnabled },
        set: { controller.setLiveActivityEnabled($0) }
      ))
      .accessibilityIdentifier("settings.liveActivityToggle")
      if controller.isFixtureMode {
        Label {
          VStack(alignment: .leading, spacing: 2) {
            Text("Disabled in Fixture Mode")
              .font(.subheadline.weight(.medium))
            Text("Notification requests, push registration, and iCloud subscriptions are skipped.")
              .font(.caption)
              .foregroundStyle(style.text.secondary.color)
          }
        } icon: {
          Image(systemName: "bell.slash")
            .foregroundStyle(style.accents.infoInk.color)
        }
      } else {
        Toggle(
          "Notify on new replies",
          isOn: Binding(
            get: { controller.newReplyAlertsEnabled },
            set: { controller.setNewReplyAlerts($0) }
          )
        )
        .accessibilityIdentifier("settings.newAlertsToggle")

        Toggle(
          "Remind after 5 minutes unread",
          isOn: Binding(
            get: { controller.remindersEnabled },
            set: { controller.setReminders($0) }
          )
        )
        .accessibilityIdentifier("settings.remindersToggle")

        Toggle("Notify on context window warnings", isOn: Binding(
          get: { controller.contextAlertsEnabled },
          set: { controller.setContextAlerts($0) }
        ))

        Toggle("Notify when a Mac recap is ready", isOn: Binding(
          get: { controller.recapAlertsEnabled },
          set: { controller.setRecapAlerts($0) }
        ))
        LabeledContent("Permission", value: permissionLabel)

        if controller.notificationStatus == .denied
          && (controller.newReplyAlertsEnabled || controller.remindersEnabled || controller.contextAlertsEnabled || controller.recapAlertsEnabled)
        {
          Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              openURL(url)
            }
          } label: {
            Label("Allow Notifications in iOS Settings", systemImage: "arrow.up.forward.app")
          }
          .foregroundStyle(style.accents.warningInk.color)
        }
      }
    } header: {
      sectionHeader("Notifications")
    } footer: {
      if !controller.isFixtureMode {
        Text(
          "Notifications require an iOS refresh. Regular alerts wait until the Mac has been idle for five minutes. With new reply alerts on, Chat can notify you as soon as a result arrives while Codemon is in the background. Live Activities show running sessions and unread replies on the Lock Screen and Dynamic Island."
        )
        .foregroundStyle(style.isSystemDefault ? Color(uiColor: .secondaryLabel) : style.text.secondary.color)
      }
    }
  }

  private var syncSection: some View {
    Section {
      LabeledContent("Source", value: controller.isFixtureMode ? "Local Fixture" : "Private iCloud")
      LabeledContent("iCloud Status", value: controller.accountStatus.displayName)
      if !controller.isFixtureMode {
        LabeledContent("Silent Sync", value: controller.subscriptionActive ? "Subscribed" : "Pending")
      }
      LabeledContent("Synced Macs", value: "\(controller.sortedDevices.count)")
      if let lastFetched = controller.lastFetchedAt {
        LabeledContent("Last Checked") {
          Text(lastFetched, format: .dateTime.hour().minute().second())
            .monospacedDigit()
            .foregroundStyle(style.text.secondary.color)
        }
      }
      Button {
        Task { await controller.refresh(reason: .manual) }
      } label: {
        HStack {
          Text("Refresh Now")
            .foregroundStyle(style.accents.primaryInk.color)
          Spacer()
          if controller.isRefreshing {
            ProgressView()
              .controlSize(.small)
          }
        }
      }
      .disabled(controller.isRefreshing)
    } header: {
      sectionHeader("Sync Status")
    } footer: {
      Group {
        if controller.isFixtureMode {
          Text("Launched with -CodemonFixture using Documents/dashboard.json.")
        } else {
          Text(
            "Signing out or switching Apple Accounts automatically clears cached Mac reports, notifications and saved Chat pairings on this iPhone."
          )
        }
      }
      .foregroundStyle(style.isSystemDefault ? Color(uiColor: .secondaryLabel) : style.text.secondary.color)
    }
  }

  private var aboutSection: some View {
    Section {
      Text(
        "Codemon syncs session status, unread reply markers, Mac resource usage, agent limits, context window warnings, and whether the Mac is idle through your private iCloud database. Marking a reply read sends an exact acknowledgement back to your Mac. Chat separately encrypts Codex previews, prompts and responses before syncing them. Your Mac sends follow-ups to Codex."
      )
      .font(.footnote)
      .foregroundStyle(style.text.secondary.color)
      if let url = URL(string: "https://codemon.io/privacy/") {
        Link("Privacy Policy", destination: url)
          .foregroundStyle(style.accents.primaryInk.color)
      }
      if let url = URL(string: "https://codemon.io/support/") {
        Link("Support", destination: url)
          .foregroundStyle(style.accents.primaryInk.color)
      }
    } header: {
      sectionHeader("Privacy")
    }
  }

  private var developerView: some View {
    Form {
      Section("Sync diagnostics") {
        LabeledContent("Container", value: PhoneController.cloudKitContainerID)
        LabeledContent("Account", value: controller.accountStatus.displayName)
        LabeledContent("Refresh", value: controller.isRefreshing ? "In progress" : "Idle")
        LabeledContent("Last successful fetch") {
          if let date = controller.lastFetchedAt {
            Text(date.formatted(date: .abbreviated, time: .standard))
          } else {
            Text("None this launch")
          }
        }
        LabeledContent("Issue", value: controller.syncIssue?.message ?? "None")
        LabeledContent("Selected device ID", value: controller.selectedDeviceID ?? "None")
        Button("Refresh Now") {
          Task { await controller.refresh(reason: .manual) }
        }
        .disabled(controller.isRefreshing)
      }
      Section("Mac reports") {
        if controller.sortedDevices.isEmpty {
          Text("No reports")
        }
        ForEach(controller.sortedDevices) { report in
          VStack(alignment: .leading, spacing: 4) {
            Text(report.name).font(.headline)
            Text("ID: \(report.id)").textSelection(.enabled)
            Text("Updated: \(report.updated.formatted(date: .abbreviated, time: .standard))")
            Text(report.stale ? "Stale" : "Current")
          }
          .font(.caption)
        }
      }
    }
    .navigationTitle("Developer")
  }

  private var permissionLabel: String {
    switch controller.notificationStatus {
    case .authorized: return "Allowed"
    case .provisional: return "Provisional"
    case .ephemeral: return "Ephemeral"
    case .denied: return "Denied"
    case .notDetermined: return "Not Requested"
    @unknown default: return "Unknown"
    }
  }
}
