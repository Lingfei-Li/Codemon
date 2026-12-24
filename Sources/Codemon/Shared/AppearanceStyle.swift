import SwiftUI

#if canImport(UIKit)
  import UIKit
#elseif canImport(AppKit)
  import AppKit
#endif

enum AppearanceStorage {
  static let key = "appearanceStyleID"
  static let darkModeKey = "appearanceDarkMode"
  static let defaultID = "gaming"
}

enum AppearanceColorScheme: String, Hashable, Sendable {
  case system
  case light
  case dark

  var preferredColorScheme: ColorScheme? {
    switch self {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
  }
}

enum AppearanceElevation: String, Hashable, Sendable {
  case native
  case layered
  case crisp
  case flat
  case bold
  case airy
}

struct AppearanceRGB: Hashable, Sendable {
  let red: Double
  let green: Double
  let blue: Double
  let alpha: Double

  init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  init(hex: UInt32, alpha: Double = 1.0) {
    self.red = Double((hex >> 16) & 0xFF) / 255.0
    self.green = Double((hex >> 8) & 0xFF) / 255.0
    self.blue = Double(hex & 0xFF) / 255.0
    self.alpha = alpha
  }

  var color: Color {
    Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
  }

  var hexString: String {
    let r = Int((red * 255).rounded())
    let g = Int((green * 255).rounded())
    let b = Int((blue * 255).rounded())
    return String(format: "#%02X%02X%02X", r, g, b)
  }

  var relativeLuminance: Double {
    func linearize(_ channel: Double) -> Double {
      channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
  }

  func composited(over background: AppearanceRGB) -> AppearanceRGB {
    let a = min(max(alpha, 0), 1)
    return AppearanceRGB(
      red: red * a + background.red * (1 - a),
      green: green * a + background.green * (1 - a),
      blue: blue * a + background.blue * (1 - a),
      alpha: 1.0
    )
  }

  func contrastRatio(with other: AppearanceRGB) -> Double {
    let l1 = max(relativeLuminance, other.relativeLuminance)
    let l2 = min(relativeLuminance, other.relativeLuminance)
    return (l1 + 0.05) / (l2 + 0.05)
  }
}

enum AppearanceSystemColor: String, Hashable, Sendable {
  case canvas
  case card
  case elevatedCard
  case barTrack
  case primaryText
  case secondaryText
  case tertiaryText
  case border
  case divider
}

struct AppearanceColorToken: Hashable, Sendable {
  let light: AppearanceRGB
  let dark: AppearanceRGB
  let systemRole: AppearanceSystemColor?

  static func fixed(_ hex: UInt32, alpha: Double = 1.0) -> AppearanceColorToken {
    let rgb = AppearanceRGB(hex: hex, alpha: alpha)
    return AppearanceColorToken(light: rgb, dark: rgb, systemRole: nil)
  }

  static func adaptive(light: AppearanceRGB, dark: AppearanceRGB) -> AppearanceColorToken {
    AppearanceColorToken(light: light, dark: dark, systemRole: nil)
  }

  static func adaptive(lightHex: UInt32, darkHex: UInt32, alpha: Double = 1.0)
    -> AppearanceColorToken
  {
    AppearanceColorToken(
      light: AppearanceRGB(hex: lightHex, alpha: alpha),
      dark: AppearanceRGB(hex: darkHex, alpha: alpha),
      systemRole: nil
    )
  }

  static func system(_ role: AppearanceSystemColor, light: AppearanceRGB, dark: AppearanceRGB)
    -> AppearanceColorToken
  {
    AppearanceColorToken(light: light, dark: dark, systemRole: role)
  }

  func resolvedRGB(for scheme: ColorScheme) -> AppearanceRGB {
    scheme == .dark ? dark : light
  }

  var color: Color {
    if let role = systemRole {
      return Self.systemColor(for: role)
    }
    if light == dark {
      return light.color
    }
    #if canImport(UIKit)
      return Color(
        uiColor: UIColor { traits in
          let rgb = traits.userInterfaceStyle == .dark ? dark : light
          return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: rgb.alpha)
        }
      )
    #elseif canImport(AppKit)
      return Color(
        nsColor: NSColor(name: nil) { appearance in
          let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
          let rgb = isDark ? dark : light
          return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: rgb.alpha)
        }
      )
    #else
      return light.color
    #endif
  }

