import XCTest

@testable import Codemon

final class AppearanceTests: XCTestCase {
  func testCatalogHasSevenUniqueStyles() {
    let ids = AppearanceCatalog.all.map(\.id)
    XCTAssertEqual(ids.count, 7)
    XCTAssertEqual(Set(ids).count, 7)
    XCTAssertEqual(Set(AppearanceCatalog.all.map(\.name)).count, 7)
  }

  func testLegacyThemeSelectionsArePreserved() {
    for (old, new) in ["brex": "ember", "linear": "dusk", "notion": "paper", "spotify": "pulse", "airbnb": "bloom"] {
      XCTAssertEqual(AppearanceCatalog.normalizedID(for: old), new)
    }
  }

  func testDefaultIsGamingAndSystemStyleRemainsAvailable() {
    XCTAssertEqual(AppearanceStorage.defaultID, AppearanceCatalog.defaultStyle.id)
    XCTAssertEqual(AppearanceCatalog.defaultStyle.id, "gaming")
    XCTAssertTrue(AppearanceCatalog.codemon.isSystemDefault)
    XCTAssertFalse(AppearanceCatalog.defaultStyle.isSystemDefault)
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
