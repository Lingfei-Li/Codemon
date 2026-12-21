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
}