  private static func systemColor(for role: AppearanceSystemColor) -> Color {
    #if canImport(UIKit)
      switch role {
      case .canvas:
        return Color(uiColor: .systemGroupedBackground)
      case .card:
        return Color(uiColor: .secondarySystemGroupedBackground)
      case .elevatedCard:
        return Color(uiColor: .tertiarySystemGroupedBackground)
      case .barTrack:
        return Color(uiColor: .systemFill)
      case .primaryText:
        return Color(uiColor: .label)
      case .secondaryText:
        return Color(uiColor: .secondaryLabel)
      case .tertiaryText:
        return Color(uiColor: .tertiaryLabel)
      case .border:
        return Color(
          uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
              ? UIColor.white.withAlphaComponent(0.08)
              : UIColor.black.withAlphaComponent(0.05)
          }
        )
      case .divider:
        return Color(uiColor: .separator)
      }
    #elseif canImport(AppKit)
      switch role {
      case .canvas:
        return Color.clear
      case .card:
        return Color.primary.opacity(0.05)
      case .elevatedCard:
        return Color.primary.opacity(0.08)
      case .barTrack:
        return Color.primary.opacity(0.12)
      case .primaryText:
        return Color.primary
      case .secondaryText:
        return Color.secondary
      case .tertiaryText:
        return Color.secondary.opacity(0.75)
      case .border:
        return Color.primary.opacity(0.10)
      case .divider:
        return Color(nsColor: .separatorColor)
      }
    #else
      return .clear
    #endif
  }
}

struct AppearanceSurfaces: Hashable, Sendable {
  let canvas: AppearanceColorToken
  let card: AppearanceColorToken
  let elevatedCard: AppearanceColorToken
  let barTrack: AppearanceColorToken
  let ambientGlow: AppearanceColorToken?
  let ambientGlowOpacity: Double
  let usesNativeMaterial: Bool
}

struct AppearanceText: Hashable, Sendable {
  let primary: AppearanceColorToken
  let secondary: AppearanceColorToken
  let tertiary: AppearanceColorToken
  let onAccent: AppearanceColorToken
}

struct AppearanceAccents: Hashable, Sendable {
  let primary: AppearanceColorToken
  let primaryInk: AppearanceColorToken
  let primaryFill: AppearanceColorToken
  let primaryTint: AppearanceColorToken
  let warning: AppearanceColorToken
  let warningInk: AppearanceColorToken
  let warningTint: AppearanceColorToken
  let danger: AppearanceColorToken
  let dangerInk: AppearanceColorToken
  let info: AppearanceColorToken
  let infoInk: AppearanceColorToken
  let infoTint: AppearanceColorToken
}

struct AppearanceBorders: Hashable, Sendable {
  let subtle: AppearanceColorToken
  let divider: AppearanceColorToken
  let width: Double
  let emphasizedWidth: Double
}

struct AppearanceRadii: Hashable, Sendable {
  let card: Double
  let compactCard: Double
  let control: Double
  let badge: Double
  let bar: Double
}

enum AppearanceFontDesign: String, Hashable, Sendable {
  case standard
  case rounded
  case monospaced

  var swiftUI: Font.Design {
    switch self {
    case .standard: return .default
    case .rounded: return .rounded
    case .monospaced: return .monospaced
    }
  }
}

enum AppearanceFontWeight: String, Hashable, Sendable {
  case medium
  case semibold
  case bold
  case heavy

  var swiftUI: Font.Weight {
    switch self {
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    case .heavy: return .heavy
    }
  }
}

struct AppearanceTypography: Hashable, Sendable {
  let titleDesign: AppearanceFontDesign
  let numericDesign: AppearanceFontDesign
  let titleWeight: AppearanceFontWeight
  let headingWeight: AppearanceFontWeight
  let rowTitleWeight: AppearanceFontWeight
  let headingUppercase: Bool
  let headingTracking: Double
  let usePillIndicators: Bool
  let sectionSpacing: Double
  let cardPaddingHorizontal: Double
  let cardPaddingVertical: Double
}

