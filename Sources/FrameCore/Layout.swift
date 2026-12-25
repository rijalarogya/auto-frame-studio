import CoreGraphics
import Foundation

public enum Orientation: Sendable { case vertical, horizontal }
public enum FrameError: Error, Equatable {
  case invalidCanvas, invalidSplit, invalidArea, invalidScale, outsideDisplay, noRoom
}

extension CGRect {
  fileprivate var usable: Bool {
    size.width > 0 && size.height > 0 && [minX, minY, maxX, maxY].allSatisfy(\.isFinite)
  }
}

/// Top-left origin. Panes use output pixels. Desktop rectangles use logical points.
public struct FrameLayout: Sendable {
  public let screen: CGRect
  public let camera: CGRect?

  private init(screen: CGRect, camera: CGRect?) {
    self.screen = screen
    self.camera = camera
  }

  public func movingBubble(_ bubble: CameraBubble, in canvas: CGSize) -> Self {
    guard camera != nil else { return self }
    return Self(screen: CGRect(origin: .zero, size: canvas), camera: bubble.frame(in: canvas))
  }

  /// Replaces the floating camera rectangle with an arbitrary non-square overlay rect while keeping the screen full canvas.
  public func withFloatingCamera(_ cameraRect: CGRect, in canvas: CGSize) -> Self {
    guard cameraRect.usable, CGRect(origin: .zero, size: canvas).usable else { return self }
    return Self(screen: CGRect(origin: .zero, size: canvas), camera: cameraRect)
  }

  /// Partitions `stage` into contiguous screen and camera panes using the same rounding convention as `FrameLayout.init`.
  public static func splitPanes(
    in stage: CGRect,
    orientation: Orientation,
    screenFraction: CGFloat
  ) -> (screen: CGRect, camera: CGRect) {
    let length = orientation == .vertical ? stage.height : stage.width
    let rawSplit = (length * screenFraction).rounded()
    let split = min(max(1, length - 1), max(1, rawSplit))
    let panes = stage.divided(
      atDistance: split,
      from: orientation == .vertical ? .minYEdge : .minXEdge
    )
    return (screen: panes.slice, camera: panes.remainder)
  }

  public init(
    canvas: CGSize, orientation: Orientation, screenFraction: CGFloat,
    cameraEnabled: Bool = true, bubble: CameraBubble? = nil
  ) throws {
    let full = CGRect(origin: .zero, size: canvas)
    guard full.usable, canvas.width.rounded() == canvas.width,
      canvas.height.rounded() == canvas.height
    else { throw FrameError.invalidCanvas }
    guard cameraEnabled else {
      screen = full
      camera = nil
      return
    }
    if let bubble {
      screen = full
      camera = bubble.frame(in: canvas)
      return
    }
    let length = orientation == .vertical ? full.height : full.width
    let split = (length * screenFraction).rounded()
    guard split > 0 && split < length else { throw FrameError.invalidSplit }
    let panes = full.divided(
      atDistance: split, from: orientation == .vertical ? .minYEdge : .minXEdge)
    screen = panes.slice
    camera = panes.remainder
  }

  /// Largest centered guide in a rectangle already clear of controls.
  public func guide(in available: CGRect) throws -> CGRect {
    guard available.usable else { throw FrameError.invalidArea }
    let scale = min(available.width / screen.width, available.height / screen.height)
    let w = min(available.width, screen.width * scale)
    let h = min(available.height, screen.height * scale)
    return CGRect(
      x: available.minX + (available.width - w) / 2,
      y: available.minY + (available.height - h) / 2, width: w, height: h)
  }

