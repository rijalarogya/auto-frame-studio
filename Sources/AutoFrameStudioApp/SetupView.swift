import AppKit
import AVFoundation
import FrameCore
import FrameEngine
import SwiftUI

private func openPrivacy(_ key: String) {
  if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + key) {
    NSWorkspace.shared.open(url)
  }
}

struct SetupView: View {
  @Bindable var state: StudioState
  let onToggleGuide: () -> Void
  let onStartRecording: () -> Void
  let onOpenLibrary: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      VStack(spacing: 14) {
        HStack(spacing: 10) {
          Button(action: onOpenLibrary) {
            Label("Recordings", systemImage: "folder")
          }
          .buttonStyle(.plain)
          Spacer()
          HStack(spacing: 3) {
            sourceButton(.autoFrame, "viewfinder")
            sourceButton(.window, "macwindow")
            sourceButton(.entireScreen, "display")
          }
          .padding(4)
          .background(AppTheme.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 11))
          Spacer()
          ViewThatFits(in: .horizontal) {
            Text(state.matchesSource ? state.aspectLabel : (state.orientation == .vertical ? "9:16" : "16:9"))
              .font(.system(size: 12, weight: .medium).monospacedDigit())
              .fixedSize()
              .help(state.aspectLabel)
            Color.clear.frame(width: 0, height: 0)
          }.layoutPriority(-1)
        }
        .foregroundStyle(AppTheme.textSecondary)
        CompositionPreview(state: state)
      }
      .padding(.horizontal, 26)
      .padding(.top, 20)
      .padding(.bottom, 26)
      .background(AppTheme.windowBackground)

      Divider()
      VStack(spacing: 0) {
        ScrollView {
          VStack(spacing: 17) {
            VStack(spacing: 13) {
              if !state.matchesSource {
                HStack(spacing: 4) {
                  orientation(.vertical, "Vertical", "rectangle.portrait")
                  orientation(.horizontal, "Horizontal", "rectangle")
                }
                .padding(4)
                .background(AppTheme.windowBackground, in: RoundedRectangle(cornerRadius: 10))
              } else if state.captureMode == .entireScreen && state.displays.count == 1 {
                rowLabel(state.selectedDisplay.name, "display").frame(maxWidth: .infinity, alignment: .leading)
              }
              if state.showsCircle && (state.preview.needsSource || state.preview.displayStandby) {
                Button(action: state.chooseSource) {
                  let window = state.captureMode == .window
                  Label(window ? "Choose window" : (state.preview.displayStandby ? "Change display" : "Choose display"),
                        systemImage: window ? "macwindow" : "display").frame(maxWidth: .infinity)
                }
                .buttonStyle(StudioSecondaryButtonStyle(compact: true))
                .disabled(state.requestingMedia)
              } else if state.captureMode == .window {
                if state.preview.shared != nil {
                  Button(action: state.chooseSource) {
                    Label(state.selectedWindow?.name ?? "Change window", systemImage: "macwindow")
                      .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
                  }
                  .buttonStyle(StudioSecondaryButtonStyle(compact: true))
                  .help("Change window")
                } else if !state.preview.needsSource {
                  WindowPicker(state: state)
                }
              } else if state.displays.count > 1 && state.preview.shared == nil && !state.preview.needsSource {
                Picker("Display", selection: $state.selectedDisplayID) {
                  ForEach(state.displays, id: \.id) { Text($0.name).tag($0.id) }
                }
              }
              if state.cameraEnabled && state.captureMode != .autoFrame {
                HStack(spacing: 4) {
                  ForEach([true, false], id: \.self) { circle in
                    let selected = state.useCircle == circle
                    Button { state.useCircle = circle } label: {
                      Label(circle ? "Circle" : "Split", systemImage: circle ? "circle" :
                        (state.orientation == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1"))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.textSecondary)
                        .background(selected ? AppTheme.accentMuted : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                  }
                }
                .padding(4)
                .background(AppTheme.windowBackground, in: RoundedRectangle(cornerRadius: 10))
              }
              if state.showsCircle {
                VStack(spacing: 6) {
                  HStack {
                    Text("Circle size")
                    Spacer()
                    Text(state.bubble.size, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                  }
                  Slider(value: $state.bubble.size, in: 0.15...0.55)
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Circle size")
                  Text("Drag the circle in the preview to move it.")
                    .font(.caption).foregroundStyle(AppTheme.textSecondary)
                }
              } else if state.cameraEnabled {
                VStack(spacing: 6) {
                  HStack {
                    let percent = Int((state.screenFraction * 100).rounded())
                    Text("Screen \(percent)%")
                    Spacer()
                    Text("Camera \(100 - percent)%").foregroundStyle(AppTheme.textSecondary)
                  }
                  .monospacedDigit()
                  Slider(
                    value: $state.screenFraction,
                    in: state.activeSplitFractionRange,
                    onEditingChanged: { editing in
                      state.setAdjustingScreenFraction(editing)
                    }
                  )
                  .id(state.captureMode == .autoFrame)
                  .accessibilityLabel("Screen share")
                }
              }
            }
            Divider()
            VStack(spacing: 13) {
              setting("Camera", "video", $state.cameraEnabled)
              if state.cameraEnabled {
                devicePicker("Camera", devices: state.cameras, selection: $state.cameraID)
                if state.showsCircle, let error = state.preview.camera.error {
                  Text(error).font(.caption)
                  Button(state.preview.camera.denied ? "Camera settings" : "Restart camera") {
                    if state.preview.camera.denied { openPrivacy("Camera") }
                    else { state.previewRefresh += 1 }
                  }
                }
              }
              setting("Microphone", "mic", $state.microphoneEnabled)
              if state.microphoneEnabled {
                devicePicker("Microphone", devices: state.microphones, selection: $state.microphoneID)
                if state.micAccess != .authorized {
                  switch state.micAccess {
                  case .notDetermined:
                    Button("Allow microphone") { Task { await state.requestInputs() } }
                      .disabled(state.requestingMedia)
                  case .restricted:
                    Text("Microphone access is restricted. Turn off Microphone to continue.")
                  default:
                    Text("Allow access in Settings or turn off Microphone.")
                      .fixedSize(horizontal: false, vertical: true)
                    Button("Microphone settings") { openPrivacy("Microphone") }
                  }
                }
              }
              if state.preview.displayStandby {
                setting("Record floating controls", "pip", $state.includeFloatingMonitor)
                  .help("The system picker includes windows on the captured display. Leave off for a clean screen (controls live in ● REC in the menu bar, your other display if connected, or the Dock).")
              }
              setting("System audio", "speaker.wave.2", $state.systemAudioEnabled)
            }
            Divider()
            VStack(spacing: 13) {
              setting("Show pointer", "cursorarrow", $state.showsPointer)
              setting("Highlight clicks", "circle.dotted", $state.showsClicks)
              setting("Zoom on click", "cursorarrow.click.2", $state.zoomOnClick)
              if state.zoomOnClick {
                HStack {
                  Button {
                    state.testZoom += 1
                  } label: {
                    Image(systemName: "play.circle").font(.system(size: 16))
                  }
                  .buttonStyle(.plain)
                  .help("Preview zoom")
                  .accessibilityLabel("Preview zoom")
                  Slider(value: $state.zoomStrength, in: 1.2...2.5, step: 0.1)
                    .accessibilityLabel("Zoom strength")
                  Text(String(format: "%.1f×", state.zoomStrength)).monospacedDigit()
                }
              }
              HStack {
                rowLabel("Countdown", "timer")
                Spacer()
                Menu {
                  ForEach([0, 3, 5], id: \.self) { seconds in
                    Button(seconds == 0 ? "Off" : "\(seconds) seconds") { state.countdownSeconds = seconds }
                  }
                } label: {
                  HStack(spacing: 10) {
                    Text(state.countdownSeconds == 0 ? "Off" : "\(state.countdownSeconds) seconds")
                    Image(systemName: "chevron.down").font(.caption2)
                  }
                  .padding(.horizontal, 8)
                  .frame(height: 26)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(AppTheme.textSecondary)
              }
            }
          }
          .padding(.horizontal, 22)
          .padding(.vertical, 18)
        }
        if let message = state.statusMessage {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
              .foregroundStyle(AppTheme.warning)
              .padding(.top, 2)
            Text(message)
              .font(.callout)
              .foregroundStyle(AppTheme.warning)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(AppTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.warning.opacity(0.35)))
          .padding(.horizontal, 22)
          .padding(.top, 8)
        }
        Button(action: onStartRecording) {
          Label("Start recording", systemImage: "record.circle.fill")
            .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(AccentButtonStyle())
        .disabled(!state.readyToRecord)
        .opacity(state.readyToRecord ? 1 : 0.5)
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
      }
      .font(.system(size: 13, weight: .medium))
      .frame(width: 304)
      .background(AppTheme.sidebarBackground)
    }
    .tint(AppTheme.accent)
    .foregroundStyle(AppTheme.textPrimary)
    .onDisappear { state.setAdjustingScreenFraction(false) }
  }

  private func sourceButton(_ mode: CaptureMode, _ symbol: String) -> some View {
    let selected = state.captureMode == mode
    return Button {
      state.statusMessage = nil
      state.captureMode = mode
      if mode == .autoFrame { onToggleGuide() }
      // Only explicit source controls open the system picker.
      else if mode == .window, !state.preview.needsSource, state.preview.shared == nil { state.screenRefresh += 1 }
    } label: {
      HStack(spacing: 7) {
        Image(systemName: symbol)
          .foregroundStyle(mode == .autoFrame || selected ? AppTheme.accent : AppTheme.textSecondary)
        Text(mode.displayName)
      }
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(selected ? AppTheme.accent : AppTheme.textSecondary)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .background(selected ? AppTheme.accentMuted : Color.clear, in: RoundedRectangle(cornerRadius: 8))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .help(mode == .autoFrame ? "Open the desktop frame" : mode.displayName)
  }

  private func devicePicker(_ label: String, devices: [AVCaptureDevice], selection: Binding<String?>) -> some View {
    Menu {
      ForEach(devices, id: \.uniqueID) { device in
        Button { selection.wrappedValue = device.uniqueID } label: {
          if selection.wrappedValue == device.uniqueID {
            Label(device.localizedName, systemImage: "checkmark")
          } else {
            Text(device.localizedName)
          }
        }
      }
    } label: {
      HStack(spacing: 12) {
        Text(devices.first(where: { $0.uniqueID == selection.wrappedValue })?.localizedName ?? "System default")
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
        Image(systemName: "chevron.down").font(.caption2).foregroundStyle(AppTheme.textSecondary)
      }
      .padding(.horizontal, 12)
      .frame(height: 34)
      .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .font(.system(size: 12, weight: .medium))
    .accessibilityLabel(label + " device")
    .padding(.top, -8)
  }

  private func rowLabel(_ title: String, _ icon: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: icon).frame(width: 18).foregroundStyle(AppTheme.textSecondary)
      Text(title)
    }
  }

  private func setting(_ title: String, _ icon: String, _ selection: Binding<Bool>) -> some View {
    HStack {
      rowLabel(title, icon)
      Spacer()
      Toggle(title, isOn: selection).toggleStyle(StudioSwitch(label: false)).controlSize(.small)
    }
  }

  private func orientation(_ orientation: Orientation, _ title: String, _ icon: String) -> some View {
    let selected = state.orientation == orientation
    return Button { state.orientation = orientation } label: {
      Label(title, systemImage: icon)
        .frame(maxWidth: .infinity, minHeight: 32)
        .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
        .background(selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct WindowPicker: View {
  @Bindable var state: StudioState

  var body: some View {
    HStack(spacing: 10) {
      Menu {
        ForEach(state.preview.windows) { window in
          Button {
            state.selectedWindow = window
            state.screenRefresh += 1
          } label: {
            if state.selectedWindow?.id == window.id {
              Label(window.name, systemImage: "checkmark")
            } else { Text(window.name) }
          }
        }
      } label: {
        HStack(spacing: 10) {
          Image(systemName: "macwindow")
          Text(state.selectedWindow?.name ?? "Choose a window").lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 0)
          Image(systemName: "chevron.down").font(.caption2)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
      }
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .disabled(state.preview.windows.isEmpty)
      Button { state.screenRefresh += 1 } label: { Image(systemName: "arrow.clockwise") }
        .buttonStyle(.plain)
        .help("Refresh available windows")
    }
  }
}

struct CompositionPreview: View {
  @Bindable var state: StudioState
  var compact = false

  var body: some View {
    GeometryReader { proxy in
      let canvas = state.canvasSize
      let scale = min(proxy.size.width / canvas.width, proxy.size.height / canvas.height)
      let width = canvas.width * scale
      let height = canvas.height * scale
      if width > 0, height > 0 {
        previewContent(canvas: canvas, scale: scale, width: width, height: height)
          .frame(width: width, height: height, alignment: .topLeading)
          .coordinateSpace(name: "canvas")
          .clipShape(RoundedRectangle(cornerRadius: compact ? 5 : 12))
          .overlay(RoundedRectangle(cornerRadius: compact ? 5 : 12).strokeBorder(.white.opacity(0.12)))
          .shadow(color: .black.opacity(0.3), radius: compact ? 0 : 18, y: 6)
          .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
      }
    }
  }

  @ViewBuilder
  private func previewContent(canvas: CGSize, scale: CGFloat, width: CGFloat, height: CGFloat) -> some View {
    if state.showsCircle {
      ZStack(alignment: .topLeading) {
        PreviewSurface(source: state.preview.screen, camera: false, compact: compact, state: state)
          .frame(width: width, height: height)
          .clipped()
        MovableCamera(state: state, size: CGSize(width: width, height: height))
      }
    } else if state.captureMode != .autoFrame && state.cameraEnabled {
      balancedSplitPreview(canvas: canvas, scale: scale, width: width, height: height)
    } else if let layout = state.currentLayout {
      ZStack(alignment: .topLeading) {
        pane(state.preview.screen, rect: layout.screen, scale: scale, camera: false)
        if let camera = layout.camera {
          pane(state.preview.camera, rect: camera, scale: scale, camera: true)
          if !compact {
            let vertical = state.orientation == .vertical
            Capsule().fill(.white)
              .frame(width: vertical ? 32 : 6, height: vertical ? 6 : 32)
              .shadow(color: .black.opacity(0.65), radius: 3)
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
              .position(x: vertical ? width / 2 : layout.screen.maxX * scale,
                        y: vertical ? layout.screen.maxY * scale : height / 2)
              .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { value in
                state.setAdjustingScreenFraction(true)
                state.screenFraction = vertical ? value.location.y / max(1, height) : value.location.x / max(1, width)
              }.onEnded { _ in
                state.setAdjustingScreenFraction(false)
              })
              .help("Drag to resize")
          }
        }
      }
    }
  }

  private var screenSourceAspectSize: CGSize {
    if let img = state.preview.screen.image, img.width > 0, img.height > 0 {
      return CGSize(width: img.width, height: img.height)
    }
    if state.captureMode == .window, let frame = state.selectedWindow?.frame,
       frame.width > 0, frame.height > 0 {
      return frame.size
    }
    let bounds = state.selectedDisplay.bounds.size
    return (bounds.width > 0 && bounds.height > 0) ? bounds : CGSize(width: 16, height: 9)
  }

  private var cameraSourceAspectSize: CGSize {
    if let img = state.preview.camera.image, img.width > 0, img.height > 0 {
      return CGSize(width: img.width, height: img.height)
    }
    return CGSize(width: 1280, height: 720)
  }

  @ViewBuilder
  private func balancedSplitPreview(canvas: CGSize, scale: CGFloat, width: CGFloat, height: CGFloat) -> some View {
    let cameraShare = 1.0 - state.screenFraction
    let stageRect = CompositionSettings.balancedSplitDefault(splitCameraShare: cameraShare).stageRect(in: canvas)
    let screenAspect = screenSourceAspectSize
    let cameraAspect = cameraSourceAspectSize
    let split = SplitStageGeometry.solve(
      canvasSize: canvas,
      stageRect: stageRect,
      screenSourceSize: screenAspect,
      cameraSourceSize: cameraAspect,
      cameraShare: cameraShare,
      cameraFirst: false,
      isHiddenBackground: false,
      cornerRadiusRef1080: CompositionSettings.visibleChromeCornerRadius
    )
    let cardRadius = split.cardCornerRadius * scale
    let isVertical = split.orientation == .vertical
    let cardShape = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)

    ZStack(alignment: .topLeading) {
      SonomaMeadowPreviewBackdrop(portrait: canvas.height > canvas.width)
        .frame(width: width, height: height)

      // Pass 1: card shadows underneath so adjacent cards never darken each other.
      cardShape
        .fill(Color.black.opacity(0.95))
        .padding(1)
        .frame(width: split.screenRect.width * scale, height: split.screenRect.height * scale)
        .shadow(color: .black.opacity(compact ? 0.25 : 0.42), radius: compact ? 3 : 12, y: compact ? 1 : 5)
        .offset(x: split.screenRect.minX * scale, y: split.screenRect.minY * scale)
        .allowsHitTesting(false)
      cardShape
        .fill(Color.black.opacity(0.95))
        .padding(1)
        .frame(width: split.cameraRect.width * scale, height: split.cameraRect.height * scale)
        .shadow(color: .black.opacity(compact ? 0.25 : 0.42), radius: compact ? 3 : 12, y: compact ? 1 : 5)
        .offset(x: split.cameraRect.minX * scale, y: split.cameraRect.minY * scale)
        .allowsHitTesting(false)

      // Pass 2: rounded cards on top.
      balancedCard(state.preview.screen, rect: split.screenRect, scale: scale, cornerRadius: cardRadius, camera: false)
      balancedCard(state.preview.camera, rect: split.cameraRect, scale: scale, cornerRadius: cardRadius, camera: true)

      if !compact {
        let handleX = isVertical
          ? split.screenRect.midX * scale
          : ((split.screenRect.maxX + split.cameraRect.minX) * 0.5) * scale
        let handleY = isVertical
          ? ((split.screenRect.maxY + split.cameraRect.minY) * 0.5) * scale
          : split.screenRect.midY * scale

        Capsule()
          .fill(.white)
          .frame(width: isVertical ? 32 : 6, height: isVertical ? 6 : 32)
          .shadow(color: .black.opacity(0.65), radius: 3)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
          .position(x: handleX, y: handleY)
          .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
              .onChanged { value in
                state.setAdjustingScreenFraction(true)
                let minShare = CompositionSettings.splitCameraShareRange.lowerBound
                let maxShare = CompositionSettings.splitCameraShareRange.upperBound
                let minCamSplit = SplitStageGeometry.solve(
                  canvasSize: canvas,
                  stageRect: stageRect,
                  screenSourceSize: screenAspect,
                  cameraSourceSize: cameraAspect,
                  cameraShare: minShare,
                  cameraFirst: false,
                  isHiddenBackground: false,
                  cornerRadiusRef1080: CompositionSettings.visibleChromeCornerRadius
                )
                let maxCamSplit = SplitStageGeometry.solve(
                  canvasSize: canvas,
                  stageRect: stageRect,
                  screenSourceSize: screenAspect,
                  cameraSourceSize: cameraAspect,
                  cameraShare: maxShare,
                  cameraFirst: false,
                  isHiddenBackground: false,
                  cornerRadiusRef1080: CompositionSettings.visibleChromeCornerRadius
                )
                let range = state.activeSplitFractionRange
                if isVertical {
                  let yMin = ((maxCamSplit.screenRect.maxY + maxCamSplit.cameraRect.minY) * 0.5) * scale
                  let yMax = ((minCamSplit.screenRect.maxY + minCamSplit.cameraRect.minY) * 0.5) * scale
                  if yMax - yMin > 1 {
                    let u = min(1, max(0, (value.location.y - yMin) / (yMax - yMin)))
                    state.screenFraction = range.lowerBound + u * (range.upperBound - range.lowerBound)
                  } else {
                    state.screenFraction = value.location.y / max(1, height)
                  }
                } else {
                  let xMin = ((maxCamSplit.screenRect.maxX + maxCamSplit.cameraRect.minX) * 0.5) * scale
                  let xMax = ((minCamSplit.screenRect.maxX + minCamSplit.cameraRect.minX) * 0.5) * scale
                  if xMax - xMin > 1 {
                    let u = min(1, max(0, (value.location.x - xMin) / (xMax - xMin)))
                    state.screenFraction = range.lowerBound + u * (range.upperBound - range.lowerBound)
                  } else {
                    state.screenFraction = value.location.x / max(1, width)
                  }
                }
              }
              .onEnded { _ in
                state.setAdjustingScreenFraction(false)
              }
          )
          .help("Drag to resize")
      }
    }
  }

  private func balancedCard(
    _ source: PreviewPane,
    rect: CGRect,
    scale: CGFloat,
    cornerRadius: CGFloat,
    camera: Bool
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    return PreviewSurface(source: source, camera: camera, compact: compact, state: state)
      .frame(width: rect.width * scale, height: rect.height * scale)
      .clipShape(shape)
      .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
      .offset(x: rect.minX * scale, y: rect.minY * scale)
  }

  private func pane(_ source: PreviewPane, rect: CGRect, scale: CGFloat, camera: Bool) -> some View {
    PreviewSurface(source: source, camera: camera, compact: compact, state: state)
      .frame(width: rect.width * scale, height: rect.height * scale)
      .clipped()
      .offset(x: rect.minX * scale, y: rect.minY * scale)
  }
}

private struct SonomaMeadowPreviewBackdrop: View {
  let portrait: Bool
  @State private var wallpaper: CGImage?

  var body: some View {
    AppTheme.windowBackground
      .overlay {
        if let wallpaper {
          Image(decorative: wallpaper, scale: 1).resizable()
        }
      }
      .task(id: portrait) {
        // Match the editor without rendering a new wallpaper on every window resize.
        let size = portrait ? CGSize(width: 540, height: 960) : CGSize(width: 960, height: 540)
        let image = await Task.detached(priority: .userInitiated) {
          CompositionRenderer.wallpaperThumbnail(preset: .sonomaMeadow, size: size)
        }.value
        guard !Task.isCancelled else { return }
        wallpaper = image
      }
  }
}

// Keep the gesture in a fixed coordinate space even as the camera moves.
// Reuse CameraPlacementGeometry so grab offset is preserved with zero snapping.
private struct MovableCamera: View {
  @Bindable var state: StudioState
  let size: CGSize
  @Environment(\.displayScale) private var displayScale
  @State private var dragStart: (bubble: CameraBubble, grabOffset: CGSize)?
  @State private var draftBubble: CameraBubble?

  private func snap(_ value: CGFloat) -> CGFloat {
    let scale = max(1, displayScale)
    return (value * scale).rounded() / scale
  }

  var body: some View {
    let activeBubble = draftBubble ?? state.bubble
    let videoRect = CGRect(origin: .zero, size: size)
    let rect = activeBubble.frame(in: size)
    let scale = max(1, displayScale)
    let snappedW = snap(rect.width)
    let snappedH = snap(rect.height)
    let maxX = max(0, floor((size.width - snappedW) * scale) / scale)
    let maxY = max(0, floor((size.height - snappedH) * scale) / scale)
    let snappedX = min(maxX, max(0, snap(rect.minX)))
    let snappedY = min(maxY, max(0, snap(rect.minY)))

    if snappedW > 1, snappedH > 1 {
      Color.clear
        .background {
          Circle()
            .fill(Color.black.opacity(0.95))
            .padding(1)
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            .allowsHitTesting(false)
        }
        .overlay {
          PreviewSurface(source: state.preview.camera, camera: true, compact: true, state: state, circular: true)
            .allowsHitTesting(false)
        }
        .overlay {
          Circle()
            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
            .allowsHitTesting(false)
        }
        .frame(width: snappedW, height: snappedH)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
          .onChanged { event in
            let start: (bubble: CameraBubble, grabOffset: CGSize)
            if let existing = dragStart {
              start = existing
            } else {
              let initial = state.bubble
              let startRect = initial.frame(in: size)
              let offset = CGSize(
                width: event.startLocation.x - startRect.minX,
                height: event.startLocation.y - startRect.minY
              )
              start = (initial, offset)
              dragStart = start
            }
            draftBubble = CameraPlacementGeometry.draggedBubble(
              from: start.bubble,
              grabOffsetInContainer: start.grabOffset,
              pointerInContainer: event.location,
              overlaySizeInCanvas: start.bubble.frame(in: size).size,
              videoRect: videoRect,
              canvasSize: size
            )
          }
          .onEnded { event in
            defer {
              dragStart = nil
              draftBubble = nil
            }
            guard let start = dragStart else { return }
            state.bubble = CameraPlacementGeometry.draggedBubble(
              from: start.bubble,
              grabOffsetInContainer: start.grabOffset,
              pointerInContainer: event.location,
              overlaySizeInCanvas: start.bubble.frame(in: size).size,
              videoRect: videoRect,
              canvasSize: size
            )
          })
        .help("Drag to move the camera")
        .offset(x: snappedX, y: snappedY)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .transaction { $0.animation = nil }
    }
  }
}

private struct PreviewSurface: View {
  let source: PreviewPane
  let camera: Bool
  let compact: Bool
  let state: StudioState
  var circular: Bool = false

  @State private var demoStart: Date?
  @State private var demoFocus = CGPoint(x: 0.64, y: 0.4)

  var body: some View {
    if camera && circular {
      if let image = source.image {
        FramedCamera(image: image, state: state, interactive: false, circular: true)
      } else if let error = source.error {
        ZStack {
          Circle().fill(AppTheme.windowBackground)
          Image(systemName: "video.slash").help(error)
        }
      } else {
        ZStack {
          Circle().fill(AppTheme.windowBackground)
          ProgressView().controlSize(.small)
        }
      }
    } else {
      ZStack {
        AppTheme.windowBackground
        if let image = source.image {
          GeometryReader { geo in
            if camera {
              FramedCamera(image: image, state: state, interactive: !compact && !source.isDark, circular: false)
                .overlay {
                  if source.isDark && !compact {
                    ViewThatFits {
                      VStack(spacing: 8) {
                        Text("Check the lens cover or lighting")
                          .font(.callout).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        cameraOptions
                      }.padding(8)
                      cameraOptions
                      Menu { cameraActions } label: { Image(systemName: "video.badge.ellipsis") }
                        .fixedSize().accessibilityLabel("Camera options")
                    }
                    .help("The camera feed is nearly black. The preview updates automatically.")
                  }
                }
            } else {
              screen(image, size: geo.size)
            }
          }
        } else if !camera && (state.preview.needsSource || state.preview.displayStandby) {
          if compact {
            Image(systemName: "display")
          } else if state.preview.displayStandby {
            standbyOverlay
          } else {
            let window = state.captureMode == .window
            VStack(spacing: 12) {
              if !state.showsCircle {
                Button(action: state.chooseSource) {
                  Label(window ? "Choose window" : "Choose display",
                        systemImage: window ? "macwindow" : "display")
                }
                .buttonStyle(StudioSecondaryButtonStyle(compact: true))
                .disabled(state.requestingMedia)
              } else {
                Image(systemName: window ? "macwindow" : "display")
                  .font(.title).foregroundStyle(AppTheme.textSecondary)
              }
              if state.preview.canRetryDirectAccess {
                Button("Retry preview") { state.retryScreenPreview() }
                  .disabled(state.requestingMedia)
              }
            }
            .multilineTextAlignment(.center).padding(8)
          }
        } else if let error = source.error {
          if compact {
            Image(systemName: camera ? "video.slash" : "display").help(error)
          } else if !camera && state.captureMode == .window && state.selectedWindow == nil && !state.preview.windows.isEmpty && !state.preview.needsSource {
            WindowPicker(state: state).frame(maxWidth: 250).padding(14)
          } else {
            VStack(spacing: 10) {
              Text(error).multilineTextAlignment(.center).font(.callout)
              HStack {
                if camera && state.cameraAccess == .notDetermined {
                  Button("Allow camera") { Task { await state.requestInputs() } }
                    .disabled(state.requestingMedia)
                } else {
                  Button("Retry") {
                    if camera { retryCamera() } else { state.screenRefresh += 1 }
                  }
                  if camera && source.denied {
                    Button("Settings") { openPrivacy("Camera") }
                  }
                }
              }
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
            }.padding(8)
          }
        } else {
          ProgressView().controlSize(.small)
        }
      }
    }
  }

  private var standbyOverlay: some View {
    VStack(spacing: 0) {
      Spacer(minLength: state.showsCircle ? 16 : 8)
      VStack(spacing: 10) {
        Text(state.selectedDisplay.name)
          .font(.headline)
        Text(standbyControlMessage)
          .font(.callout)
          .foregroundStyle(AppTheme.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: 340)
        VStack(spacing: 8) {
          if !state.showsCircle {
            Button(action: state.chooseSource) {
              Label("Change display", systemImage: "display")
            }
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))
            .disabled(state.requestingMedia)
          }
          Button(action: state.manageScreenAccess) {
            Label("Enable invisible controls (Screen Recording Access)", systemImage: "eye.slash")
              .multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)
          }
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          .disabled(state.requestingMedia)
          .help("Grant Screen Recording Access so Studio can automatically exclude floating camera and stop controls from Entire Screen recordings.")
          if state.preview.canRetryDirectAccess {
            Button("Retry preview") { state.retryScreenPreview() }
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
              .disabled(state.requestingMedia)
          }
        }
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .background(AppTheme.sidebarBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AppTheme.border))
      .padding(.horizontal, 12)
      Spacer(minLength: state.showsCircle ? 84 : 8)
      if state.showsCircle {
        Spacer(minLength: 0)
      }
    }
  }

  private var standbyControlMessage: String {
    if state.includeFloatingMonitor {
      return "Floating camera and stop controls will stay on screen and appear in the recording."
    }
    if state.displays.count > 1 {
      return "Clean screen capture. Camera and stop controls will appear on your other display and in ● REC in the menu bar."
    }
    return "Clean screen capture. Pause or stop from ● REC in the menu bar, or click Auto Frame Studio in the Dock."
  }

  private var cameraOptions: some View {
    Menu("Camera options") { cameraActions }.fixedSize()
  }

  @ViewBuilder private var cameraActions: some View {
    ForEach(state.cameras.filter { $0.uniqueID != state.cameraID }, id: \.uniqueID) { device in
      Button(device.localizedName) { state.cameraID = device.uniqueID }
    }
    Button("Restart camera") { retryCamera() }
    Button("Turn camera off") { state.cameraEnabled = false }
  }

  private func retryCamera() {
    state.refreshPermissions()
    state.preview.stopCamera()
    state.previewRefresh += 1
  }

  private func screen(_ image: CGImage, size: CGSize) -> some View {
    let fit = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
    let w = state.captureMode == .autoFrame ? size.width : CGFloat(image.width) * fit
    let h = state.captureMode == .autoFrame ? size.height : CGFloat(image.height) * fit
    return TimelineView(.animation(minimumInterval: 1.0/60, paused: demoStart == nil)) { tick in
      let t = demoStart.map { max(0, tick.date.timeIntervalSince($0)) } ?? 3
      let click = ClickEvent(timestamp: 0.3944, normalizedX: demoFocus.x, normalizedY: demoFocus.y)
      let zoom = ZoomEvaluator.buildSegments(from: [click], strength: state.zoomStrength)
      let crop = ZoomEvaluator.normalizedViewport(at: t, segments: zoom)
      ZStack(alignment: .topLeading) {
        Image(decorative: image, scale: 1).resizable()
          .frame(width: w / crop.width, height: h / crop.height)
          .offset(x: -crop.minX * w / crop.width, y: -crop.minY * h / crop.height)
        if t >= click.timestamp && t < click.timestamp + 0.38 && state.showsClicks {
          let age = t - click.timestamp
          let radius = max(10, min(w, h) * 0.036) / crop.width
          Circle().fill(RadialGradient(colors: [AppTheme.accent, .clear], center: .center,
                                       startRadius: radius * 0.28, endRadius: radius))
            .frame(width: 2 * radius, height: 2 * radius)
            .opacity(0.46 * (1 - age / 0.38))
            .position(x: (demoFocus.x - crop.minX) * w / crop.width, y: (demoFocus.y - crop.minY) * h / crop.height)
        }
      }
      .frame(width: w, height: h, alignment: .topLeading)
      .clipped()
      .contentShape(Rectangle())
      .onTapGesture { point in
        guard state.zoomOnClick, !compact else { return }
        demoFocus = CGPoint(x: point.x / max(w, 1), y: point.y / max(h, 1))
        demoStart = Date()
      }
    }
    .position(x: size.width/2, y: size.height/2)
    .onChange(of: state.testZoom) { _, _ in
      if !compact { demoFocus = CGPoint(x: 0.64, y: 0.4); demoStart = Date() }
    }
    .task(id: demoStart) {
      guard demoStart != nil else { return }
      do { try await Task.sleep(for: .seconds(2.3)); demoStart = nil } catch {}
    }
  }
}
