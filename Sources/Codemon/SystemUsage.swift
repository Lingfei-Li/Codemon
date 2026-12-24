import AppKit
import Darwin
import Foundation
import SwiftUI

struct WarningThresholds: Equatable {
  static let standard = 90
  static let range = 1...100
  private static let key = "resourceWarningPercent"
  var cpu = standard
  var ram = standard
  var ssd = standard

  static func load(from defaults: UserDefaults) -> Self {
    let values = defaults.dictionary(forKey: key)
    func percent(_ key: String) -> Int {
      guard let value = values?[key] as? Int, range.contains(value) else { return standard }
      return value
    }
    return Self(cpu: percent("cpu"), ram: percent("ram"), ssd: percent("ssd"))
  }

  func save(to defaults: UserDefaults) {
    defaults.set(["cpu": cpu, "ram": ram, "ssd": ssd], forKey: Self.key)
  }
}

struct UsageReading {
  let label: String
  let fraction: Double?
  let detail: String

  init(_ label: String, fraction: Double?, detail: String = "") {
    self.label = label
    self.fraction = fraction.map { min(1, max(0, $0)) }
    self.detail = detail
  }

  init(_ label: String, used: UInt64, total: UInt64) {
    let gb = label == "RAM" ? 1_073_741_824.0 : 1_000_000_000.0
    let detail =
      String(format: "%.1f / %.1f", Double(used) / gb, Double(total) / gb)
      + (label == "RAM" ? " GiB" : " GB")
    self.init(label, fraction: total > 0 ? Double(used) / Double(total) : nil, detail: detail)
  }

  var threshold = WarningThresholds.standard
  var high: Bool { (fraction ?? 0) > Double(threshold) / 100 }
  var warningColor: NSColor? {
    guard high else { return nil }
    return fraction == 1 ? .systemRed : .systemOrange
  }
  var percent: String {
    guard let fraction else { return "—" }
    let rounded = Int((fraction * 100).rounded())
    if rounded == 100 && fraction < 1 { return ">99%" }
    return high && rounded == threshold ? ">\(threshold)%" : "\(rounded)%"
  }
}

struct SystemUsage {
  var cpu: UsageReading
  var memory: UsageReading
  var disk: UsageReading
  var network: NetworkRates? = nil

  func applying(_ thresholds: WarningThresholds) -> Self {
    var result = self
    result.cpu.threshold = thresholds.cpu
    result.memory.threshold = thresholds.ram
    result.disk.threshold = thresholds.ssd
    return result
  }

  var readings: [UsageReading] { [cpu, memory, disk] }
  var attributedWarnings: NSAttributedString {
    let result = NSMutableAttributedString(string: "")
    for reading in readings {
      guard let color = reading.warningColor else { continue }
      result.append(
        NSAttributedString(
          string: "  \(reading.label) \(reading.percent)",
          attributes: [.foregroundColor: color]))
    }
    return result
  }
  var menuSuffix: String { attributedWarnings.string }
  var warnings: String { menuSuffix.trimmingCharacters(in: .whitespaces) }
}

struct CPUTicks {
  let user, system, idle, nice: UInt32

  func utilization(since previous: CPUTicks) -> Double? {
    // Mach exports wrapping 32-bit counters.
    let busy =
      Double(user &- previous.user) + Double(system &- previous.system)
      + Double(nice &- previous.nice)
    let total = busy + Double(idle &- previous.idle)
    return total > 0 ? busy / total : nil
  }
}

extension UsageReading {
  static func storage(total: UInt64, volumeUsed: UInt64, free: UInt64, available: UInt64)
    -> UsageReading
  {
    let reclaimable = max(free, available) - free
    let used = volumeUsed - min(volumeUsed, reclaimable)
    return UsageReading("SSD", used: used, total: total)
  }
}

struct NetworkRates {
  let download: Double
  let upload: Double

  static func format(_ bytes: Double) -> String {
    let units = ["B/s", "KB/s", "MB/s", "GB/s"]
    var value = max(0, bytes)
    var unit = 0
    while value >= 1000 && unit < units.count - 1 {
      value /= 1000
      unit += 1
    }
    return String(format: value < 10 && unit > 0 ? "%.1f %@" : "%.0f %@", value, units[unit])
  }
}

final class SystemSampler {
  private var previous = ticks()
  private var previousTime = ProcessInfo.processInfo.systemUptime
  private var lastCPU: Double?
  private var previousNetwork: [String: (UInt64, UInt64)]?
  private var previousNetworkTime: TimeInterval?
  private var lastNetwork: NetworkRates?

  func sample() -> SystemUsage {
    // Opening the panel right after a timer tick should not erase the last sample.
    let now = ProcessInfo.processInfo.systemUptime
    if now - previousTime >= 0.5 {
      let current = Self.ticks()
      lastCPU = previous.flatMap { old in current?.utilization(since: old) }
      if let current { previous = current }
      previousTime = now
      if let counters = Self.networkCounters() {
        if let previousNetwork, let previousNetworkTime {
          let elapsed = now - previousNetworkTime
          var received: UInt64 = 0
          var sent: UInt64 = 0
          for (name, current) in counters {
            guard let old = previousNetwork[name], current.0 >= old.0, current.1 >= old.1 else { continue }
            received += current.0 - old.0
            sent += current.1 - old.1
          }
          if elapsed > 0 { lastNetwork = NetworkRates(download: Double(received) / elapsed, upload: Double(sent) / elapsed) }
        }
        previousNetwork = counters
        previousNetworkTime = now
      } else {
        previousNetwork = nil
        previousNetworkTime = nil
        lastNetwork = nil
      }
    }
    return SystemUsage(
      cpu: UsageReading("CPU", fraction: lastCPU, detail: "All cores"),
      memory: Self.memory(), disk: Self.disk(), network: lastNetwork)
  }

