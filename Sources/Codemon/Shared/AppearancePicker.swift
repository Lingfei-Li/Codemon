import SwiftUI

struct AppearanceDarkModePicker: View {
  @Binding var selection: AppearanceColorScheme
  @Environment(\.appearanceStyle) private var style

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Dark Mode")
        .font(.subheadline.weight(.medium))
        .foregroundStyle(style.text.primary.color)
        .accessibilityHidden(true)

      Picker("Dark Mode", selection: $selection) {
        Text("System").tag(AppearanceColorScheme.system)
        Text("Off").tag(AppearanceColorScheme.light)
        Text("On").tag(AppearanceColorScheme.dark)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .accessibilityIdentifier("appearance.darkMode")
    }
  }
}

struct AppearanceCanvasBackground: View {
  let style: AppearanceStyle

  var body: some View {
    ZStack(alignment: .topLeading) {
      style.surfaces.canvas.color
      if let glow = style.surfaces.ambientGlow, style.surfaces.ambientGlowOpacity > 0 {
        RadialGradient(
          colors: [
            glow.color.opacity(style.surfaces.ambientGlowOpacity),
            Color.clear,
          ],
          center: .topLeading,
          startRadius: 8,
          endRadius: 280
        )
        .allowsHitTesting(false)
      }
    }
  }
}

struct AppearanceStyleSwatch: View {
  let candidate: AppearanceStyle
  var width: CGFloat = 44
  var height: CGFloat = 30

  private var previewCorner: CGFloat {
    if candidate.id == "gaming" { return 0 }
    return min(max(CGFloat(candidate.radii.control), 5), 10)
  }

  private var miniCardCorner: CGFloat {
    if candidate.id == "gaming" { return 0 }
    return min(max(CGFloat(candidate.radii.compactCard) * 0.45, 3), 7)
  }

  private var indicatorCorner: CGFloat {
    candidate.typography.usePillIndicators ? 99 : 2
  }

  var body: some View {
    Group {
      if candidate.colorScheme == .system {
        systemSplitSwatch
      } else {
        styledSwatch
      }
    }
    .frame(width: width, height: height)
    .clipShape(RoundedRectangle(cornerRadius: previewCorner, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: previewCorner, style: .continuous)
        .strokeBorder(swatchFrameBorder, lineWidth: 0.9)
    )
    .accessibilityHidden(true)
  }

  private var swatchFrameBorder: Color {
    switch candidate.colorScheme {
    case .dark:
      return Color.white.opacity(0.18)
    case .light:
      return Color.black.opacity(0.14)
    case .system:
      return Color.primary.opacity(0.18)
    }
  }

  private var systemSplitSwatch: some View {
    ZStack {
      HStack(spacing: 0) {
        candidate.surfaces.canvas.light.color
        candidate.surfaces.canvas.dark.color
      }

      HStack(spacing: 3) {
        RoundedRectangle(cornerRadius: miniCardCorner, style: .continuous)
          .fill(candidate.surfaces.card.light.color)
          .overlay(
            VStack(alignment: .leading, spacing: 2.5) {
              Capsule()
                .fill(candidate.text.primary.light.color.opacity(0.75))
                .frame(width: 9, height: 2.2)
              Capsule()
                .fill(candidate.accents.primary.light.color)
                .frame(width: 11, height: 3)
            }
            .padding(3),
            alignment: .leading
          )

        RoundedRectangle(cornerRadius: miniCardCorner, style: .continuous)
          .fill(candidate.surfaces.card.dark.color)
          .overlay(
            VStack(alignment: .leading, spacing: 2.5) {
              Capsule()
                .fill(candidate.text.primary.dark.color.opacity(0.85))
                .frame(width: 9, height: 2.2)
              Capsule()
                .fill(candidate.accents.primary.dark.color)
                .frame(width: 11, height: 3)
            }
            .padding(3),
            alignment: .leading
          )
      }
      .padding(3.5)
    }
  }