  /// Work area excludes Dock and menu bar. Clearance includes the entire outline.
  public func placement(
    in work: CGRect, toolbar: CGSize, clearance: CGFloat = 6,
    gap: CGFloat = 10, center: CGPoint? = nil, sizeOption: GuideSizeOption = .largest
  ) throws -> Placement {
    guard work.usable, CGRect(origin: .zero, size: toolbar).usable,
      clearance.isFinite, clearance >= 0, gap.isFinite, gap >= 0
    else {
      throw FrameError.invalidArea
    }
    let safe = work.insetBy(dx: clearance, dy: clearance)
    guard safe.usable, safe.width >= toolbar.width, safe.height >= toolbar.height else {
      throw FrameError.noRoom
    }
    let target = center ?? CGPoint(x: safe.midX, y: safe.midY)
    guard target.x.isFinite && target.y.isFinite else { throw FrameError.invalidArea }
    func clamp(_ value: CGFloat, _ minValue: CGFloat, _ maxValue: CGFloat) -> CGFloat {
      min(maxValue, max(minValue, value))
    }
    // Decide the size first. A smaller frame can use space that was unavailable
    // to the largest one, including the opposite side of the controls.
    let sides: [CGRectEdge] = [.maxXEdge, .minXEdge, .minYEdge, .maxYEdge]
    let rooms = sides.compactMap { side -> (CGRectEdge, CGRect)? in
      let horizontal = side == .minXEdge || side == .maxXEdge
      let reserved = (horizontal ? toolbar.width : toolbar.height) + gap
      let room = safe.divided(atDistance: reserved, from: side).remainder
      return room.usable ? (side, room) : nil
    }
    func fit(_ area: CGRect) -> CGFloat {
      min(area.width / screen.width, area.height / screen.height)
    }
    guard let largest = rooms.map({ fit($0.1) }).max() else { throw FrameError.noRoom }
    var scale = largest * sizeOption.scaleMultiplier
    if sizeOption == .centered {
      // Reserve equal margins on both sides of the center, whichever axis fits best.
      let centered = rooms.map { _, room in
        min((2 * room.width - safe.width) / screen.width,
            (2 * room.height - safe.height) / screen.height)
      }.max() ?? 0
      if centered > 0 { scale = min(largest, centered) }
    }
    var best: Placement?
    var distance = CGFloat.infinity
    for (side, room) in rooms where fit(room) >= scale {
      var frame = CGRect(x: 0, y: 0, width: screen.width * scale, height: screen.height * scale)
      frame.origin = CGPoint(
        x: clamp(target.x - frame.width / 2, room.minX, room.maxX - frame.width),
        y: clamp(target.y - frame.height / 2, room.minY, room.maxY - frame.height))
      let delta = hypot(target.x - frame.midX, target.y - frame.midY)
      guard delta < distance else { continue }
      var x = clamp(frame.midX - toolbar.width / 2, safe.minX, safe.maxX - toolbar.width)
      var y = min(frame.minY, safe.maxY - toolbar.height)
      switch side {
      case .minXEdge: x = frame.minX - gap - toolbar.width
      case .maxXEdge: x = frame.maxX + gap
      case .minYEdge: y = frame.minY - gap - toolbar.height
      case .maxYEdge: y = frame.maxY + gap
      }
      best = Placement(guide: frame, toolbar: CGRect(origin: CGPoint(x: x, y: y), size: toolbar))
      distance = delta
    }
    guard let best else { throw FrameError.noRoom }
    return best
  }
}

public struct Placement: Sendable {
  public let guide: CGRect
  public let toolbar: CGRect
}

public enum Coordinates {
  public static func normalized(_ point: CGPoint, in guide: CGRect) -> CGPoint? {
    guard guide.usable, point.x >= guide.minX, point.x <= guide.maxX,
      point.y >= guide.minY, point.y <= guide.maxY
    else { return nil }
    return CGPoint(
      x: min(1, (point.x - guide.minX) / guide.width),
      y: min(1, (point.y - guide.minY) / guide.height))
  }

  public static func pixels(_ guide: CGRect, display: CGRect, scale: CGFloat) throws -> CGRect {
    guard guide.usable, display.usable else { throw FrameError.invalidArea }
    guard scale.isFinite && scale > 0 else { throw FrameError.invalidScale }
    guard display.contains(guide) else { throw FrameError.outsideDisplay }
    return CGRect(
      x: (guide.minX - display.minX) * scale, y: (guide.minY - display.minY) * scale,
      width: guide.width * scale, height: guide.height * scale)
  }
}

// MARK: - Balanced Dual-Card Split, Portrait Floating & Stage Transition Geometry

extension Orientation {
  /// Landscape and square canvases (`W >= H`) split horizontally; portrait canvases (`H > W`) stack vertically.
  public static func effectiveSplitOrientation(for canvasSize: CGSize) -> Orientation {
    canvasSize.height > canvasSize.width ? .vertical : .horizontal
  }
}

/// Balanced dual-card split layout with zero letterbox bars and uncropped screen aspect.
public struct SplitStageGeometry: Equatable, Sendable {
  public let orientation: Orientation
  public let screenRect: CGRect
  public let cameraRect: CGRect
  public let cardCornerRadius: CGFloat
  public let gap: CGFloat
  public let cameraFillsRemainingPortraitSpace: Bool