struct AppearanceStyle: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let subtitle: String
  let colorScheme: AppearanceColorScheme
  let elevation: AppearanceElevation
  let surfaces: AppearanceSurfaces
  let text: AppearanceText
  let accents: AppearanceAccents
  let borders: AppearanceBorders
  let radii: AppearanceRadii
  let typography: AppearanceTypography

  var isSystemDefault: Bool {
    id == "codemon" && colorScheme == .system
  }

  func effectiveColorScheme(darkMode: AppearanceColorScheme) -> AppearanceColorScheme {
    colorScheme == .system ? darkMode : colorScheme
  }

  func badgeCornerRadius(height: CGFloat = 24) -> CGFloat {
    typography.usePillIndicators ? height / 2 : CGFloat(radii.badge)
  }

  func headingText(_ title: String) -> String {
    typography.headingUppercase ? title.uppercased() : title
  }
}

enum AppearanceCatalog {
  static let codemon = AppearanceStyle(
    id: "codemon",
    name: "System",
    subtitle: "System · Native",
    colorScheme: .system,
    elevation: .native,
    surfaces: AppearanceSurfaces(
      canvas: .system(
        .canvas,
        light: AppearanceRGB(hex: 0xF2F2F7),
        dark: AppearanceRGB(hex: 0x000000)
      ),
      card: .system(
        .card,
        light: AppearanceRGB(hex: 0xFFFFFF),
        dark: AppearanceRGB(hex: 0x1C1C1E)
      ),
      elevatedCard: .system(
        .elevatedCard,
        light: AppearanceRGB(hex: 0xF2F2F7),
        dark: AppearanceRGB(hex: 0x2C2C2E)
      ),
      barTrack: .system(
        .barTrack,
        light: AppearanceRGB(hex: 0xE5E5EA),
        dark: AppearanceRGB(hex: 0x3A3A3C)
      ),
      ambientGlow: nil,
      ambientGlowOpacity: 0,
      usesNativeMaterial: true
    ),
    text: AppearanceText(
      primary: .system(
        .primaryText,
        light: AppearanceRGB(hex: 0x000000),
        dark: AppearanceRGB(hex: 0xFFFFFF)
      ),
      secondary: .system(
        .secondaryText,
        light: AppearanceRGB(hex: 0x5E5E63),
        dark: AppearanceRGB(hex: 0xAEAEB2)
      ),
      tertiary: .system(
        .tertiaryText,
        light: AppearanceRGB(hex: 0x76767B),
        dark: AppearanceRGB(hex: 0x8E8E93)
      ),
      onAccent: .adaptive(
        light: AppearanceRGB(hex: 0xFFFFFF),
        dark: AppearanceRGB(hex: 0x071A1D)
      )
    ),
    accents: AppearanceAccents(
      primary: .adaptive(
        light: AppearanceRGB(red: 0.05, green: 0.58, blue: 0.65),
        dark: AppearanceRGB(red: 0.22, green: 0.78, blue: 0.85)
      ),
      primaryInk: .adaptive(
        light: AppearanceRGB(red: 0.00, green: 0.45, blue: 0.52),
        dark: AppearanceRGB(red: 0.35, green: 0.85, blue: 0.90)
      ),
      primaryFill: .adaptive(
        light: AppearanceRGB(red: 0.00, green: 0.47, blue: 0.54),
        dark: AppearanceRGB(red: 0.22, green: 0.78, blue: 0.85)
      ),
      primaryTint: .adaptive(
        light: AppearanceRGB(red: 0.05, green: 0.58, blue: 0.65, alpha: 0.12),
        dark: AppearanceRGB(red: 0.22, green: 0.78, blue: 0.85, alpha: 0.18)
      ),
      warning: .adaptive(
        light: AppearanceRGB(red: 0.92, green: 0.45, blue: 0.05),
        dark: AppearanceRGB(red: 1.00, green: 0.62, blue: 0.16)
      ),
      warningInk: .adaptive(
        light: AppearanceRGB(red: 0.68, green: 0.30, blue: 0.00),
        dark: AppearanceRGB(red: 1.00, green: 0.68, blue: 0.26)
      ),
      warningTint: .adaptive(
        light: AppearanceRGB(red: 0.92, green: 0.45, blue: 0.05, alpha: 0.13),
        dark: AppearanceRGB(red: 1.00, green: 0.62, blue: 0.16, alpha: 0.20)
      ),
      danger: .adaptive(
        light: AppearanceRGB(red: 0.84, green: 0.16, blue: 0.16),
        dark: AppearanceRGB(red: 1.00, green: 0.32, blue: 0.28)
      ),
      dangerInk: .adaptive(
        light: AppearanceRGB(red: 0.72, green: 0.11, blue: 0.11),
        dark: AppearanceRGB(red: 1.00, green: 0.42, blue: 0.38)
      ),
      info: .adaptive(
        light: AppearanceRGB(red: 0.32, green: 0.34, blue: 0.80),
        dark: AppearanceRGB(red: 0.56, green: 0.58, blue: 0.98)
      ),
      infoInk: .adaptive(
        light: AppearanceRGB(red: 0.24, green: 0.26, blue: 0.68),
        dark: AppearanceRGB(red: 0.68, green: 0.70, blue: 1.00)
      ),
      infoTint: .adaptive(
        light: AppearanceRGB(red: 0.32, green: 0.34, blue: 0.80, alpha: 0.12),
        dark: AppearanceRGB(red: 0.56, green: 0.58, blue: 0.98, alpha: 0.20)
      )
    ),
    borders: AppearanceBorders(
      subtle: .system(
        .border,
        light: AppearanceRGB(hex: 0x000000, alpha: 0.05),
        dark: AppearanceRGB(hex: 0xFFFFFF, alpha: 0.08)
      ),
      divider: .system(
        .divider,
        light: AppearanceRGB(hex: 0xC6C6C8),
        dark: AppearanceRGB(hex: 0x38383A)
      ),
      width: 0.75,
      emphasizedWidth: 1.0
    ),
    radii: AppearanceRadii(
      card: 16,
      compactCard: 12,
      control: 9,
      badge: 999,
      bar: 999
    ),
    typography: AppearanceTypography(
      titleDesign: .standard,
      numericDesign: .rounded,
      titleWeight: .bold,
      headingWeight: .semibold,
      rowTitleWeight: .semibold,
      headingUppercase: false,
      headingTracking: 0,
      usePillIndicators: true,
      sectionSpacing: 14,
      cardPaddingHorizontal: 14,
      cardPaddingVertical: 12
    )
  )