  private static func networkCounters() -> [String: (UInt64, UInt64)]? {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0 else { return nil }
    defer { freeifaddrs(head) }
    var result: [String: (UInt64, UInt64)] = [:]
    var cursor = head
    while let entry = cursor {
      let item = entry.pointee
      if let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
        item.ifa_flags & UInt32(IFF_UP) != 0, item.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
        let data = item.ifa_data {
        let stats = data.assumingMemoryBound(to: if_data.self).pointee
        result[String(cString: item.ifa_name)] = (UInt64(stats.ifi_ibytes), UInt64(stats.ifi_obytes))
      }
      cursor = item.ifa_next
    }
    return result
  }

  private static func ticks() -> CPUTicks? {
    var info = host_cpu_load_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    let status = withUnsafeMutablePointer(to: &info) { ptr in
      ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    guard status == KERN_SUCCESS else { return nil }
    let t = info.cpu_ticks
    return CPUTicks(user: t.0, system: t.1, idle: t.2, nice: t.3)
  }

  private static func memory() -> UsageReading {
    var info = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    let status = withUnsafeMutablePointer(to: &info) { ptr in
      ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    guard status == KERN_SUCCESS else { return UsageReading("RAM", fraction: nil) }
    let page = UInt64(getpagesize())
    let appPages = max(info.internal_page_count, info.purgeable_count) - info.purgeable_count
    let usedPages = UInt64(appPages) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
    let total = ProcessInfo.processInfo.physicalMemory
    return UsageReading("RAM", used: min(total, usedPages * page), total: total)
  }

  private static func disk() -> UsageReading {
    let path = "/System/Volumes/Data"
    let url = URL(fileURLWithPath: path)
    // APFS shares free space across volumes. ATTR_VOL_SPACEUSED isolates Data allocations.
    var attrs = attrlist()
    attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    attrs.volattr = ATTR_VOL_INFO | UInt32(ATTR_VOL_SPACEUSED)
    var bytes = [UInt8](repeating: 0, count: 12)
    guard getattrlist(path, &attrs, &bytes, 12, 0) == 0,
      bytes.withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }) == 12,
      let values = try? url.resourceValues(forKeys: [
        .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey,
      ]),
      let total = values.volumeTotalCapacity, total > 0,
      let free = values.volumeAvailableCapacity, free >= 0,
      let available = values.volumeAvailableCapacityForImportantUsage, available >= 0
    else { return UsageReading("SSD", fraction: nil) }
    let used = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    return .storage(
      total: UInt64(total), volumeUsed: used, free: UInt64(free), available: UInt64(available))
  }
}

struct UsagePanel: View {
  let usage: SystemUsage
  @Environment(\.appearanceStyle) private var style

  private func warningFill(for reading: UsageReading) -> Color? {
    guard reading.high else { return nil }
    if style.isSystemDefault {
      return reading.warningColor.map { Color(nsColor: $0) }
    }
    return reading.fraction == 1 ? style.accents.danger.color : style.accents.warning.color
  }

  private func warningInk(for reading: UsageReading) -> Color? {
    guard reading.high else { return nil }
    if style.isSystemDefault {
      return reading.warningColor.map { Color(nsColor: $0) }
    }
    return reading.fraction == 1 ? style.accents.dangerInk.color : style.accents.warningInk.color
  }

  var body: some View {
    VStack(spacing: style.elevation == .crisp ? 7 : 9) {
      ForEach(usage.readings, id: \.label) { reading in
        let barWarning = warningFill(for: reading)
        let textWarning = warningInk(for: reading)
        HStack(spacing: 9) {
          Text(reading.label)
            .fontWeight(style.typography.rowTitleWeight.swiftUI)
            .foregroundStyle(textWarning ?? (style.isSystemDefault ? .primary : style.text.primary.color))
            .frame(width: 34, alignment: .leading)
          if style.isSystemDefault {
            ProgressView(value: reading.fraction ?? 0).progressViewStyle(.linear)
              .tint(barWarning ?? .teal)
              .accessibilityLabel(reading.label)
          } else {
            let fraction = min(max(reading.fraction ?? 0, 0), 1)
            let barCorner = min(CGFloat(style.radii.bar), 4)
            GeometryReader { proxy in
              let fillWidth = fraction > 0 ? max(4, proxy.size.width * fraction) : 0
              ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: barCorner, style: .continuous)
                  .fill(style.surfaces.barTrack.color)
                RoundedRectangle(cornerRadius: barCorner, style: .continuous)
                  .fill(barWarning ?? style.accents.primary.color)
                  .frame(width: min(proxy.size.width, fillWidth))
              }
            }
            .frame(height: style.elevation == .crisp || style.elevation == .flat ? 5 : 6)
            .accessibilityLabel(reading.label)
            .accessibilityValue(reading.percent)
          }
          Text(reading.percent)
            .fontWeight(.semibold)
            .foregroundStyle(textWarning ?? (style.isSystemDefault ? .primary : style.text.primary.color))
            .frame(width: 45, alignment: .trailing)
          Text(reading.detail)
            .foregroundStyle(textWarning ?? (style.isSystemDefault ? .secondary : style.text.secondary.color))
            .frame(width: 112, alignment: .trailing)
        }
      }
    }
    .font(.system(.footnote, design: style.typography.numericDesign.swiftUI))
    .monospacedDigit()
    .lineLimit(1)
    .minimumScaleFactor(0.85)
  }
}
