import SwiftUI
import FrameCore

struct StudioSwitch: ToggleStyle {
  var label = true
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    Button { configuration.isOn.toggle() } label: {
      HStack(spacing: 10) {
        if label { configuration.label; Spacer(minLength: 4) }
        Capsule()
          .fill(configuration.isOn ? AppTheme.accent : Color.white.opacity(0.19))
          .frame(width: 34, height: 20)
          .overlay(alignment: configuration.isOn ? .trailing : .leading) {
            Circle().fill(configuration.isOn ? AppTheme.accentForeground : Color.white)
              .frame(width: 16, height: 16).padding(2)
          }
      }
      .frame(minHeight: 22)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contentShape(Rectangle())
    .opacity(enabled ? 1 : 0.5)
    .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
  }
}

struct FramedCamera: View {
  let image: CGImage
  @Bindable var state: StudioState
  var interactive = false
  var circular = false
  @State private var origin: CameraTransform?

  var body: some View {
    let cam = state.cameraTransform
    if interactive {
      GeometryReader { geo in
        let size = geo.size
        let frame = cam.frame(source: CGSize(width: image.width, height: image.height), pane: size)
        ZStack(alignment: .bottom) {
          cameraCanvas(cam: cam)
            .contentShape(Rectangle())
            .gesture(
              DragGesture(minimumDistance: 2)
                .onChanged { drag in
                  let start = origin ?? cam
                  origin = start
                  state.cameraTransform = start.panned(
                    by: drag.translation,
                    overflow: CGSize(width: frame.width - size.width, height: frame.height - size.height)
                  )
                }
                .onEnded { _ in origin = nil }
            )

          cameraControls(cam: cam, availableWidth: size.width)
            .padding(.bottom, 9)
        }
        .frame(width: size.width, height: size.height)
      }
      .clipped()
    } else {
      cameraCanvas(cam: cam)
    }
  }

  private func cameraCanvas(cam: CameraTransform) -> some View {
    Canvas { context, size in
      guard size.width > 0, size.height > 0 else { return }
      let frame = cam.frame(source: CGSize(width: image.width, height: image.height), pane: size)
      guard frame.width > 0, frame.height > 0 else { return }
      if circular {
        context.clip(to: Path(ellipseIn: CGRect(origin: .zero, size: size)))
      }
      if cam.mirrored {
        context.translateBy(x: frame.midX, y: 0)
        context.scaleBy(x: -1, y: 1)
        context.translateBy(x: -frame.midX, y: 0)
      }
      context.draw(Image(decorative: image, scale: 1).interpolation(.high), in: frame)
    }
  }

  private func cameraControls(cam: CameraTransform, availableWidth: CGFloat) -> some View {
    let buttonWidth: CGFloat = availableWidth > 116 ? 28 : 24
    let horizontalPadding: CGFloat = availableWidth > 116 ? 6 : 4

    return HStack(spacing: 2) {
      CameraFramingButton(
        systemImage: "minus",
        width: buttonWidth,
        height: 26,
        helpText: "Zoom out",
        accessibilityLabel: "Zoom out camera"
      ) {
        change(-0.1)
      }
      .disabled(cam.scale <= 1)

      if availableWidth > 156 {
        Text(String(format: "%.1f×", cam.scale))
          .monospacedDigit()
          .frame(minWidth: 36)
          .allowsHitTesting(false)
      }

      CameraFramingButton(
        systemImage: "plus",
        width: buttonWidth,
        height: 26,
        helpText: "Zoom in",
        accessibilityLabel: "Zoom in camera"
      ) {
        change(0.1)
      }
      .disabled(cam.scale >= 3)

      Divider()
        .frame(height: 14)
        .overlay(Color.white.opacity(0.22))
        .padding(.horizontal, 2)
        .allowsHitTesting(false)

      CameraFramingButton(
        systemImage: "arrow.counterclockwise",
        width: buttonWidth,
        height: 26,
        helpText: "Reset framing",
        accessibilityLabel: "Reset camera framing"
      ) {
        state.cameraTransform = CameraTransform(mirrored: cam.mirrored)
      }
    }
    .font(.system(size: 11, weight: .semibold))
    .foregroundStyle(.white)
    .padding(.horizontal, horizontalPadding)
    .padding(.vertical, 4)
    .background {
      // Absorb pointer drags on non-button chrome so clicks/drags on the bar never pan the camera underneath.
      Capsule()
        .fill(Color.black.opacity(0.74))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in })
    }
  }

  private func change(_ delta: CGFloat) {
    state.cameraTransform.scale = min(3, max(1, ((state.cameraTransform.scale + delta) * 10).rounded() / 10))
  }
}

private struct CameraFramingButton: View {
  let systemImage: String
  let width: CGFloat
  let height: CGFloat
  let helpText: String
  let accessibilityLabel: String
  let action: () -> Void

  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Color.white.opacity(isEnabled ? 1.0 : 0.35))
        .frame(width: width, height: height)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isHovered && isEnabled ? Color.white.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(StudioRectButtonStyle(cornerRadius: 6, pressedFill: Color.white.opacity(0.26)))
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    .help(helpText)
    .accessibilityLabel(accessibilityLabel)
  }
}
