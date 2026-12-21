import Darwin
import Foundation
import SwiftUI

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

  var high: Bool { (fraction ?? 0) > 0.8 }
  var percent: String {
    guard let fraction else { return "—" }
    let rounded = Int((fraction * 100).rounded())
    return high && rounded == 80 ? ">80%" : "\(rounded)%"
  }
}

struct SystemUsage {
  let cpu: UsageReading
  let memory: UsageReading
  let disk: UsageReading
  var readings: [UsageReading] { [cpu, memory, disk] }
  var warnings: String {
    readings.filter(\.high).map { "\($0.label) \($0.percent)" }.joined(separator: "  ")
  }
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

final class SystemSampler {
  private var previous = ticks()
  private var previousTime = ProcessInfo.processInfo.systemUptime
  private var lastCPU: Double?

  func sample() -> SystemUsage {
    // Opening the panel right after a timer tick should not erase the last sample.
    let now = ProcessInfo.processInfo.systemUptime
    if now - previousTime >= 0.5 {
      let current = Self.ticks()
      lastCPU = previous.flatMap { old in current?.utilization(since: old) }
      if let current { previous = current }
      previousTime = now
    }
    return SystemUsage(
      cpu: UsageReading("CPU", fraction: lastCPU, detail: "All cores"),
      memory: Self.memory(), disk: Self.disk())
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
    let pages =
      Int64(info.internal_page_count) - Int64(info.purgeable_count)
      + Int64(info.wire_count) + Int64(info.compressor_page_count)
    return UsageReading(
      "RAM", used: UInt64(max(0, pages)) * UInt64(getpagesize()),
      total: ProcessInfo.processInfo.physicalMemory)
  }

  private static func disk() -> UsageReading {
    var fs = statfs()
    guard statfs("/System/Volumes/Data", &fs) == 0, fs.f_blocks > 0, fs.f_bavail <= fs.f_blocks
    else {
      return UsageReading("SSD", fraction: nil)
    }
    let block = UInt64(fs.f_bsize)
    return UsageReading(
      "SSD", used: (fs.f_blocks - fs.f_bavail) * block, total: fs.f_blocks * block)
  }
}

struct UsagePanel: View {
  let usage: SystemUsage
  var body: some View {
    VStack(spacing: 9) {
      ForEach(usage.readings, id: \.label) { reading in
        HStack(spacing: 9) {
          Text(reading.label).fontWeight(.medium).frame(width: 34, alignment: .leading)
          ProgressView(value: reading.fraction ?? 0).progressViewStyle(.linear)
            .tint(reading.high ? .orange : .teal)
            .accessibilityLabel(reading.label)
          Text(reading.percent).fontWeight(.semibold)
            .foregroundStyle(reading.high ? Color.orange : .primary)
            .frame(width: 45, alignment: .trailing)
          Text(reading.detail).foregroundStyle(.secondary)
            .frame(width: 112, alignment: .trailing)
        }
      }
    }.font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
  }
}