  private var styledSwatch: some View {
    let scheme: ColorScheme = candidate.colorScheme == .dark ? .dark : .light
    let canvasColor = candidate.surfaces.canvas.resolvedRGB(for: scheme).color
    let cardColor = candidate.surfaces.card.resolvedRGB(for: scheme).color
    let primaryTextColor = candidate.text.primary.resolvedRGB(for: scheme).color
    let secondaryTextColor = candidate.text.secondary.resolvedRGB(for: scheme).color
    let accentColor = candidate.accents.primary.resolvedRGB(for: scheme).color
    let borderColor = candidate.borders.subtle.resolvedRGB(for: scheme).color

    return ZStack(alignment: .topLeading) {
      canvasColor
      if let glow = candidate.surfaces.ambientGlow, candidate.surfaces.ambientGlowOpacity > 0 {
        RadialGradient(
          colors: [
            glow.resolvedRGB(for: scheme).color.opacity(min(0.45, candidate.surfaces.ambientGlowOpacity * 2.8)),
            Color.clear,
          ],
          center: .topLeading,
          startRadius: 1,
          endRadius: width * 0.8
        )
      }

      RoundedRectangle(cornerRadius: miniCardCorner, style: .continuous)
        .fill(cardColor)
        .overlay(
          RoundedRectangle(cornerRadius: miniCardCorner, style: .continuous)
            .strokeBorder(borderColor, lineWidth: 0.75)
        )
        .overlay(
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
              RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                .fill(primaryTextColor)
                .frame(width: width * 0.36, height: 2.6)
              Spacer(minLength: 0)
              Circle()
                .fill(accentColor)
                .frame(width: 4.5, height: 4.5)
            }

            HStack(spacing: 3) {
              RoundedRectangle(cornerRadius: indicatorCorner, style: .continuous)
                .fill(accentColor)
                .frame(width: width * 0.28, height: 3.5)
              RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                .fill(secondaryTextColor.opacity(0.65))
                .frame(width: width * 0.22, height: 2.2)
            }
          }
          .padding(.horizontal, 5)
          .padding(.vertical, 4),
          alignment: .leading
        )
        .padding(4)
    }
  }
}

struct AppearanceStyleOptionRow: View {
  let candidate: AppearanceStyle
  let activeStyle: AppearanceStyle
  let isSelected: Bool
  var compact: Bool = false
  let action: () -> Void

  private var rowCornerRadius: CGFloat {
    CGFloat(compact ? activeStyle.radii.control : activeStyle.radii.compactCard)
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: compact ? 10 : 12) {
        AppearanceStyleSwatch(
          candidate: candidate,
          width: compact ? 42 : 48,
          height: compact ? 28 : 32
        )

        VStack(alignment: .leading, spacing: compact ? 1 : 2) {
          Text(candidate.name)
            .font(
              .system(
                compact ? .subheadline : .body,
                design: candidate.typography.titleDesign.swiftUI,
                weight: candidate.typography.rowTitleWeight.swiftUI
              )
            )
            .foregroundStyle(activeStyle.text.primary.color)
            .lineLimit(1)

          Text(candidate.subtitle)
            .font(compact ? .caption2 : .caption)
            .foregroundStyle(activeStyle.text.secondary.color)
            .lineLimit(1)
        }

        Spacer(minLength: 6)

        if isSelected {
          Image(systemName: "checkmark.circle.fill")
            .font(compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(activeStyle.accents.primaryInk.color)
            .accessibilityHidden(true)
        } else {
          Circle()
            .strokeBorder(activeStyle.borders.subtle.color, lineWidth: 1)
            .frame(width: compact ? 14 : 18, height: compact ? 14 : 18)
            .opacity(compact ? 0.7 : 0.55)
            .accessibilityHidden(true)
        }
      }
      .padding(.horizontal, compact ? 9 : 4)
      .padding(.vertical, compact ? 6 : 4)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        if compact {
          RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous)
            .fill(isSelected ? activeStyle.accents.primaryTint.color : activeStyle.surfaces.card.color)
        }
      }
      .overlay {
        if compact {
          RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous)
            .strokeBorder(
              isSelected
                ? activeStyle.accents.primary.color.opacity(0.65)
                : activeStyle.borders.subtle.color,
              lineWidth: isSelected ? CGFloat(activeStyle.borders.emphasizedWidth) : CGFloat(activeStyle.borders.width)
            )
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(candidate.name), \(candidate.subtitle)")
    .accessibilityValue(isSelected ? "Selected" : "")
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("appearance.option.\(candidate.id)")
  }
}
