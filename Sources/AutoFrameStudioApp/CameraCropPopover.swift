import CoreGraphics
import FrameCore
import SwiftUI

/// Interactive camera source-crop popover with live preview, dimmed outside mask,
/// rule-of-thirds guides, 8 draggable handles, interior pan, and aspect presets.
@MainActor
struct CameraCropPopover: View {
  let sourceImage: CGImage?
  let mirrored: Bool
  let crop: CameraSourceCrop
  let sourceSize: CGSize
  let onLiveChange: (CameraSourceCrop) -> Void
  let onCommit: (CameraSourceCrop) -> Void
  let onToggleMirror: (Bool) -> Void
  let onClose: () -> Void

  @State private var draftCrop: CameraSourceCrop
  @State private var dragStartRawCrop: CameraSourceCrop?
  @State private var panStartRawCrop: CameraSourceCrop?

  init(
    sourceImage: CGImage?,
    mirrored: Bool,
    crop: CameraSourceCrop,
    sourceSize: CGSize,
    onLiveChange: @escaping (CameraSourceCrop) -> Void,
    onCommit: @escaping (CameraSourceCrop) -> Void,
    onToggleMirror: @escaping (Bool) -> Void,
    onClose: @escaping () -> Void
  ) {
    self.sourceImage = sourceImage
    self.mirrored = mirrored
    self.crop = crop
    self.sourceSize = sourceSize
    self.onLiveChange = onLiveChange
    self.onCommit = onCommit
    self.onToggleMirror = onToggleMirror
    self.onClose = onClose
    _draftCrop = State(initialValue: crop)
  }

  private var effectiveSourceSize: CGSize {
    if let sourceImage, sourceImage.width > 0, sourceImage.height > 0 {
      return CGSize(width: sourceImage.width, height: sourceImage.height)
    }
    if sourceSize.width > 0, sourceSize.height > 0, sourceSize.width.isFinite, sourceSize.height.isFinite {
      return sourceSize
    }
    return CGSize(width: 1280, height: 720)
  }

  private var sourceAspect: CGFloat {
    effectiveSourceSize.width / max(1, effectiveSourceSize.height)
  }

  /// Converts a raw (unmirrored) source crop into the visual space displayed in the popover.
  private func visualCrop(from raw: CameraSourceCrop) -> CameraSourceCrop {
    guard mirrored else { return raw }
    let r = raw.normalizedRect
    return CameraSourceCrop(
      x: 1.0 - r.minX - r.width,
      y: r.minY,
      width: r.width,
      height: r.height,
      aspect: raw.aspect
    )
  }

