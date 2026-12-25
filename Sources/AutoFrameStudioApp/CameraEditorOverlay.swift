import AppKit
import FrameCore
import SwiftUI

/// Interactive overlay placed directly over the preview viewport for free-drag and arrow-key
/// positioning of the floating camera overlay (zero forced snapping).
@MainActor
struct CameraEditorOverlay: View {
  let canvasSize: CGSize
  let bubble: CameraBubble
  let overlayStyle: CameraOverlayStyle
  let sourceCrop: CameraSourceCrop
  let cameraSourceSize: CGSize
  let explicitCanvasRect: CGRect?
  let isSelected: Bool
  let isCustomZoomPreview: Bool
  let onSelect: () -> Void
  let onDeselect: () -> Void
  let onDragChanged: (CameraBubble) -> Void
  let onDragEnded: (CameraBubble) -> Void
  let onNudge: (CGSize, Bool) -> Void

  private struct DragSession {
    let initialBubble: CameraBubble
    let grabOffset: CGSize
    let overlaySizeInCanvas: CGSize
    var didMove: Bool
  }

  @State private var dragSession: DragSession?
  @State private var draftBubble: CameraBubble?
  @State private var isHovered: Bool = false
  @State private var keyMonitorView = CameraOverlayKeyMonitorView()

  init(
    canvasSize: CGSize,
    bubble: CameraBubble,
    overlayStyle: CameraOverlayStyle,
    sourceCrop: CameraSourceCrop,
    cameraSourceSize: CGSize = CGSize(width: 1280, height: 720),
    explicitCanvasRect: CGRect? = nil,
    isSelected: Bool,
    isCustomZoomPreview: Bool = false,
    onSelect: @escaping () -> Void,
    onDeselect: @escaping () -> Void = {},
    onDragChanged: @escaping (CameraBubble) -> Void,
    onDragEnded: @escaping (CameraBubble) -> Void,
    onNudge: @escaping (CGSize, Bool) -> Void
  ) {
    self.canvasSize = canvasSize
    self.bubble = bubble
    self.overlayStyle = overlayStyle
    self.sourceCrop = sourceCrop
    self.cameraSourceSize = cameraSourceSize
    self.explicitCanvasRect = explicitCanvasRect
    self.isSelected = isSelected
    self.isCustomZoomPreview = isCustomZoomPreview
    self.onSelect = onSelect
    self.onDeselect = onDeselect
    self.onDragChanged = onDragChanged
    self.onDragEnded = onDragEnded
    self.onNudge = onNudge
  }

  private func resolvedCanvasRect(for activeBubble: CameraBubble) -> CGRect {
    if draftBubble == nil, let explicit = explicitCanvasRect, explicit.width > 0, explicit.height > 0 {
      return explicit
    }
    return CameraPlacementGeometry.overlayFrame(
      for: activeBubble,
      style: overlayStyle,
      sourceCrop: sourceCrop,
      cameraSourceSize: cameraSourceSize,
      in: canvasSize
    )
  }

  var body: some View {
    GeometryReader { geo in
      let videoRect = CameraPlacementGeometry.fittedVideoRect(canvasSize: canvasSize, in: geo.size)
      let activeBubble = draftBubble ?? bubble
      let canvasRect = resolvedCanvasRect(for: activeBubble)
      let containerRect = CameraPlacementGeometry.canvasToContainer(
        canvasRect,
        videoRect: videoRect,
        canvasSize: canvasSize
      )
      let isEditable = videoRect.width > 1
        && videoRect.height > 1
        && containerRect.width > 2
        && containerRect.height > 2

      ZStack(alignment: .topLeading) {
        if isEditable {
          cameraTarget(containerRect: containerRect, videoRect: videoRect)
            .position(x: containerRect.midX, y: containerRect.midY)

          if isCustomZoomPreview {
            zoomedPreviewBadge(containerRect: containerRect, videoRect: videoRect)
          }
        }
      }
      .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
      .coordinateSpace(name: "CameraEditorOverlaySpace")
      .background(
        CameraOverlayKeyMonitor(
          view: keyMonitorView,
          isSelected: isSelected,
          isEditable: isEditable,
          canvasSize: canvasSize,
          onNudge: onNudge,
          onDeselect: onDeselect
        )
      )
    }
  }