  static let ember = AppearanceStyle(
    id: "ember",
    name: "Ember",
    subtitle: "Carbon · Warm",
    colorScheme: .dark,
    elevation: .layered,
    surfaces: AppearanceSurfaces(
      canvas: .fixed(0x0B0C0E),
      card: .fixed(0x15181C),
      elevatedCard: .fixed(0x1E2228),
      barTrack: .fixed(0x282D35),
      ambientGlow: .fixed(0xFF5900),
      ambientGlowOpacity: 0.13,
      usesNativeMaterial: false
    ),
    text: AppearanceText(
      primary: .fixed(0xF3F1EE),
      secondary: .fixed(0xABA8A3),
      tertiary: .fixed(0x888580),
      onAccent: .fixed(0x0B0C0E)
    ),
    accents: AppearanceAccents(
      primary: .fixed(0xFF5900),
      primaryInk: .fixed(0xFF813D),
      primaryFill: .fixed(0xFF5900),
      primaryTint: .fixed(0xFF5900, alpha: 0.16),
      warning: .fixed(0xF5B82E),
      warningInk: .fixed(0xFFD066),
      warningTint: .fixed(0xF5B82E, alpha: 0.18),
      danger: .fixed(0xFF5256),
      dangerInk: .fixed(0xFF7D80),
      info: .fixed(0x8195FF),
      infoInk: .fixed(0xA6B5FF),
      infoTint: .fixed(0x8195FF, alpha: 0.18)
    ),
    borders: AppearanceBorders(
      subtle: .fixed(0xFFFFFF, alpha: 0.09),
      divider: .fixed(0xFFFFFF, alpha: 0.08),
      width: 1.0,
      emphasizedWidth: 1.25
    ),
    radii: AppearanceRadii(
      card: 16,
      compactCard: 13,
      control: 10,
      badge: 999,
      bar: 4
    ),
    typography: AppearanceTypography(
      titleDesign: .standard,
      numericDesign: .rounded,
      titleWeight: .semibold,
      headingWeight: .semibold,
      rowTitleWeight: .semibold,
      headingUppercase: false,
      headingTracking: 0.1,
      usePillIndicators: true,
      sectionSpacing: 14,
      cardPaddingHorizontal: 14,
      cardPaddingVertical: 12
    )
  )