  public init(
    orientation: Orientation,
    screenRect: CGRect,
    cameraRect: CGRect,
    cardCornerRadius: CGFloat,
    gap: CGFloat,
    cameraFillsRemainingPortraitSpace: Bool
  ) {
    self.orientation = orientation
    self.screenRect = screenRect
    self.cameraRect = cameraRect
    self.cardCornerRadius = cardCornerRadius
    self.gap = gap
    self.cameraFillsRemainingPortraitSpace = cameraFillsRemainingPortraitSpace
  }

  public static func solve(
    canvasSize: CGSize,
    stageRect: CGRect,
    screenSourceSize: CGSize,
    cameraSourceSize: CGSize,
    cameraShare: CGFloat,
    cameraFirst: Bool,
    isHiddenBackground: Bool,
    cornerRadiusRef1080: CGFloat
  ) -> SplitStageGeometry {
    let safeStageX = stageRect.origin.x.isFinite ? stageRect.origin.x : 0
    let safeStageY = stageRect.origin.y.isFinite ? stageRect.origin.y : 0
    let safeStageW = stageRect.width.isFinite ? max(2, stageRect.width) : 2
    let safeStageH = stageRect.height.isFinite ? max(2, stageRect.height) : 2
    let safeStage = CGRect(x: safeStageX, y: safeStageY, width: safeStageW, height: safeStageH)

    let safeCanvasW = canvasSize.width.isFinite && canvasSize.width > 0 ? canvasSize.width : safeStageW
    let safeCanvasH = canvasSize.height.isFinite && canvasSize.height > 0 ? canvasSize.height : safeStageH
    let safeCanvas = CGSize(width: safeCanvasW, height: safeCanvasH)

    let orientation = Orientation.effectiveSplitOrientation(for: safeCanvas)
    let unit = min(safeCanvasW, safeCanvasH) / 1080.0
    let rawGap = isHiddenBackground ? 0 : (20.0 * unit).rounded()
    let axisExtent = orientation == .horizontal ? safeStageW : safeStageH
    let gap = min(max(0, axisExtent - 4), max(0, rawGap))
    let safeCornerRef = cornerRadiusRef1080.isFinite ? max(0, cornerRadiusRef1080) : 0
    let cardCornerRadius = isHiddenBackground ? 0 : max(0, safeCornerRef * unit)
    let share = CompositionSettings.clampSplitCameraShare(cameraShare)

    let srcAspect: CGFloat
    if screenSourceSize.width.isFinite, screenSourceSize.height.isFinite,
      screenSourceSize.width > 0, screenSourceSize.height > 0
    {
      srcAspect = screenSourceSize.width / screenSourceSize.height
    } else {
      srcAspect = 16.0 / 9.0
    }

    switch orientation {
    case .horizontal:
      let availW = max(2, safeStageW - gap)
      var scrW = availW * (1.0 - share)
      var camW = availW * share
      let idealH = scrW / srcAspect
      var cardH: CGFloat

      if idealH <= safeStageH {
        cardH = max(1, idealH)
      } else {
        cardH = safeStageH
        scrW = cardH * srcAspect
        camW = scrW * (share / max(1e-6, 1.0 - share))
        if scrW + camW > availW {
          let down = availW / max(1e-6, scrW + camW)
          scrW *= down
          camW *= down
          cardH = min(safeStageH, max(1, scrW / srcAspect))
        }
      }

      let totalW = scrW + gap + camW
      let startX = safeStage.minX + (safeStageW - totalW) * 0.5
      let startY = safeStage.minY + (safeStageH - cardH) * 0.5

      let screenRect: CGRect
      let cameraRect: CGRect
      if cameraFirst {
        cameraRect = CGRect(x: startX, y: startY, width: camW, height: cardH)
        screenRect = CGRect(x: startX + camW + gap, y: startY, width: scrW, height: cardH)
      } else {
        screenRect = CGRect(x: startX, y: startY, width: scrW, height: cardH)
        cameraRect = CGRect(x: startX + scrW + gap, y: startY, width: camW, height: cardH)
      }

      return SplitStageGeometry(
        orientation: .horizontal,
        screenRect: screenRect,
        cameraRect: cameraRect,
        cardCornerRadius: cardCornerRadius,
        gap: gap,
        cameraFillsRemainingPortraitSpace: false
      )

    case .vertical:
      let minCamBase = min(safeStageH * 0.25, safeStageW * 0.45)
      let minCamH = min(minCamBase, max(2, (safeStageH - gap) * 0.5))

      var scrW = safeStageW
      var scrH = scrW / srcAspect
      if scrH + gap + minCamH > safeStageH {
        scrH = max(2, safeStageH - gap - minCamH)
        scrW = min(safeStageW, max(2, scrH * srcAspect))
      }

      let remainingH = max(2, safeStageH - scrH - gap)
      let camW = safeStageW
      let camH: CGFloat
      let cameraFillsRemaining: Bool

      if isHiddenBackground {
        cameraFillsRemaining = true
        camH = remainingH
      } else {
        cameraFillsRemaining = false
        let minShare = CompositionSettings.splitCameraShareRange.lowerBound
        let maxShare = CompositionSettings.splitCameraShareRange.upperBound
        let t = min(1, max(0, (share - minShare) / max(1e-6, maxShare - minShare)))
        let minPortraitCamH = min(remainingH, max(safeStageW * 0.45, remainingH * 0.38))
        camH = minPortraitCamH + (remainingH - minPortraitCamH) * t
      }

      let totalH = scrH + gap + camH
      let startY = safeStage.minY + (safeStageH - totalH) * 0.5
      let scrX = safeStage.minX + (safeStageW - scrW) * 0.5
      let camX = safeStage.minX

      let screenRect: CGRect
      let cameraRect: CGRect
      if cameraFirst {
        cameraRect = CGRect(x: camX, y: startY, width: camW, height: camH)
        screenRect = CGRect(x: scrX, y: startY + camH + gap, width: scrW, height: scrH)
      } else {
        screenRect = CGRect(x: scrX, y: startY, width: scrW, height: scrH)
        cameraRect = CGRect(x: camX, y: startY + scrH + gap, width: camW, height: camH)
      }

      return SplitStageGeometry(
        orientation: .vertical,
        screenRect: screenRect,
        cameraRect: cameraRect,
        cardCornerRadius: cardCornerRadius,
        gap: gap,
        cameraFillsRemainingPortraitSpace: cameraFillsRemaining
      )
    }
  }
}

