import AppKit
import XCTest

@testable import Codemon

final class SystemUsageTests: XCTestCase {
  func testMenuTitleKeepsCompleteBadgesToTheRightOfTheNotch() {
    let area = CGRect(x: 798, y: 904, width: 642, height: 28)
    let counts = " 3  ● 2"
    let warnings = counts + "  RAM 90%"
    let full = NSAttributedString(string: warnings + "  ↑ 124 KB/s  ↓ 300 KB/s",
      attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)])
    let ends = [counts.utf16.count, warnings.utf16.count]
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: 1083, safeArea: area, ends: ends).string, warnings)
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: 1037, safeArea: area, ends: ends).string, warnings)
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: 900, safeArea: area, ends: ends).string, counts)
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: 840, safeArea: area, ends: ends).string, "")
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: nil, safeArea: area, ends: ends).string, warnings)
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: 1400, safeArea: area, ends: ends), full)
    XCTAssertEqual(full.fittingMenuTitle(rightEdge: 900, safeArea: nil, ends: ends), full)
  }

  func testPopoverDefersMenuWidthChangesUntilClose() {
    func title(_ count: Int, badgeWidth: CGFloat? = nil) -> NSAttributedString {
      let text = NSMutableAttributedString(string: " \(count)  ○ 0")
      if let badgeWidth {
        let badge = NSTextAttachment()
        badge.bounds = NSRect(x: 0, y: -5, width: badgeWidth, height: 22)
        badge.image = NSImage(size: badge.bounds.size)
        text.append(NSAttributedString(attachment: badge))
      }
      text.addAttribute(.font, value: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                        range: NSRange(location: 0, length: text.length))
      return text
    }
    let plain = title(1)
    let badge = title(1, badgeWidth: 32)
    XCTAssertTrue(title(2).canReplaceMenuTitle(plain, popoverShown: true))
    XCTAssertFalse(title(10).canReplaceMenuTitle(plain, popoverShown: true))
    XCTAssertFalse(badge.canReplaceMenuTitle(plain, popoverShown: true))
    XCTAssertFalse(plain.canReplaceMenuTitle(badge, popoverShown: true))
    XCTAssertFalse(title(1, badgeWidth: 68).canReplaceMenuTitle(badge, popoverShown: true))
    XCTAssertTrue(title(2, badgeWidth: 32).canReplaceMenuTitle(badge, popoverShown: true))
    XCTAssertTrue(badge.canReplaceMenuTitle(plain, popoverShown: false))
  }

  private func warnings(_ cpu: Double?, _ ram: Double?, _ ssd: Double?) -> String {
    SystemUsage(
      cpu: UsageReading("CPU", fraction: cpu), memory: UsageReading("RAM", fraction: ram),
      disk: UsageReading("SSD", fraction: ssd)
    ).warnings
  }

  func testThresholdAndUnavailableValues() {
    XCTAssertEqual(warnings(nil, 0.9, 0.899), "")
    XCTAssertEqual(warnings(0.9001, 0.9, nil), "CPU >90%")
  }

  func testCustomLimitsApplyImmediatelyToSameSample() {
    let usage = SystemUsage(
      cpu: UsageReading("CPU", fraction: 0.75001),
      memory: UsageReading("RAM", fraction: 0.95),
      disk: UsageReading("SSD", fraction: 1))
    let custom = usage.applying(WarningThresholds(cpu: 75, ram: 95, ssd: 100))
    XCTAssertEqual(custom.menuSuffix, "  CPU >75%")
    XCTAssertEqual(custom.cpu.warningColor, .systemOrange)
    XCTAssertNil(custom.memory.warningColor)
    XCTAssertNil(custom.disk.warningColor)
    XCTAssertEqual(custom.disk.percent, "100%")
    let reset = custom.applying(WarningThresholds())
    XCTAssertEqual(reset.warnings, "RAM 95%  SSD 100%")
    XCTAssertEqual(reset.disk.warningColor, .systemRed)
    XCTAssertEqual(reset.warnings, usage.warnings)
  }

  func testThresholdsPersistAndReset() throws {
    let name = "CodemonThresholdTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    XCTAssertEqual(WarningThresholds.load(from: defaults), WarningThresholds())
    let custom = WarningThresholds(cpu: 1, ram: 84, ssd: 100)
    custom.save(to: defaults)
    XCTAssertEqual(WarningThresholds.load(from: defaults), custom)
    WarningThresholds(cpu: 0, ram: 82, ssd: 101).save(to: defaults)
    XCTAssertEqual(WarningThresholds.load(from: defaults), WarningThresholds(ram: 82))
    WarningThresholds().save(to: defaults)
    XCTAssertEqual(WarningThresholds.load(from: defaults), WarningThresholds())
  }

  func testMCPSettingsValidateAndPreserveOtherThresholds() throws {
    let name = "CodemonMCPTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    XCTAssertNil(SettingsMCP.update(["cpuWarningPercent": 75, "ramWarningPercent": 80], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertEqual(WarningThresholds.load(from: defaults), WarningThresholds(cpu: 75, ram: 80))
    XCTAssertNil(SettingsMCP.update(["ssdWarningPercent": 95], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertEqual(WarningThresholds.load(from: defaults), WarningThresholds(cpu: 75, ram: 80, ssd: 95))
    XCTAssertNotNil(SettingsMCP.update(["cpuWarningPercent": 0, "reminders": false], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertNil(defaults.object(forKey: "reminders"))
    XCTAssertNotNil(SettingsMCP.update(["ramWarningPercent": 75.5], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertNotNil(SettingsMCP.update(["cpuWarningPercent": true], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertNotNil(SettingsMCP.update(["icloudSync": true], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertNil(SettingsMCP.update(["icloudSync": true], defaults: defaults, syncAvailable: true, notify: false))
    XCTAssertEqual(SettingsMCP.settings(defaults)["cpuWarningPercent"] as? Int, 75)
    XCTAssertEqual(SettingsMCP.settings(defaults)["contextWarningPercent"] as? Int, 80)
    XCTAssertNil(SettingsMCP.update(["contextWarningPercent": 65], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertEqual(ContextAlarm.threshold(defaults), 65)
    XCTAssertNotNil(SettingsMCP.update(["contextWarningPercent": 101], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertTrue(defaults.bool(forKey: "icloudSync"))
  }

  func testNetworkSettingAndRateFormatting() throws {
    let name = "CodemonNetworkTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    XCTAssertEqual(SettingsMCP.settings(defaults)["networkMonitoring"] as? Bool, false)
    XCTAssertNil(SettingsMCP.update(["networkMonitoring": true], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertEqual(SettingsMCP.settings(defaults)["networkMonitoring"] as? Bool, true)
    XCTAssertNotNil(SettingsMCP.update(["networkMonitoring": 1], defaults: defaults, syncAvailable: false, notify: false))
    XCTAssertTrue(defaults.bool(forKey: "networkMonitoring"))
    XCTAssertEqual(NetworkRates.format(0), "0 B/s")
    XCTAssertEqual(NetworkRates.format(1_500), "1.5 KB/s")
    XCTAssertEqual(NetworkRates.format(12_000_000), "12 MB/s")
  }

  func testIndependentWarnings() {
    XCTAssertEqual(warnings(0.92, 0.91, 0.93), "CPU 92%  RAM 91%  SSD 93%")
    XCTAssertEqual(warnings(0.9, 0.91, 0.93), "RAM 91%  SSD 93%")
    XCTAssertEqual(warnings(0.1, 0.2, 0.93), "SSD 93%")
    XCTAssertEqual(warnings(0.1, 0.2, 0.9), "")
  }

  func testCPUDeltas() {
    let start = CPUTicks(user: .max, system: 10, idle: 15, nice: 0)
    let end = CPUTicks(user: 1, system: 11, idle: 21, nice: 1)
    XCTAssertEqual(end.utilization(since: start), 0.4)
    XCTAssertNil(end.utilization(since: end))
  }

  func testDataVolumeExcludesPurgeableStorage() {
    let disk = UsageReading.storage(total: 4943, volumeUsed: 3762, free: 848, available: 1347)
    XCTAssertEqual(disk.percent, "66%")
    XCTAssertFalse(disk.high)
    XCTAssertEqual(
      UsageReading.storage(total: 100, volumeUsed: 90, free: 10, available: 9).percent, "90%")
    XCTAssertEqual(
      UsageReading.storage(total: 100, volumeUsed: 1, free: 90, available: 95).percent, "0%")
  }
  func testRawRAM() {
    let gib: UInt64 = 1 << 30
    let memory = UsageReading("RAM", used: 23 * gib, total: 32 * gib)
    XCTAssertEqual(memory.percent, "72%")
    XCTAssertEqual(memory.detail, "23.0 / 32.0 GiB")
  }

  func testMenuSuffixOnlyAboveThreshold() {
    let cpu = UsageReading("CPU", fraction: 0.90)
    let disk = UsageReading("SSD", fraction: 0.89)
    let normal = SystemUsage(cpu: cpu, memory: UsageReading("RAM", fraction: 0.90), disk: disk)
    let high = SystemUsage(cpu: cpu, memory: UsageReading("RAM", fraction: 0.95), disk: disk)
    XCTAssertEqual(normal.menuSuffix, "")
    XCTAssertEqual(high.menuSuffix, "  RAM 95%")
  }

  func testMenuColorsAreIndependentAndRequireFullUsageForRed() {
    let usage = SystemUsage(
      cpu: UsageReading("CPU", fraction: 0.9999),
      memory: UsageReading("RAM", fraction: 1), disk: UsageReading("SSD", fraction: 0.9))
    let text = usage.attributedWarnings
    XCTAssertEqual(text.string, "  CPU >99%  RAM 100%")
    for (label, color) in [("CPU >99%", NSColor.systemOrange), ("RAM 100%", NSColor.systemRed)] {
      let range = (text.string as NSString).range(of: label)
      guard range.location != NSNotFound else { return XCTFail("Missing warning") }
      for i in range.location..<NSMaxRange(range) {
        XCTAssertEqual(
          text.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor, color)
      }
    }
    XCTAssertNil(usage.disk.warningColor)
    XCTAssertEqual(UsageReading("SSD", fraction: 0.9001).warningColor, .systemOrange)
  }
}