  static let dusk = AppearanceStyle(
    id: "dusk",
    name: "Dusk",
    subtitle: "Compact · Crisp",
    colorScheme: .dark,
    elevation: .crisp,
    surfaces: AppearanceSurfaces(
      canvas: .fixed(0x0E0E10),
      card: .fixed(0x161618),
      elevatedCard: .fixed(0x1F1F23),
      barTrack: .fixed(0x27272C),
      ambientGlow: nil,
      ambientGlowOpacity: 0,
      usesNativeMaterial: false
    ),
    text: AppearanceText(
      primary: .fixed(0xEDEDEF),
      secondary: .fixed(0x9E9EAA),
      tertiary: .fixed(0x83838F),
      onAccent: .fixed(0x0E0E10)
    ),
    accents: AppearanceAccents(
      primary: .fixed(0x8F98F5),
      primaryInk: .fixed(0xA8AFFA),
      primaryFill: .fixed(0x8F98F5),
      primaryTint: .fixed(0x8F98F5, alpha: 0.16),
      warning: .fixed(0xF2A93B),
      warningInk: .fixed(0xF7BE68),
      warningTint: .fixed(0xF2A93B, alpha: 0.17),
      danger: .fixed(0xE85A5A),
      dangerInk: .fixed(0xF57F7F),
      info: .fixed(0x8F98F5),
      infoInk: .fixed(0xA8AFFA),
      infoTint: .fixed(0x8F98F5, alpha: 0.16)
    ),
    borders: AppearanceBorders(
      subtle: .fixed(0x2C2C32),
      divider: .fixed(0x24242A),
      width: 1.0,
      emphasizedWidth: 1.0
    ),
    radii: AppearanceRadii(
      card: 10,
      compactCard: 8,
      control: 7,
      badge: 5,
      bar: 2
    ),
    typography: AppearanceTypography(
      titleDesign: .standard,
      numericDesign: .standard,
      titleWeight: .semibold,
      headingWeight: .medium,
      rowTitleWeight: .medium,
      headingUppercase: true,
      headingTracking: 0.7,
      usePillIndicators: false,
      sectionSpacing: 11,
      cardPaddingHorizontal: 12,
      cardPaddingVertical: 10
    )
  )

  static let paper = AppearanceStyle(
    id: "paper",
    name: "Paper",
    subtitle: "Paper · Minimal",
    colorScheme: .light,
    elevation: .flat,
    surfaces: AppearanceSurfaces(
      canvas: .fixed(0xF6F5F4),
      card: .fixed(0xFFFFFF),
      elevatedCard: .fixed(0xEFECE9),
      barTrack: .fixed(0xE6E4E0),
      ambientGlow: nil,
      ambientGlowOpacity: 0,
      usesNativeMaterial: false
    ),
    text: AppearanceText(
      primary: .fixed(0x37352F),
      secondary: .fixed(0x65625A),
      tertiary: .fixed(0x737067),
      onAccent: .fixed(0xFFFFFF)
    ),
    accents: AppearanceAccents(
      primary: .fixed(0x2383E2),
      primaryInk: .fixed(0x1764B5),
      primaryFill: .fixed(0x1D6FC2),
      primaryTint: .fixed(0x2383E2, alpha: 0.11),
      warning: .fixed(0xD9730D),
      warningInk: .fixed(0x9A4B00),
      warningTint: .fixed(0xD9730D, alpha: 0.12),
      danger: .fixed(0xD44C47),
      dangerInk: .fixed(0xAC2C28),
      info: .fixed(0x6940A5),
      infoInk: .fixed(0x55308C),
      infoTint: .fixed(0x6940A5, alpha: 0.11)
    ),
    borders: AppearanceBorders(
      subtle: .fixed(0xE3E1DD),
      divider: .fixed(0xEAE8E4),
      width: 1.0,
      emphasizedWidth: 1.0
    ),
    radii: AppearanceRadii(
      card: 8,
      compactCard: 6,
      control: 6,
      badge: 4,
      bar: 2
    ),
    typography: AppearanceTypography(
      titleDesign: .standard,
      numericDesign: .standard,
      titleWeight: .semibold,
      headingWeight: .semibold,
      rowTitleWeight: .medium,
      headingUppercase: true,
      headingTracking: 0.5,
      usePillIndicators: false,
      sectionSpacing: 12,
      cardPaddingHorizontal: 13,
      cardPaddingVertical: 11
    )
  )