/// Uncropped screen framing for Floating layouts, including portrait upper-middle vertical bias.
public struct FloatingStageGeometry: Equatable, Sendable {
  public let screenRect: CGRect
  public let verticalBias: CGFloat

  public init(screenRect: CGRect, verticalBias: CGFloat) {
    self.screenRect = screenRect
    self.verticalBias = verticalBias
  }

  public static func solve(
    canvasSize: CGSize,
    stageRect: CGRect,
    screenSourceSize: CGSize,
    isPortraitBiasEnabled: Bool = true
  ) -> FloatingStageGeometry {
    guard stageRect.width.isFinite, stageRect.height.isFinite,
      stageRect.width > 0, stageRect.height > 0
    else {
      return FloatingStageGeometry(screenRect: stageRect, verticalBias: 0.50)
    }

    let fittedWidth: CGFloat
    let fittedHeight: CGFloat
    if screenSourceSize.width.isFinite, screenSourceSize.height.isFinite,
      screenSourceSize.width > 0, screenSourceSize.height > 0
    {
      let scale = min(stageRect.width / screenSourceSize.width, stageRect.height / screenSourceSize.height)
      fittedWidth = min(stageRect.width, max(1, screenSourceSize.width * scale))
      fittedHeight = min(stageRect.height, max(1, screenSourceSize.height * scale))
    } else {
      fittedWidth = stageRect.width
      fittedHeight = stageRect.height
    }

    let extraH = stageRect.height - fittedHeight
    let isPortrait = canvasSize.height > canvasSize.width
    let verticalBias: CGFloat = (isPortraitBiasEnabled && isPortrait && extraH > 1.0) ? 0.30 : 0.50
    let x = stageRect.minX + (stageRect.width - fittedWidth) * 0.5
    let y = stageRect.minY + extraH * verticalBias
    return FloatingStageGeometry(
      screenRect: CGRect(x: x, y: y, width: fittedWidth, height: fittedHeight),
      verticalBias: verticalBias
    )
  }

