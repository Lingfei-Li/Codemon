import CloudKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct CodemonPhoneApp: App {
  @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
  @StateObject private var controller = PhoneController.shared
  @AppStorage(AppearanceStorage.key) private var appearanceID = AppearanceStorage.defaultID
  @AppStorage(AppearanceStorage.darkModeKey) private var darkMode = AppearanceColorScheme.system
  @Environment(\.scenePhase) private var scenePhase

  private var style: AppearanceStyle {
    AppearanceCatalog.style(for: appearanceID)
  }

  var body: some Scene {
    WindowGroup {
      PhoneRootView(controller: controller, appearanceID: $appearanceID, darkMode: $darkMode)
        .environment(\.appearanceStyle, style)
        .tint(style.accents.primary.color)
        .preferredColorScheme(style.effectiveColorScheme(darkMode: darkMode).preferredColorScheme)
        .task(id: scenePhase) {
          guard scenePhase == .active else { return }
          await controller.refresh(reason: .foreground)
          while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { break }
            await controller.refresh(reason: .periodic)
          }
        }
    }
  }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    if !PhoneLaunchMode.isFixture {
      UNUserNotificationCenter.current().delegate = self
    }
    return true
  }

  func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard !PhoneLaunchMode.isFixture else {
      completionHandler(.noData)
      return
    }
    Task { @MainActor in
      let result = await PhoneController.shared.handleRemoteNotification()
      completionHandler(result)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let passive = notification.request.content.interruptionLevel == .passive
    completionHandler(passive ? [.list] : [.banner, .sound, .list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let deviceID = response.notification.request.content.userInfo["deviceID"] as? String
    let recapID = (response.notification.request.content.userInfo["recapID"] as? String).flatMap(UUID.init(uuidString:))
    Task { @MainActor in
      PhoneController.shared.handleNotificationTap(deviceID: deviceID, recapID: recapID)
      completionHandler()
    }
  }
}