  static let pulse = AppearanceStyle(
    id: "pulse",
    name: "Pulse",
    subtitle: "Dark · Bold",
    colorScheme: .dark,
    elevation: .bold,
    surfaces: AppearanceSurfaces(
      canvas: .fixed(0x121212),
      card: .fixed(0x1F1F1F),
      elevatedCard: .fixed(0x2A2A2A),
      barTrack: .fixed(0x363636),
      ambientGlow: .fixed(0x1ED760),
      ambientGlowOpacity: 0.08,
      usesNativeMaterial: false
    ),
    text: AppearanceText(
      primary: .fixed(0xFFFFFF),
      secondary: .fixed(0xB3B3B3),
      tertiary: .fixed(0x949494),
      onAccent: .fixed(0x0A0A0A)
    ),
    accents: AppearanceAccents(
      primary: .fixed(0x1ED760),
      primaryInk: .fixed(0x1ED760),
      primaryFill: .fixed(0x1ED760),
      primaryTint: .fixed(0x1ED760, alpha: 0.16),
      warning: .fixed(0xF59B23),
      warningInk: .fixed(0xFFB54C),
      warningTint: .fixed(0xF59B23, alpha: 0.18),
      danger: .fixed(0xF15E6C),
      dangerInk: .fixed(0xFF8590),
      info: .fixed(0x509BF5),
      infoInk: .fixed(0x7EB8FA),
      infoTint: .fixed(0x509BF5, alpha: 0.18)
    ),
    borders: AppearanceBorders(
      subtle: .fixed(0x2E2E2E),
      divider: .fixed(0x2B2B2B),
      width: 0.5,
      emphasizedWidth: 1.0
    ),
    radii: AppearanceRadii(
      card: 14,
      compactCard: 12,
      control: 18,
      badge: 999,
      bar: 999
    ),
    typography: AppearanceTypography(
      titleDesign: .standard,
      numericDesign: .standard,
      titleWeight: .heavy,
      headingWeight: .bold,
      rowTitleWeight: .bold,
      headingUppercase: false,
      headingTracking: -0.2,
      usePillIndicators: true,
      sectionSpacing: 14,
      cardPaddingHorizontal: 14,
      cardPaddingVertical: 12
    )
  )

  static let bloom = AppearanceStyle(
    id: "bloom",
    name: "Bloom",
    subtitle: "White · Airy",
    colorScheme: .light,
    elevation: .airy,
    surfaces: AppearanceSurfaces(
      canvas: .fixed(0xFFFFFF),
      card: .fixed(0xF7F7F7),
      elevatedCard: .fixed(0xFFFFFF),
      barTrack: .fixed(0xE6E6E6),
      ambientGlow: nil,
      ambientGlowOpacity: 0,
      usesNativeMaterial: false
    ),
    text: AppearanceText(
      primary: .fixed(0x222222),
      secondary: .fixed(0x636363),
      tertiary: .fixed(0x6E6E6E),
      onAccent: .fixed(0xFFFFFF)
    ),
    accents: AppearanceAccents(
      primary: .fixed(0xFF385C),
      primaryInk: .fixed(0xC2183E),
      primaryFill: .fixed(0xD41944),
      primaryTint: .fixed(0xFF385C, alpha: 0.11),
      warning: .fixed(0xD96B00),
      warningInk: .fixed(0x984700),
      warningTint: .fixed(0xD96B00, alpha: 0.12),
      danger: .fixed(0xC13515),
      dangerInk: .fixed(0x9F270C),
      info: .fixed(0x5E17A6),
      infoInk: .fixed(0x4F138C),
      infoTint: .fixed(0x5E17A6, alpha: 0.10)
    ),
    borders: AppearanceBorders(
      subtle: .fixed(0xE5E5E5),
      divider: .fixed(0xEBEBEB),
      width: 0.75,
      emphasizedWidth: 1.0
    ),
    radii: AppearanceRadii(
      card: 20,
      compactCard: 15,
      control: 12,
      badge: 999,
      bar: 999
    ),
    typography: AppearanceTypography(
      titleDesign: .rounded,
      numericDesign: .rounded,
      titleWeight: .bold,
      headingWeight: .semibold,
      rowTitleWeight: .semibold,
      headingUppercase: false,
      headingTracking: 0,
      usePillIndicators: true,
      sectionSpacing: 16,
      cardPaddingHorizontal: 16,
      cardPaddingVertical: 14
    )
  )