  @ViewBuilder
  private func cameraTarget(containerRect: CGRect, videoRect: CGRect) -> some View {
    let shape = CameraOverlayOutlineShape(style: overlayStyle)
    let isDragging = dragSession != nil
    let showOutline = isSelected || isHovered || isDragging || isCustomZoomPreview
    let strokeStyle = isCustomZoomPreview
      ? StrokeStyle(lineWidth: isSelected || isDragging ? 2 : 1.5, dash: [5, 4])
      : StrokeStyle(lineWidth: isSelected || isDragging ? 2 : 1.25)

    ZStack {
      shape
        .fill(Color.clear)
        .overlay {
          if showOutline {
            shape
              .strokeBorder(
                AppTheme.accent.opacity(isSelected || isDragging || isCustomZoomPreview ? 0.95 : 0.65),
                style: strokeStyle
              )
              .shadow(color: Color.black.opacity(0.55), radius: 2, x: 0, y: 1)
          }
        }

      if isSelected || isDragging || isCustomZoomPreview {
        indicatorDots(for: containerRect.size)
          .allowsHitTesting(false)
      }
    }
    .frame(width: containerRect.width, height: containerRect.height)
    .contentShape(shape)
    .onHover { hovering in
      isHovered = hovering
    }
    .gesture(
      DragGesture(minimumDistance: 0, coordinateSpace: .named("CameraEditorOverlaySpace"))
        .onChanged { value in
          if dragSession == nil {
            let startCanvasRect: CGRect
            if let explicit = explicitCanvasRect, explicit.width > 0, explicit.height > 0 {
              startCanvasRect = explicit
            } else {
              startCanvasRect = CameraPlacementGeometry.overlayFrame(
                for: bubble,
                style: overlayStyle,
                sourceCrop: sourceCrop,
                cameraSourceSize: cameraSourceSize,
                in: canvasSize
              )
            }
            let startContainerRect = CameraPlacementGeometry.canvasToContainer(
              startCanvasRect,
              videoRect: videoRect,
              canvasSize: canvasSize
            )
            let grabOffset = CGSize(
              width: value.startLocation.x - startContainerRect.minX,
              height: value.startLocation.y - startContainerRect.minY
            )
            dragSession = DragSession(
              initialBubble: bubble,
              grabOffset: grabOffset,
              overlaySizeInCanvas: startCanvasRect.size,
              didMove: false
            )
            keyMonitorView.resignTextInputIfNeeded()
            onSelect()
          }

          guard var session = dragSession else { return }
          let distance = hypot(value.translation.width, value.translation.height)
          if distance >= 1.5 || session.didMove {
            session.didMove = true
            dragSession = session
            let updated = CameraPlacementGeometry.draggedBubble(
              from: session.initialBubble,
              grabOffsetInContainer: session.grabOffset,
              pointerInContainer: value.location,
              overlaySizeInCanvas: session.overlaySizeInCanvas,
              videoRect: videoRect,
              canvasSize: canvasSize
            )
            draftBubble = updated
            onDragChanged(updated)
          }
        }
        .onEnded { value in
          defer {
            dragSession = nil
            draftBubble = nil
            keyMonitorView.resignTextInputIfNeeded()
          }
          guard let session = dragSession, session.didMove else { return }
          let finalBubble = CameraPlacementGeometry.draggedBubble(
            from: session.initialBubble,
            grabOffsetInContainer: session.grabOffset,
            pointerInContainer: value.location,
            overlaySizeInCanvas: session.overlaySizeInCanvas,
            videoRect: videoRect,
            canvasSize: canvasSize
          )
          onDragEnded(finalBubble)
        }
    )
    .accessibilityLabel(isCustomZoomPreview ? "Zoomed camera position" : "Camera overlay")
    .accessibilityHint("Drag to move camera or use arrow keys when selected")
  }

