import XCTest

@testable import Codemon

final class SystemUsageTests: XCTestCase {
  private func warnings(_ cpu: Double?, _ ram: Double?, _ ssd: Double?) -> String {
    SystemUsage(
      cpu: UsageReading("CPU", fraction: cpu), memory: UsageReading("RAM", fraction: ram),
      disk: UsageReading("SSD", fraction: ssd)
    ).warnings
  }

  func testThresholdAndUnavailableValues() {
    XCTAssertEqual(warnings(nil, 0.8, 0.799), "")
    XCTAssertEqual(warnings(0.8001, 0.8, nil), "CPU >80%")
  }

  func testIndependentWarnings() {
    XCTAssertEqual(warnings(0.9, 0.91, 0.83), "CPU 90%  RAM 91%  SSD 83%")
    XCTAssertEqual(warnings(0.8, 0.91, 0.83), "RAM 91%  SSD 83%")
    XCTAssertEqual(warnings(0.1, 0.2, 0.83), "SSD 83%")
    XCTAssertEqual(warnings(0.1, 0.2, 0.8), "")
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
  func testMemoryAndPressureAreSeparate() {
    let parts = MemoryBreakdown(app: 141, wired: 57, compressed: 34, total: 320)
    XCTAssertEqual(parts.pressure, 28)
    XCTAssertEqual(parts.used, 232)
    XCTAssertEqual(UsageReading("RAM", used: 231, total: 320).percent, "72%")
  }
}