  /// Suggests a non-overlapping lower-margin portrait bubble placement when `current` overlaps `screenRect`.
  public static func suggestedPortraitBubble(
    from current: CameraBubble,
    canvasSize: CGSize,
    screenRect: CGRect,
    style: CameraOverlayStyle = .defaultCircle,
    sourceCrop: CameraSourceCrop = .full,
    cameraSourceSize: CGSize = CGSize(width: 1280, height: 720)
  ) -> CameraBubble {
    guard canvasSize.height > canvasSize.width,
      canvasSize.width > 0, canvasSize.height > 0,
      canvasSize.width.isFinite, canvasSize.height.isFinite
    else {
      return current
    }

    let currentFrame = CameraPlacementGeometry.overlayFrame(
      for: current,
      style: style,
      sourceCrop: sourceCrop,
      cameraSourceSize: cameraSourceSize,
      in: canvasSize
    )
    guard currentFrame.width > 0, currentFrame.height > 0,
      currentFrame.intersects(screenRect)
    else {
      return current
    }

    let lowerMargin = canvasSize.height - screenRect.maxY
    guard lowerMargin >= currentFrame.height * 0.65 else {
      return current
    }

    let travelH = canvasSize.height - currentFrame.height
    let desiredMinY = screenRect.maxY + (lowerMargin - currentFrame.height) * 0.5
    let clampedMinY = min(max(0, travelH), max(0, desiredMinY))
    let targetY = travelH > 0.001 ? min(1, max(0, clampedMinY / travelH)) : 0.5
    return CameraBubble(size: current.size, x: 0.5, y: targetY)
  }
}

/// Complete resolved frame geometry for screen and camera layers at a single timestamp.
public struct StageFrameLayout: Equatable, Sendable {
  public let screenRect: CGRect
  public let screenCornerRadius: CGFloat
  public let screenOpacity: Double
  public let cameraRect: CGRect?
  public let cameraOpacity: Double
  public let cameraIsFloating: Bool
  public let cameraShape: CameraShape
  public let cameraCornerRadius: CGFloat
  public let activeSplitOrientation: Orientation?
  public let isInteractiveFloatingTarget: Bool

  public init(
    screenRect: CGRect,
    screenCornerRadius: CGFloat,
    screenOpacity: Double = 1.0,
    cameraRect: CGRect?,
    cameraOpacity: Double,
    cameraIsFloating: Bool,
    cameraShape: CameraShape,
    cameraCornerRadius: CGFloat,
    activeSplitOrientation: Orientation?,
    isInteractiveFloatingTarget: Bool
  ) {
    self.screenRect = screenRect
    self.screenCornerRadius = screenCornerRadius
    self.screenOpacity = screenOpacity
    self.cameraRect = cameraRect
    self.cameraOpacity = cameraOpacity
    self.cameraIsFloating = cameraIsFloating
    self.cameraShape = cameraShape
    self.cameraCornerRadius = cameraCornerRadius
    self.activeSplitOrientation = activeSplitOrientation
    self.isInteractiveFloatingTarget = isInteractiveFloatingTarget
  }
}