  /// Converts a visual crop (displayed in the popover) back into raw unmirrored source space.
  private func rawCrop(from visual: CameraSourceCrop) -> CameraSourceCrop {
    guard mirrored else { return visual }
    let v = visual.normalizedRect
    return CameraSourceCrop(
      x: 1.0 - v.minX - v.width,
      y: v.minY,
      width: v.width,
      height: v.height,
      aspect: visual.aspect
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      header
      cropCanvas
      aspectPills
      footerControls
    }
    .padding(16)
    .frame(width: 420)
    .background(AppTheme.sidebarBackground)
    .preferredColorScheme(.dark)
    .onChange(of: crop) { _, incoming in
      if dragStartRawCrop == nil && panStartRawCrop == nil {
        draftCrop = incoming
      }
    }
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline) {
      Text("Crop camera")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)
      Spacer()
      Text("\(Int((draftCrop.width * 100).rounded()))% × \(Int((draftCrop.height * 100).rounded()))%")
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(AppTheme.textSecondary)
    }
  }

  private var cropCanvas: some View {
    let boxHeight: CGFloat = min(250, max(170, 388 / max(0.5, sourceAspect)))

    return GeometryReader { geo in
      let fitted = CameraPlacementGeometry.fittedVideoRect(canvasSize: effectiveSourceSize, in: geo.size)
      let vis = visualCrop(from: draftCrop).normalizedRect
      let cropRect = CGRect(
        x: fitted.minX + vis.minX * fitted.width,
        y: fitted.minY + vis.minY * fitted.height,
        width: vis.width * fitted.width,
        height: vis.height * fitted.height
      )

      ZStack(alignment: .topLeading) {
        // Live camera still or clean studio fallback frame.
        Group {
          if let sourceImage {
            Image(decorative: sourceImage, scale: 1)
              .resizable()
              .scaleEffect(x: mirrored ? -1 : 1, y: 1)
          } else {
            ZStack {
              AppTheme.surface
              VStack(spacing: 6) {
                Image(systemName: "video")
                  .font(.system(size: 20))
                  .foregroundStyle(AppTheme.textMuted)
                Text("Camera frame preview")
                  .font(.system(size: 11))
                  .foregroundStyle(AppTheme.textMuted)
              }
            }
          }
        }
        .frame(width: fitted.width, height: fitted.height)
        .position(x: fitted.midX, y: fitted.midY)

        // Dimmed mask outside the crop rectangle.
        CropOutsideMaskShape(outer: fitted, inner: cropRect)
          .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
          .allowsHitTesting(false)

        // Interior pan surface (placed underneath handles so handles always win hits).
        Rectangle()
          .fill(Color.clear)
          .contentShape(Rectangle())
          .frame(width: max(8, cropRect.width), height: max(8, cropRect.height))
          .position(x: cropRect.midX, y: cropRect.midY)
          .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("CameraCropCanvasSpace"))
              .onChanged { value in
                guard fitted.width > 1, fitted.height > 1 else { return }
                let startRaw = panStartRawCrop ?? draftCrop
                panStartRawCrop = startRaw
                let deltaNorm = CGSize(
                  width: value.translation.width / fitted.width,
                  height: value.translation.height / fitted.height
                )
                let updatedVis = visualCrop(from: startRaw).panned(by: deltaNorm)
                let updatedRaw = rawCrop(from: updatedVis)
                draftCrop = updatedRaw
                onLiveChange(updatedRaw)
              }
              .onEnded { _ in
                guard panStartRawCrop != nil else { return }
                panStartRawCrop = nil
                onCommit(draftCrop)
              }
          )

        // Rule-of-thirds lines inside the crop rectangle.
        RuleOfThirdsLines(rect: cropRect)
          .stroke(Color.white.opacity(0.30), lineWidth: 1)
          .allowsHitTesting(false)

        // Accent crop border.
        Rectangle()
          .strokeBorder(AppTheme.accent, lineWidth: 2)
          .frame(width: cropRect.width, height: cropRect.height)
          .position(x: cropRect.midX, y: cropRect.midY)
          .allowsHitTesting(false)

        // 8 draggable handles.
        ForEach(CropHandle.allCases, id: \.self) { handle in
          cropHandleView(handle: handle, cropRect: cropRect, fitted: fitted)
        }
      }
      .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
      .coordinateSpace(name: "CameraCropCanvasSpace")
    }
    .frame(height: boxHeight)
    .background(Color.black.opacity(0.5))
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
  }

  @ViewBuilder
  private func cropHandleView(handle: CropHandle, cropRect: CGRect, fitted: CGRect) -> some View {
    let pt = handlePosition(handle, in: cropRect)
    let isHorizontalEdge = handle == .top || handle == .bottom
    let isVerticalEdge = handle == .left || handle == .right

    ZStack {
      if isHorizontalEdge {
        Capsule()
          .fill(AppTheme.accent)
          .overlay(Capsule().strokeBorder(Color.black.opacity(0.65), lineWidth: 1))
          .frame(width: 22, height: 6)
      } else if isVerticalEdge {
        Capsule()
          .fill(AppTheme.accent)
          .overlay(Capsule().strokeBorder(Color.black.opacity(0.65), lineWidth: 1))
          .frame(width: 6, height: 22)
      } else {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
          .fill(AppTheme.accent)
          .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
          .frame(width: 11, height: 11)
      }
    }
    .frame(width: 24, height: 24)
    .contentShape(Rectangle())
    .position(x: pt.x, y: pt.y)
    .gesture(
      DragGesture(minimumDistance: 0, coordinateSpace: .named("CameraCropCanvasSpace"))
        .onChanged { value in
          guard fitted.width > 1, fitted.height > 1 else { return }
          let startRaw = dragStartRawCrop ?? draftCrop
          dragStartRawCrop = startRaw
          let deltaNorm = CGSize(
            width: value.translation.width / fitted.width,
            height: value.translation.height / fitted.height
          )
          let updatedVis = visualCrop(from: startRaw).resized(
            handle: handle,
            deltaNormalized: deltaNorm,
            sourceSize: effectiveSourceSize
          )
          let updatedRaw = rawCrop(from: updatedVis)
          draftCrop = updatedRaw
          onLiveChange(updatedRaw)
        }
        .onEnded { _ in
          guard dragStartRawCrop != nil else { return }
          dragStartRawCrop = nil
          onCommit(draftCrop)
        }
    )
    .accessibilityLabel("Crop handle \(handle.rawValue)")
  }

  private func handlePosition(_ handle: CropHandle, in rect: CGRect) -> CGPoint {
    switch handle {
    case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
    case .top: CGPoint(x: rect.midX, y: rect.minY)
    case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
    case .right: CGPoint(x: rect.maxX, y: rect.midY)
    case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
    case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
    case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
    case .left: CGPoint(x: rect.minX, y: rect.midY)
    }
  }

  private var aspectPills: some View {
    HStack(spacing: 6) {
      ForEach(CameraCropAspect.allCases, id: \.self) { aspect in
        let selected = draftCrop.aspect == aspect
        Button {
          let updatedVis = visualCrop(from: draftCrop).fittedToAspect(aspect, sourceSize: effectiveSourceSize)
          let updatedRaw = rawCrop(from: updatedVis)
          draftCrop = updatedRaw
          onCommit(updatedRaw)
        } label: {
          Text(aspect.displayName)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(selected ? AppTheme.accentForeground : AppTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? AppTheme.accent : AppTheme.surface)
                .overlay(
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(selected ? Color.clear : AppTheme.border, lineWidth: 1)
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }

  private var footerControls: some View {
    HStack(spacing: 10) {
      Toggle(
        "Mirror",
        isOn: Binding(
          get: { mirrored },
          set: { onToggleMirror($0) }
        )
      )
      .toggleStyle(StudioSwitch())
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(AppTheme.textPrimary)
      .fixedSize()

      Spacer()

      Button("Reset crop") {
        draftCrop = .full
        onCommit(.full)
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))
      .disabled(draftCrop.isFull)

      Button("Done") {
        onClose()
      }
      .buttonStyle(AccentButtonStyle(compact: true))
    }
  }
}

private struct CropOutsideMaskShape: Shape {
  let outer: CGRect
  let inner: CGRect

  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.addRect(outer)
    path.addRect(inner)
    return path
  }
}

private struct RuleOfThirdsLines: Shape {
  let rect: CGRect

  func path(in bounds: CGRect) -> Path {
    var path = Path()
    guard rect.width > 12, rect.height > 12 else { return path }
    for i in 1...2 {
      let frac = CGFloat(i) / 3.0
      let x = rect.minX + rect.width * frac
      path.move(to: CGPoint(x: x, y: rect.minY))
      path.addLine(to: CGPoint(x: x, y: rect.maxY))
      let y = rect.minY + rect.height * frac
      path.move(to: CGPoint(x: rect.minX, y: y))
      path.addLine(to: CGPoint(x: rect.maxX, y: y))
    }
    return path
  }
}