  @ViewBuilder
  private func indicatorDots(for size: CGSize) -> some View {
    let dotSize: CGFloat = 7
    let points: [CGPoint] = {
      switch overlayStyle.shape {
      case .circle:
        return [
          CGPoint(x: size.width * 0.5, y: 0),
          CGPoint(x: size.width, y: size.height * 0.5),
          CGPoint(x: size.width * 0.5, y: size.height),
          CGPoint(x: 0, y: size.height * 0.5),
        ]
      case .roundedRectangle, .rectangle:
        return [
          CGPoint(x: 0, y: 0),
          CGPoint(x: size.width, y: 0),
          CGPoint(x: size.width, y: size.height),
          CGPoint(x: 0, y: size.height),
        ]
      }
    }()

    ZStack(alignment: .topLeading) {
      ForEach(Array(points.enumerated()), id: \.offset) { _, pt in
        Circle()
          .fill(AppTheme.accent)
          .overlay(Circle().strokeBorder(Color.black.opacity(0.65), lineWidth: 1))
          .frame(width: dotSize, height: dotSize)
          .position(x: pt.x, y: pt.y)
      }
    }
    .frame(width: size.width, height: size.height)
  }

  private func zoomedPreviewBadge(containerRect: CGRect, videoRect: CGRect) -> some View {
    let placeBelow = containerRect.minY - videoRect.minY < 28
    let badgeY = placeBelow ? containerRect.maxY + 14 : containerRect.minY - 14
    let clampedX = min(max(videoRect.minX + 64, containerRect.midX), max(videoRect.minX + 64, videoRect.maxX - 64))
    let clampedY = min(max(videoRect.minY + 14, badgeY), max(videoRect.minY + 14, videoRect.maxY - 14))

    return Text("Zoomed position")
      .font(.system(size: 10, weight: .semibold))
      .foregroundStyle(AppTheme.accent)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(
        Capsule()
          .fill(Color.black.opacity(0.78))
          .overlay(Capsule().strokeBorder(AppTheme.accent.opacity(0.6), lineWidth: 1))
      )
      .position(x: clampedX, y: clampedY)
      .allowsHitTesting(false)
  }
}

private struct CameraOverlayOutlineShape: InsettableShape {
  let style: CameraOverlayStyle
  var insetAmount: CGFloat = 0

  func inset(by amount: CGFloat) -> Self {
    var copy = self
    copy.insetAmount += amount
    return copy
  }

  func path(in rect: CGRect) -> Path {
    let target = rect.insetBy(dx: insetAmount, dy: insetAmount)
    guard target.width > 0, target.height > 0 else { return Path() }
    switch style.shape {
    case .circle:
      return Circle().path(in: target)
    case .rectangle:
      return Rectangle().path(in: target)
    case .roundedRectangle:
      let baseMin = min(rect.width, rect.height)
      let radius = max(0, min(min(target.width, target.height) * 0.5, baseMin * style.cornerRadius - insetAmount))
      return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: target)
    }
  }
}

/// Deterministic AppKit local key monitor for post-click / post-drag arrow nudging and Esc deselect.
/// Enforces 6 strict guards so text inputs, timeline Delete, Space, shortcuts, and Cinema Esc pass through cleanly.
@MainActor
final class CameraOverlayKeyMonitorView: NSView {
  var isSelected: Bool = false
  var isEditable: Bool = false
  var canvasSize: CGSize = CGSize(width: 1920, height: 1080)
  var onNudge: ((CGSize, Bool) -> Void)?
  var onDeselect: (() -> Void)?

  nonisolated(unsafe) private var keyMonitor: Any?