/// Shared v2 stage layout solver for live preview, hit-testing, and export.
/// Uses the already-eased `zoomState.progress` once (zero double-easing).
public enum StageLayoutSolver {
  public static func solve(
    canvasSize: CGSize,
    stageRect: CGRect,
    screenSourceSize: CGSize,
    cameraSourceSize: CGSize,
    camera: CameraTransform,
    cameraEnabled: Bool,
    screenHidden: Bool = false,
    composition: CompositionSettings,
    zoomState: ZoomFrameState = .resting,
    zoomsEnabled: Bool = true,
    previewZoomTarget: Bool = false
  ) -> StageFrameLayout {
    let safeCanvasW = canvasSize.width.isFinite && canvasSize.width > 0 ? canvasSize.width : max(2, stageRect.width)
    let safeCanvasH = canvasSize.height.isFinite && canvasSize.height > 0 ? canvasSize.height : max(2, stageRect.height)
    let safeCanvas = CGSize(width: safeCanvasW, height: safeCanvasH)
    let unit = min(safeCanvasW, safeCanvasH) / 1080.0
    let isHiddenBackground = composition.background.isHidden
    let baseCardCornerRadius = isHiddenBackground ? 0 : max(0, composition.cornerRadius * unit)

    // Solo camera (screen hidden).
    if screenHidden {
      guard cameraEnabled else {
        return StageFrameLayout(
          screenRect: stageRect,
          screenCornerRadius: baseCardCornerRadius,
          screenOpacity: 0,
          cameraRect: nil,
          cameraOpacity: 0,
          cameraIsFloating: false,
          cameraShape: camera.overlayStyle.shape,
          cameraCornerRadius: 0,
          activeSplitOrientation: nil,
          isInteractiveFloatingTarget: false
        )
      }
      let shape = camera.overlayStyle.resolvedShape(isFloating: false, isHiddenBackground: isHiddenBackground)
      let camRadius = resolvedCameraCornerRadius(
        rect: stageRect,
        shape: shape,
        isFloating: false,
        isHiddenBackground: isHiddenBackground,
        overlayStyle: camera.overlayStyle,
        splitCardCornerRadius: baseCardCornerRadius
      )
      return StageFrameLayout(
        screenRect: stageRect,
        screenCornerRadius: baseCardCornerRadius,
        screenOpacity: 0,
        cameraRect: stageRect,
        cameraOpacity: 1.0,
        cameraIsFloating: false,
        cameraShape: shape,
        cameraCornerRadius: camRadius,
        activeSplitOrientation: nil,
        isInteractiveFloatingTarget: false
      )
    }

    // Screen-only (camera disabled).
    guard cameraEnabled else {
      let screenOnly = FloatingStageGeometry.solve(
        canvasSize: safeCanvas,
        stageRect: stageRect,
        screenSourceSize: screenSourceSize,
        isPortraitBiasEnabled: false
      )
      return StageFrameLayout(
        screenRect: screenOnly.screenRect,
        screenCornerRadius: baseCardCornerRadius,
        screenOpacity: 1.0,
        cameraRect: nil,
        cameraOpacity: 0,
        cameraIsFloating: false,
        cameraShape: camera.overlayStyle.shape,
        cameraCornerRadius: 0,
        activeSplitOrientation: nil,
        isInteractiveFloatingTarget: false
      )
    }

    let effectiveZoom = zoomsEnabled ? zoomState : .resting
    let p: CGFloat
    if !zoomsEnabled {
      p = 0
    } else if previewZoomTarget {
      p = 1
    } else {
      p = min(1, max(0, effectiveZoom.progress.isFinite ? effectiveZoom.progress : 0))
    }

    let resting = camera.resolvedRestingLayout
    let zoomed = camera.zoomCoordination.resolvedZoomedLayout(resting: resting)
    let baseBubble = camera.bubble ?? camera.savedFloatingBubble ?? CameraBubble()
    let floatingShape = camera.overlayStyle.resolvedShape(isFloating: true, isHiddenBackground: isHiddenBackground)
    let splitShape = camera.overlayStyle.resolvedShape(isFloating: false, isHiddenBackground: isHiddenBackground)

    func makeFloatingLayout(zoomProgress: CGFloat, applyCoordination: Bool, interactive: Bool) -> StageFrameLayout {
      let floatingStage = FloatingStageGeometry.solve(
        canvasSize: safeCanvas,
        stageRect: stageRect,
        screenSourceSize: screenSourceSize,
        isPortraitBiasEnabled: true
      )
      let coordinated: (bubble: CameraBubble, opacity: Double)
      if applyCoordination {
        coordinated = CameraPlacementGeometry.coordinatedBubble(
          resting: baseBubble,
          coordination: camera.zoomCoordination,
          zoomProgress: zoomProgress,
          zoomFocus: effectiveZoom.focusPoint,
          overlayStyle: camera.overlayStyle,
          sourceCrop: camera.sourceCrop,
          cameraSourceSize: cameraSourceSize,
          in: safeCanvas
        )
      } else {
        coordinated = (baseBubble, 1.0)
      }
      let camRect = CameraPlacementGeometry.overlayFrame(
        for: coordinated.bubble,
        style: camera.overlayStyle,
        sourceCrop: camera.sourceCrop,
        cameraSourceSize: cameraSourceSize,
        in: safeCanvas
      )
      let camRadius = resolvedCameraCornerRadius(
        rect: camRect,
        shape: floatingShape,
        isFloating: true,
        isHiddenBackground: isHiddenBackground,
        overlayStyle: camera.overlayStyle,
        splitCardCornerRadius: baseCardCornerRadius
      )
      return StageFrameLayout(
        screenRect: floatingStage.screenRect,
        screenCornerRadius: baseCardCornerRadius,
        screenOpacity: 1.0,
        cameraRect: camRect,
        cameraOpacity: coordinated.opacity,
        cameraIsFloating: true,
        cameraShape: floatingShape,
        cameraCornerRadius: camRadius,
        activeSplitOrientation: nil,
        isInteractiveFloatingTarget: interactive
      )
    }

    func makeSplitLayout(cameraFirst: Bool, opacity: Double = 1.0) -> StageFrameLayout {
      let split = SplitStageGeometry.solve(
        canvasSize: safeCanvas,
        stageRect: stageRect,
        screenSourceSize: screenSourceSize,
        cameraSourceSize: cameraSourceSize,
        cameraShare: composition.resolvedSplitCameraShare,
        cameraFirst: cameraFirst,
        isHiddenBackground: isHiddenBackground,
        cornerRadiusRef1080: composition.cornerRadius
      )
      let camRadius = resolvedCameraCornerRadius(
        rect: split.cameraRect,
        shape: splitShape,
        isFloating: false,
        isHiddenBackground: isHiddenBackground,
        overlayStyle: camera.overlayStyle,
        splitCardCornerRadius: split.cardCornerRadius
      )
      return StageFrameLayout(
        screenRect: split.screenRect,
        screenCornerRadius: split.cardCornerRadius,
        screenOpacity: opacity,
        cameraRect: split.cameraRect,
        cameraOpacity: opacity,
        cameraIsFloating: false,
        cameraShape: splitShape,
        cameraCornerRadius: camRadius,
        activeSplitOrientation: split.orientation,
        isInteractiveFloatingTarget: false
      )
    }

    switch (resting, zoomed) {
    // 1. Floating -> Floating
    case (.floating, .floating):
      return makeFloatingLayout(zoomProgress: p, applyCoordination: true, interactive: true)

    // 2. Split(X) -> Split(X) (same side)
    case (.splitScreenFirst, .splitScreenFirst):
      return makeSplitLayout(cameraFirst: false)
    case (.splitCameraFirst, .splitCameraFirst):
      return makeSplitLayout(cameraFirst: true)

    // 3. Floating -> Split(X)
    case (.floating, .splitScreenFirst), (.floating, .splitCameraFirst):
      let start = makeFloatingLayout(zoomProgress: 0, applyCoordination: false, interactive: true)
      if p <= 0.0001 { return start }
      let end = makeSplitLayout(cameraFirst: zoomed == .splitCameraFirst)
      if p >= 0.9999 { return end }
      let screenRect = lerpRect(start.screenRect, end.screenRect, p)
      let cameraRect = lerpRect(start.cameraRect ?? end.cameraRect ?? .zero, end.cameraRect ?? .zero, p)
      let maxCamRadius = max(0, min(cameraRect.width, cameraRect.height) * 0.5)
      let cameraRadius = min(maxCamRadius, max(0, lerp(start.cameraCornerRadius, end.cameraCornerRadius, p)))
      return StageFrameLayout(
        screenRect: screenRect,
        screenCornerRadius: lerp(start.screenCornerRadius, end.screenCornerRadius, p),
        screenOpacity: 1.0,
        cameraRect: cameraRect,
        cameraOpacity: 1.0,
        cameraIsFloating: p < 0.5,
        cameraShape: p < 0.5 ? start.cameraShape : end.cameraShape,
        cameraCornerRadius: cameraRadius,
        activeSplitOrientation: p >= 0.5 ? end.activeSplitOrientation : nil,
        isInteractiveFloatingTarget: false
      )

    // 4. Split(X) -> Floating
    case (.splitScreenFirst, .floating), (.splitCameraFirst, .floating):
      let start = makeSplitLayout(cameraFirst: resting == .splitCameraFirst)
      if p <= 0.0001 { return start }
      let end = makeFloatingLayout(zoomProgress: p, applyCoordination: true, interactive: true)
      if p >= 0.9999 { return end }
      let screenRect = lerpRect(start.screenRect, end.screenRect, p)
      let cameraRect = lerpRect(start.cameraRect ?? .zero, end.cameraRect ?? start.cameraRect ?? .zero, p)
      let maxCamRadius = max(0, min(cameraRect.width, cameraRect.height) * 0.5)
      let cameraRadius = min(maxCamRadius, max(0, lerp(start.cameraCornerRadius, end.cameraCornerRadius, p)))
      let blendedOpacity = 1.0 + (end.cameraOpacity - 1.0) * Double(p)
      return StageFrameLayout(
        screenRect: screenRect,
        screenCornerRadius: lerp(start.screenCornerRadius, end.screenCornerRadius, p),
        screenOpacity: 1.0,
        cameraRect: cameraRect,
        cameraOpacity: blendedOpacity,
        cameraIsFloating: p >= 0.5,
        cameraShape: p >= 0.5 ? end.cameraShape : start.cameraShape,
        cameraCornerRadius: cameraRadius,
        activeSplitOrientation: p < 0.5 ? start.activeSplitOrientation : nil,
        isInteractiveFloatingTarget: false
      )

    // 5. Floating -> Hidden
    case (.floating, .hidden):
      let start = makeFloatingLayout(zoomProgress: 0, applyCoordination: false, interactive: true)
      if p <= 0.0001 { return start }
      let settled = FloatingStageGeometry.solve(
        canvasSize: safeCanvas,
        stageRect: stageRect,
        screenSourceSize: screenSourceSize,
        isPortraitBiasEnabled: false
      )
      if p >= 0.999 {
        return StageFrameLayout(
          screenRect: settled.screenRect,
          screenCornerRadius: baseCardCornerRadius,
          screenOpacity: 1.0,
          cameraRect: nil,
          cameraOpacity: 0.0,
          cameraIsFloating: false,
          cameraShape: floatingShape,
          cameraCornerRadius: 0,
          activeSplitOrientation: nil,
          isInteractiveFloatingTarget: false
        )
      }
      return StageFrameLayout(
        screenRect: lerpRect(start.screenRect, settled.screenRect, p),
        screenCornerRadius: baseCardCornerRadius,
        screenOpacity: 1.0,
        cameraRect: start.cameraRect,
        cameraOpacity: max(0.0, 1.0 - Double(p)),
        cameraIsFloating: true,
        cameraShape: floatingShape,
        cameraCornerRadius: start.cameraCornerRadius,
        activeSplitOrientation: nil,
        isInteractiveFloatingTarget: false
      )

    // 6. Split(X) -> Hidden
    case (.splitScreenFirst, .hidden), (.splitCameraFirst, .hidden):
      let start = makeSplitLayout(cameraFirst: resting == .splitCameraFirst)
      if p <= 0.0001 { return start }
      let settled = FloatingStageGeometry.solve(
        canvasSize: safeCanvas,
        stageRect: stageRect,
        screenSourceSize: screenSourceSize,
        isPortraitBiasEnabled: false
      )
      if p >= 0.999 {
        return StageFrameLayout(
          screenRect: settled.screenRect,
          screenCornerRadius: baseCardCornerRadius,
          screenOpacity: 1.0,
          cameraRect: nil,
          cameraOpacity: 0.0,
          cameraIsFloating: false,
          cameraShape: splitShape,
          cameraCornerRadius: 0,
          activeSplitOrientation: nil,
          isInteractiveFloatingTarget: false
        )
      }
      return StageFrameLayout(
        screenRect: lerpRect(start.screenRect, settled.screenRect, p),
        screenCornerRadius: lerp(start.screenCornerRadius, baseCardCornerRadius, p),
        screenOpacity: 1.0,
        cameraRect: start.cameraRect,
        cameraOpacity: max(0.0, 1.0 - Double(p)),
        cameraIsFloating: false,
        cameraShape: splitShape,
        cameraCornerRadius: start.cameraCornerRadius,
        activeSplitOrientation: start.activeSplitOrientation,
        isInteractiveFloatingTarget: false
      )

    // 7. Split Screen-First <-> Split Camera-First (brief fade-through, zero mid-frame crossover)
    case (.splitScreenFirst, .splitCameraFirst), (.splitCameraFirst, .splitScreenFirst):
      let fadeAlpha = abs(1.0 - 2.0 * Double(p))
      let activeCameraFirst = p < 0.5 ? (resting == .splitCameraFirst) : (zoomed == .splitCameraFirst)
      return makeSplitLayout(cameraFirst: activeCameraFirst, opacity: fadeAlpha)
    }
  }

  private static func resolvedCameraCornerRadius(
    rect: CGRect,
    shape: CameraShape,
    isFloating: Bool,
    isHiddenBackground: Bool,
    overlayStyle: CameraOverlayStyle,
    splitCardCornerRadius: CGFloat
  ) -> CGFloat {
    let minDim = max(0, min(rect.width, rect.height))
    switch shape {
    case .rectangle:
      return 0
    case .circle:
      return minDim * 0.5
    case .roundedRectangle:
      if isFloating {
        return minDim * min(0.5, max(0, overlayStyle.cornerRadius))
      }
      if isHiddenBackground && overlayStyle.splitShape == .roundedRectangle {
        return minDim * min(0.5, max(0, overlayStyle.cornerRadius))
      }
      return min(minDim * 0.5, max(0, splitCardCornerRadius))
    }
  }

  private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    a + (b - a) * t
  }

  private static func lerpRect(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(
      x: lerp(a.origin.x, b.origin.x, t),
      y: lerp(a.origin.y, b.origin.y, t),
      width: lerp(a.size.width, b.size.width, t),
      height: lerp(a.size.height, b.size.height, t)
    )
  }
}
