import SwiftUI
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

  func testGamingFollowsSystemAppearanceWithBrandedPalettes() {
    let style = AppearanceCatalog.style(for: "gaming")

    XCTAssertNil(style.effectiveColorScheme(darkMode: .system).preferredColorScheme)
    XCTAssertEqual(style.surfaces.canvas.light.hexString, "#F6EEDB")
    XCTAssertEqual(style.surfaces.canvas.dark.hexString, "#121024")
    XCTAssertEqual(style.text.primary.dark.hexString, "#F4EFE6")
    XCTAssertEqual(style.accents.primaryFill.dark.hexString, "#8F73FF")
  }

  func testDarkModePreferenceAppliesToAdaptiveThemes() {
    for style in [AppearanceCatalog.gaming, AppearanceCatalog.codemon] {
      XCTAssertEqual(style.effectiveColorScheme(darkMode: .system), .system)
      XCTAssertEqual(style.effectiveColorScheme(darkMode: .light).preferredColorScheme, .light)
      XCTAssertEqual(style.effectiveColorScheme(darkMode: .dark).preferredColorScheme, .dark)
    }
    XCTAssertEqual(AppearanceCatalog.paper.effectiveColorScheme(darkMode: .dark), .light)
    XCTAssertEqual(AppearanceCatalog.ember.effectiveColorScheme(darkMode: .light), .dark)
  }

  func testGamingTextContrastInBothAppearances() {
    let style = AppearanceCatalog.gaming

    for colorScheme in [ColorScheme.light, .dark] {
      let card = style.surfaces.card.resolvedRGB(for: colorScheme)
      let textAndBackgrounds = [
        (style.text.primary, style.surfaces.card),
        (style.text.secondary, style.surfaces.canvas),
        (style.text.tertiary, style.surfaces.card),
        (style.text.onAccent, style.accents.primaryFill),
        (style.accents.primaryInk, style.accents.primaryTint),
        (style.accents.warningInk, style.accents.warningTint),
        (style.accents.infoInk, style.accents.infoTint),
      ]

      for (text, background) in textAndBackgrounds {
        let ink = text.resolvedRGB(for: colorScheme)
        let fill = background.resolvedRGB(for: colorScheme).composited(over: card)
        XCTAssertGreaterThanOrEqual(
          ink.contrastRatio(with: fill), 4.5,
          "\(colorScheme) contrast for \(ink.hexString) on \(fill.hexString)"
        )
      }
    }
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