  override var acceptsFirstResponder: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      installMonitorIfNeeded()
    } else {
      removeMonitor()
    }
  }

  func installMonitorIfNeeded() {
    guard keyMonitor == nil else { return }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      let consumed = MainActor.assumeIsolated {
        guard let self else { return false }
        return self.handleKeyDown(event)
      }
      return consumed ? nil : event
    }
  }

  func removeMonitor() {
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
      keyMonitor = nil
    }
  }

  deinit {
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
    }
  }

  func resignTextInputIfNeeded() {
    guard let window, let responder = window.firstResponder else { return }
    if Self.isTextInputResponder(responder) {
      window.makeFirstResponder(nil)
    }
  }

  private func handleKeyDown(_ event: NSEvent) -> Bool {
    // Guard 1: Event belongs to the overlay's host key window.
    guard let hostWindow = self.window,
      hostWindow.isKeyWindow,
      event.window === hostWindow
    else { return false }

    // Guard 2: Overlay must be selected.
    guard isSelected else { return false }

    // Guard 3: Overlay is visible and editable with non-empty geometry.
    guard isEditable, !isHiddenOrHasHiddenAncestor,
      canvasSize.width > 1, canvasSize.height > 1
    else { return false }

    // Guard 4: Active firstResponder is NOT a text-input responder.
    if let responder = hostWindow.firstResponder, Self.isTextInputResponder(responder) {
      return false
    }

    // Guard 5: Reject .command and .control while ALLOWING .numericPad and .function
    // (macOS automatically sets .numericPad and .function on arrow keys).
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard !modifiers.contains(.command), !modifiers.contains(.control) else {
      return false
    }

    // Guard 6: Match ONLY arrow keys (123-126) and Esc (53). Pass all other keys through unchanged.
    if event.keyCode == 53 {
      guard !modifiers.contains(.option), !modifiers.contains(.shift) else {
        return false
      }
      onDeselect?()
      return true
    }

    let dx: CGFloat
    let dy: CGFloat
    switch event.keyCode {
    case 123: // Left arrow
      dx = -1; dy = 0
    case 124: // Right arrow
      dx = 1; dy = 0
    case 125: // Down arrow
      dx = 0; dy = 1
    case 126: // Up arrow
      dx = 0; dy = -1
    default:
      return false
    }

    let minDim = min(canvasSize.width, canvasSize.height)
    let unit = minDim > 0 && minDim.isFinite ? (minDim / 1080.0) : 1.0
    let step: CGFloat
    if modifiers.contains(.shift) {
      step = 24.0 * unit
    } else if modifiers.contains(.option) {
      step = 1.0 * unit
    } else {
      step = 4.0 * unit
    }

    onNudge?(CGSize(width: dx * step, height: dy * step), event.isARepeat)
    return true
  }

  private static func isTextInputResponder(_ responder: NSResponder) -> Bool {
    if responder is NSTextView || responder is NSTextField || responder is NSText {
      return true
    }
    if let view = responder as? NSView {
      var current: NSView? = view
      while let v = current {
        if v is NSTextView || v is NSTextField || v is NSText {
          return true
        }
        current = v.superview
      }
    }
    return false
  }
}

private struct CameraOverlayKeyMonitor: NSViewRepresentable {
  let view: CameraOverlayKeyMonitorView
  let isSelected: Bool
  let isEditable: Bool
  let canvasSize: CGSize
  let onNudge: (CGSize, Bool) -> Void
  let onDeselect: () -> Void

  func makeNSView(context: Context) -> CameraOverlayKeyMonitorView {
    view.isSelected = isSelected
    view.isEditable = isEditable
    view.canvasSize = canvasSize
    view.onNudge = onNudge
    view.onDeselect = onDeselect
    if view.window != nil {
      view.installMonitorIfNeeded()
    }
    return view
  }

  func updateNSView(_ nsView: CameraOverlayKeyMonitorView, context: Context) {
    nsView.isSelected = isSelected
    nsView.isEditable = isEditable
    nsView.canvasSize = canvasSize
    nsView.onNudge = onNudge
    nsView.onDeselect = onDeselect
    if nsView.window != nil {
      nsView.installMonitorIfNeeded()
    }
  }

  static func dismantleNSView(_ nsView: CameraOverlayKeyMonitorView, coordinator: ()) {
    nsView.removeMonitor()
    nsView.onNudge = nil
    nsView.onDeselect = nil
    nsView.isSelected = false
    nsView.isEditable = false
  }
}
