import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class RecapController: ObservableObject {
  nonisolated static let notificationID = "codemon.recap"
  private let defaults = UserDefaults.standard
  private let checkpoint = "recap.lastScheduleCheck"
  private var nextCheck = Date.distantPast
  var changed: (() -> Void)?
  @Published private(set) var running = false
  @Published private(set) var error: String?
  @Published private(set) var notice: RecapNotice?
  @Published private(set) var unread = false
  @Published var automatic: Bool {
    didSet {
      defaults.set(automatic, forKey: "recap.automatic")
      defaults.set(Date(), forKey: checkpoint)
    }
  }

  init() {
    automatic = defaults.object(forKey: "recap.automatic") as? Bool ?? true
    if let data = defaults.data(forKey: "recap.latest"),
      let saved = try? JSONDecoder().decode(RecapNotice.self, from: data),
      let url = Recap.file(saved.month), FileManager.default.fileExists(atPath: url.path)
    {
      notice = saved
      unread = defaults.string(forKey: "recap.opened") != saved.id.uuidString
    }
  }

  func check(now: Date = Date()) {
    guard automatic, !running, now >= nextCheck else { return }
    nextCheck = now.addingTimeInterval(60)
    let since =
      defaults.object(forKey: checkpoint) as? Date ?? Calendar.current.startOfDay(for: now)
    if let period = RecapPeriod.due(now: now, since: since) {
      nextCheck = now.addingTimeInterval(1800)
      generate(period: period, scheduled: true)
    } else if !Calendar.current.isDate(since, inSameDayAs: now)
      || defaults.object(forKey: checkpoint) == nil
    {
      defaults.set(now, forKey: checkpoint)
    }
  }

  func generate(period: RecapPeriod, scheduled: Bool = false) {
    guard !running, let url = Recap.file(period.key), let resources = Bundle.main.resourceURL else {
      return
    }
    running = true
    error = nil
    changed?()
    Task {
      defer {
        running = false
        changed?()
      }
      do {
        let task = Task.detached(priority: .utility) {
          let input = await Recap.collect(period: period)
          guard input.days.contains(where: { !$0.events.isEmpty }) else { return false }
          let html = try Recap.render(input, period: period, resources: resources)
          try FileManager.default.createDirectory(
            at: Recap.directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
          try Data(html.utf8).write(to: url, options: .atomic)
          return true
        }
        let generated = try await task.value
        if scheduled { defaults.set(period.through, forKey: checkpoint) }
        guard generated else {
          error = "No recorded activity for \(period.key)"
          return
        }
        let ready = RecapNotice(month: period.key, created: Date(), id: UUID())
        defaults.set(try JSONEncoder().encode(ready), forKey: "recap.latest")
        notice = ready
        unread = true
        let content = UNMutableNotificationContent()
        content.title = "Your Codemon recap is ready"
        content.body = "Open your \(period.key) recap."
        content.sound = .default
        content.userInfo = ["month": period.key]
        try? await UNUserNotificationCenter.current().add(
          UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil))
      } catch {
        self.error = "Recap failed · \(error.localizedDescription)"
      }
    }
  }

  func open(_ key: String) {
    guard let url = Recap.file(key), NSWorkspace.shared.open(url) else {
      error = "Recap missing. Generate it again."
      return
    }
    if notice?.month == key {
      unread = false
      defaults.set(notice?.id.uuidString, forKey: "recap.opened")
      changed?()
    }
  }
}

struct RecapCard: View {
  @ObservedObject var controller: RecapController
  let style: AppearanceStyle

  var body: some View {
    if let notice = controller.notice {
      let accent = style.isSystemDefault ? Color.accentColor : style.accents.primaryInk.color
      let shape = RoundedRectangle(
        cornerRadius: style.isSystemDefault ? 12 : CGFloat(style.radii.compactCard), style: .continuous)
      Button {
        controller.open(notice.month)
      } label: {
        HStack(spacing: 10) {
          Image(systemName: "gift.fill")
            .font(.title2)
            .foregroundStyle(accent)
            .accessibilityHidden(true)
          Text(notice.cardTitle)
            .font(.system(.headline, design: style.typography.titleDesign.swiftUI))
            .foregroundStyle(style.isSystemDefault ? Color.primary : style.text.primary.color)
          Spacer(minLength: 4)
          if controller.unread {
            Text("New")
              .font(.caption.bold())
              .foregroundStyle(accent)
              .padding(.horizontal, 7).padding(.vertical, 3)
              .background(style.isSystemDefault ? accent.opacity(0.12) : style.accents.primaryTint.color, in: Capsule())
          }
          Image(systemName: "arrow.up.right").foregroundStyle(accent).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(style.isSystemDefault ? accent.opacity(0.06) : style.surfaces.card.color, in: shape)
        .overlay {
          shape.strokeBorder(style.isSystemDefault ? accent.opacity(0.3) : style.borders.subtle.color,
            lineWidth: style.isSystemDefault ? 1 : CGFloat(style.borders.width))
        }
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("mac.openRecap")
      .help("Open your monthly recap")
    }
  }
}

extension RecapNotice {
  var cardTitle: String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM"
    guard let date = formatter.date(from: month) else { return "Monthly recap" }
    formatter.dateFormat = "MMMM yyyy"
    return formatter.string(from: date) + " recap"
  }
}

struct RecapMenu: View {
  @ObservedObject var controller: RecapController
  var body: some View {
    Menu {
      if let notice = controller.notice {
        Button("Open recap · \(notice.month)") { controller.open(notice.month) }
        Button("Show all recaps") { NSWorkspace.shared.open(Recap.directory) }
        Divider()
      }
      if let error = controller.error { Text(error) }
      Button(controller.running ? "Generating recap…" : "Generate this month") {
        let now = Date()
        controller.generate(period: RecapPeriod(month: now, now: now))
      }.disabled(controller.running)
      Button("Generate previous month") {
        let now = Date()
        let month = RecapPeriod(month: now, now: now).previous
        controller.generate(period: RecapPeriod(month: month, now: now))
      }.disabled(controller.running)
      Toggle("Auto-generate at 8 PM on the last day", isOn: $controller.automatic)
    } label: {
      Image(systemName: controller.running ? "hourglass" : controller.unread ? "gift.fill" : "gift")
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help(controller.error ?? "Monthly recaps")
    .accessibilityLabel("Monthly recaps")
  }
}
