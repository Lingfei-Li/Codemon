import XCTest

@testable import Codemon

final class AppearanceTests: XCTestCase {
  func testCatalogHasSixUniqueStyles() {
    let ids = AppearanceCatalog.all.map(\.id)
    XCTAssertEqual(ids.count, 6)
    XCTAssertEqual(Set(ids).count, 6)
    XCTAssertEqual(Set(AppearanceCatalog.all.map(\.name)).count, 6)
  }

  func testDefaultIsSystemStyle() {
    XCTAssertEqual(AppearanceStorage.defaultID, AppearanceCatalog.defaultStyle.id)
    XCTAssertTrue(AppearanceCatalog.defaultStyle.isSystemDefault)
    XCTAssertEqual(AppearanceCatalog.all.filter(\.isSystemDefault).count, 1)
  }

  func testLookupFallsBackToDefault() {
    XCTAssertEqual(AppearanceCatalog.style(for: nil).id, AppearanceStorage.defaultID)
    XCTAssertEqual(AppearanceCatalog.style(for: "").id, AppearanceStorage.defaultID)
    XCTAssertEqual(AppearanceCatalog.normalizedID(for: "bogus"), AppearanceStorage.defaultID)
    for style in AppearanceCatalog.all {
      XCTAssertEqual(AppearanceCatalog.style(for: style.id).id, style.id)
    }
  }
}