  // The Gaming palettes use the light and dark colors of codemon.io.
  static let gaming = AppearanceStyle(
    id: "gaming",
    name: "Gaming",
    subtitle: "8-bit · Light & Dark",
    colorScheme: .system,
    elevation: .crisp,
    surfaces: AppearanceSurfaces(
      canvas: .adaptive(lightHex: 0xF6EEDB, darkHex: 0x121024),
      card: .adaptive(lightHex: 0xFFF9ED, darkHex: 0x1B1834),
      elevatedCard: .adaptive(lightHex: 0xFFFFFF, darkHex: 0x231F42),
      barTrack: .adaptive(lightHex: 0xDED6FF, darkHex: 0x352F5C),
      ambientGlow: nil,
      ambientGlowOpacity: 0,
      usesNativeMaterial: false
    ),
    text: AppearanceText(
      primary: .adaptive(lightHex: 0x1A1638, darkHex: 0xF4EFE6),
      secondary: .adaptive(lightHex: 0x4E4873, darkHex: 0xBDB6DB),
      tertiary: .adaptive(lightHex: 0x625A80, darkHex: 0x938BB8),
      onAccent: .adaptive(lightHex: 0xFFFFFF, darkHex: 0x121024)
    ),
    accents: AppearanceAccents(
      primary: .adaptive(lightHex: 0x5A34E8, darkHex: 0x8F73FF),
      primaryInk: .adaptive(lightHex: 0x4724CA, darkHex: 0xBBAAFF),
      primaryFill: .adaptive(lightHex: 0x5A34E8, darkHex: 0x8F73FF),
      primaryTint: .adaptive(lightHex: 0xECE7FF, darkHex: 0x26204B),
      warning: .adaptive(lightHex: 0xA55B00, darkHex: 0xFFD447),
      warningInk: .adaptive(lightHex: 0x874700, darkHex: 0xFFE28A),
      warningTint: .adaptive(
        light: AppearanceRGB(hex: 0xFFF3C2),
        dark: AppearanceRGB(hex: 0xFFD447, alpha: 0.18)
      ),
      danger: .adaptive(lightHex: 0xC62935, darkHex: 0xFF6E76),
      dangerInk: .adaptive(lightHex: 0xAB202A, darkHex: 0xFF9A9F),
      info: .adaptive(lightHex: 0x3456C4, darkHex: 0x60A5FA),
      infoInk: .adaptive(lightHex: 0x2945A4, darkHex: 0xA8CEFF),
      infoTint: .adaptive(
        light: AppearanceRGB(hex: 0xE1EDFF),
        dark: AppearanceRGB(hex: 0x60A5FA, alpha: 0.16)
      )
    ),
    borders: AppearanceBorders(
      subtle: .adaptive(lightHex: 0x1A1638, darkHex: 0x938BB8),
      divider: .adaptive(lightHex: 0xB9AFC8, darkHex: 0x352F5C),
      width: 2,
      emphasizedWidth: 2
    ),
    radii: AppearanceRadii(card: 0, compactCard: 0, control: 0, badge: 0, bar: 0),
    typography: AppearanceTypography(
      titleDesign: .monospaced,
      numericDesign: .monospaced,
      titleWeight: .heavy,
      headingWeight: .bold,
      rowTitleWeight: .bold,
      headingUppercase: true,
      headingTracking: 0.5,
      usePillIndicators: false,
      sectionSpacing: 14,
      cardPaddingHorizontal: 14,
      cardPaddingVertical: 12
    )
  )

  static let defaultStyle: AppearanceStyle = gaming

  static let all: [AppearanceStyle] = [
    gaming,
    codemon,
    ember,
    dusk,
    paper,
    pulse,
    bloom,
  ]

  static func style(for id: String?) -> AppearanceStyle {
    guard let id, !id.isEmpty else { return defaultStyle }
    let legacyIDs = ["brex": "ember", "linear": "dusk", "notion": "paper", "spotify": "pulse", "airbnb": "bloom"]
    let currentID = legacyIDs[id] ?? id
    return all.first { $0.id == currentID } ?? defaultStyle
  }

  static func normalizedID(for id: String?) -> String {
    style(for: id).id
  }
}

private struct AppearanceStyleKey: EnvironmentKey {
  static let defaultValue: AppearanceStyle = AppearanceCatalog.defaultStyle
}

extension EnvironmentValues {
  var appearanceStyle: AppearanceStyle {
    get { self[AppearanceStyleKey.self] }
    set { self[AppearanceStyleKey.self] = newValue }
  }
}
