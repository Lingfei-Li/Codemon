import SwiftUI
import UIKit
import UserNotifications

struct PhoneSettingsView: View {
  @ObservedObject var controller: PhoneController
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  var body: some View {
    NavigationStack {
      Form {
        notificationsSection
        syncSection
        aboutSection
      }
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .tint(ShellPalette.teal)
    .task {
      await controller.refreshNotificationStatus()
    }
  }

  private var notificationsSection: some View {
    Section {
      if controller.isFixtureMode {
        Label {
          VStack(alignment: .leading, spacing: 2) {
            Text("Disabled in Fixture Mode")
              .font(.subheadline.weight(.medium))
            Text("Notification requests, push registration, and iCloud subscriptions are skipped.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        } icon: {
          Image(systemName: "bell.slash")
            .foregroundStyle(ShellPalette.indigoInk)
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

        LabeledContent("Permission", value: permissionLabel)

        if controller.notificationStatus == .denied
          && (controller.newReplyAlertsEnabled || controller.remindersEnabled)
        {
          Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              openURL(url)
            }
          } label: {
            Label("Allow Notifications in iOS Settings", systemImage: "arrow.up.forward.app")
          }
          .foregroundStyle(ShellPalette.orangeInk)
        }
      }
    } header: {
      Text("Notifications")
    } footer: {
      if !controller.isFixtureMode {
        Text(
          "Notifications are optional and driven by silent iCloud updates. All coding agents and Macs share one updating notification banner — never stacked alerts. Five-minute reminders are scheduled when unread replies arrive and cancel automatically when read."
        )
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
            .foregroundStyle(.secondary)
        }
      }
      Button {
        Task { await controller.refresh(reason: .manual) }
      } label: {
        HStack {
          Text("Refresh Now")
          Spacer()
          if controller.isRefreshing {
            ProgressView()
              .controlSize(.small)
          }
        }
      }
      .disabled(controller.isRefreshing)
    } header: {
      Text("Sync Status")
    } footer: {
      if controller.isFixtureMode {
        Text("Launched with -CodemonFixture using Documents/dashboard.json.")
      } else {
        Text(
          "Signing out or switching Apple Accounts automatically clears cached Mac reports and notifications on this iPhone."
        )
      }
    }
  }

  private var aboutSection: some View {
    Section("Privacy") {
      Text(
        "Codemon syncs only session status, unread reply markers, and Mac resource usage through your private iCloud database. Marking a reply read sends an exact acknowledgement back to your Mac. No third-party servers or credentials are used."
      )
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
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
