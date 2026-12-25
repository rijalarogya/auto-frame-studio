import SwiftUI

enum AppTheme {
  static let windowBackground = Color(red: 0.067, green: 0.071, blue: 0.082) // #111215
  static let sidebarBackground = Color(red: 0.094, green: 0.098, blue: 0.114) // #18191D
  static let surface = Color(red: 0.133, green: 0.141, blue: 0.165) // #22242A
  static let surfaceHover = Color(red: 0.169, green: 0.176, blue: 0.204)
  static let border = Color.white.opacity(0.08)
  static let textPrimary = Color.white.opacity(0.95)
  static let textSecondary = Color.white.opacity(0.60)
  static let textMuted = Color.white.opacity(0.40)
  // Distinctive pro-studio Signal Chartreuse accent (avoids default orange/coral or AI violet).
  static let accent = Color(red: 0.784, green: 0.914, blue: 0.290) // #C8E94A
  static let accentForeground = Color(red: 0.067, green: 0.075, blue: 0.082) // dark ink for high contrast
  static let accentMuted = Color(red: 0.784, green: 0.914, blue: 0.290).opacity(0.16)
  static let danger = Color(red: 0.937, green: 0.267, blue: 0.267)
  static let dangerMuted = Color(red: 0.937, green: 0.267, blue: 0.267).opacity(0.18)
  static let success = Color(red: 0.204, green: 0.780, blue: 0.349)
  static let warning = Color(red: 0.980, green: 0.720, blue: 0.180)
}

struct AccentButtonStyle: ButtonStyle {
  var compact: Bool = false

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    configuration.label
      .font(.system(size: compact ? 13 : 14, weight: .semibold))
      .foregroundStyle(AppTheme.accentForeground)
      .padding(.horizontal, compact ? 14 : 18)
      .padding(.vertical, compact ? 8 : 11)
      .background(
        shape.fill(AppTheme.accent.opacity(configuration.isPressed ? 0.82 : 1.0))
      )
      .contentShape(shape)
  }
}

struct StudioSecondaryButtonStyle: ButtonStyle {
  var compact: Bool = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    configuration.label
      .font(.system(size: compact ? 12 : 13, weight: .medium))
      .foregroundStyle(AppTheme.textPrimary)
      .padding(.horizontal, compact ? 12 : 14)
      .padding(.vertical, compact ? 7 : 9)
      .background(
        shape
          .fill(configuration.isPressed ? AppTheme.surfaceHover : AppTheme.surface)
          .overlay(shape.stroke(AppTheme.border, lineWidth: 1))
      )
      .contentShape(shape)
      .opacity(isEnabled ? 1.0 : 0.45)
  }
}

struct StudioDestructiveButtonStyle: ButtonStyle {
  var compact: Bool = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    configuration.label
      .font(.system(size: compact ? 12 : 13, weight: .semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, compact ? 12 : 14)
      .padding(.vertical, compact ? 7 : 9)
      .background(
        shape
          .fill(AppTheme.danger.opacity(configuration.isPressed ? 0.78 : 0.92))
          .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
      )
      .contentShape(shape)
      .opacity(isEnabled ? 1.0 : 0.42)
  }
}

/// Plain rectangular button style that keeps the entire padded frame clickable and adds pressed feedback.
struct StudioRectButtonStyle: ButtonStyle {
  var cornerRadius: CGFloat = 8
  var pressedFill: Color = Color.white.opacity(0.12)

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    configuration.label
      .background(
        shape.fill(configuration.isPressed ? pressedFill : Color.clear)
      )
      .contentShape(Rectangle())
  }
}

/// Full-row clickable disclosure section so clicking anywhere on the header row toggles cleanly.
struct StudioDisclosureSection<Content: View>: View {
  let title: String
  @Binding var isExpanded: Bool
  @ViewBuilder let content: () -> Content

  @State private var isHovered: Bool = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(.easeInOut(duration: 0.16)) {
          isExpanded.toggle()
        }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(isHovered || isExpanded ? AppTheme.textPrimary : AppTheme.textSecondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .frame(width: 12, height: 12)
          Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isHovered || isExpanded ? AppTheme.textPrimary : AppTheme.textSecondary)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isHovered ? Color.white.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(StudioRectButtonStyle(cornerRadius: 6, pressedFill: Color.white.opacity(0.10)))
      .padding(.horizontal, -6)
      .onHover { isHovered = $0 }
      .accessibilityLabel(title)
      .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

      if isExpanded {
        content()
          .padding(.top, 8)
      }
    }
  }
}
