import CoreGraphics
import Foundation

public enum CaptureMode: String, Codable, Sendable, CaseIterable {
  case entireScreen
  case window
  case autoFrame

  public var displayName: String {
    switch self {
    case .entireScreen: "Entire screen"
    case .window: "Window"
    case .autoFrame: "Auto Frame"
    }
  }
}

public enum GuideSizeOption: String, Codable, Sendable, CaseIterable {
  case largest
  case medium
  case compact

  public var scaleMultiplier: CGFloat {
    switch self {
    case .largest: 1.0
    case .medium: 0.85
    case .compact: 0.70
    }
  }

  public var displayName: String {
    switch self {
    case .largest: "Largest"
    case .medium: "Medium (85%)"
    case .compact: "Compact (70%)"
    }
  }
}

/// Top-left global coordinate description of a physical macOS display.
public struct DisplayDescriptor: Equatable, Hashable, Sendable, Codable {
  public let id: UInt32
  public let name: String
  /// Full display bounds in top-left global logical points (primary display origin is `(0, 0)`).
  public let bounds: CGRect
  /// Usable work area excluding menu bar and Dock in top-left global logical points.
  public let visibleBounds: CGRect
  /// Backing scale factor (e.g., 1.0 or 2.0).
  public let scale: CGFloat
  public let isPrimary: Bool

  public init(
    id: UInt32,
    name: String,
    bounds: CGRect,
    visibleBounds: CGRect,
    scale: CGFloat,
    isPrimary: Bool
  ) {
    self.id = id
    self.name = name
    self.bounds = bounds
    self.visibleBounds = visibleBounds
    self.scale = scale
    self.isPrimary = isPrimary
  }
}

/// Converts between AppKit global coordinates (bottom-left of primary display) and
/// FrameCore top-left global / display-local logical point coordinates.
public enum AppKitCoordinateBridge {
  /// Converts a rectangle from AppKit global bottom-left coordinates into top-left global coordinates.
  public static func toTopLeft(_ appKitRect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
    CGRect(
      x: appKitRect.origin.x,
      y: primaryDisplayHeight - (appKitRect.origin.y + appKitRect.size.height),
      width: appKitRect.size.width,
      height: appKitRect.size.height
    )
  }

  /// Converts a rectangle from top-left global coordinates into AppKit global bottom-left coordinates.
  public static func toAppKit(_ topLeftRect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
    CGRect(
      x: topLeftRect.origin.x,
      y: primaryDisplayHeight - (topLeftRect.origin.y + topLeftRect.size.height),
      width: topLeftRect.size.width,
      height: topLeftRect.size.height
    )
  }

  /// Converts a point from AppKit global bottom-left coordinates into top-left global coordinates.
  public static func pointToTopLeft(_ appKitPoint: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
    CGPoint(x: appKitPoint.x, y: primaryDisplayHeight - appKitPoint.y)
  }

  /// Converts a global top-left guide rectangle into display-local logical points
  /// suitable for `SCStreamConfiguration.sourceRect`.
  public static func displayLocalSourceRect(
    _ guide: CGRect,
    in display: DisplayDescriptor
  ) throws -> CGRect {
    // Validate containment and usability via Coordinates.pixels at scale 1.0.
    try Coordinates.pixels(guide, display: display.bounds, scale: 1.0)
  }
}

public struct UpscaleWarning: Equatable, Sendable {
  public let requiresUpscaling: Bool
  public let capturedPixels: CGSize
  public let targetPanePixels: CGSize
  /// Ratio of target pane dimension to captured pixels (> 1.0 means upscaling).
  public let magnificationFactor: CGFloat

  public var summary: String? {
    guard requiresUpscaling else { return nil }
    let rounded = (magnificationFactor * 100).rounded() / 100
    return "Captured area (\(Int(capturedPixels.width.rounded())) × \(Int(capturedPixels.height.rounded())) px) will upscale \(String(format: "%.2f×", rounded)) to fill \(Int(targetPanePixels.width)) × \(Int(targetPanePixels.height))."
  }
}

public struct GuideOverlayGeometry: Equatable, Sendable {
  public let layout: FrameLayout
  public let display: DisplayDescriptor
  /// Captured screen rectangle in top-left global logical points.
  public let guide: CGRect
  /// Floating HUD / toolbar rectangle in top-left global logical points, outside `guide`.
  public let toolbar: CGRect
  /// Window frame for the click-through chartreuse outline, strictly outside `guide`.
  public let outlineFrame: CGRect
  public let outlineWidth: CGFloat
  /// Display-local logical point rect for `SCStreamConfiguration.sourceRect`.
  public let sourceRect: CGRect
  /// Display-local fractional physical pixels at `display.scale`.
  public let capturePixels: CGRect
  public let upscaleWarning: UpscaleWarning

  /// Computes complete guide, HUD, outline, sourceRect, and pixel geometry from one canonical layout.
  public static func compute(
    layout: FrameLayout,
    display: DisplayDescriptor,
    toolbarSize: CGSize = CGSize(width: 244, height: 348),
    outlineWidth: CGFloat = 3,
    clearance: CGFloat = 8,
    gap: CGFloat = 14,
    sizeOption: GuideSizeOption = .largest,
    preferredCenter: CGPoint? = nil
  ) throws -> GuideOverlayGeometry {
    guard outlineWidth.isFinite && outlineWidth >= 0 else {
      throw FrameError.invalidArea
    }
    let effectiveClearance = max(clearance, outlineWidth + 2)
    let basePlacement = try layout.placement(
      in: display.visibleBounds,
      toolbar: toolbarSize,
      clearance: effectiveClearance,
      gap: gap,
      center: preferredCenter
    )

    var guide = basePlacement.guide
    let toolbar = basePlacement.toolbar

    if sizeOption != .largest {
      let factor = sizeOption.scaleMultiplier
      let scaledWidth = guide.width * factor
      let scaledHeight = guide.height * factor
      let targetCenter = preferredCenter ?? CGPoint(x: guide.midX, y: guide.midY)
      let clamped = clampedCenter(
        targetCenter,
        guideSize: CGSize(width: scaledWidth, height: scaledHeight),
        in: display.visibleBounds,
        clearance: effectiveClearance
      )
      guide = CGRect(
        x: clamped.x - scaledWidth / 2,
        y: clamped.y - scaledHeight / 2,
        width: scaledWidth,
        height: scaledHeight
      )
      // Ensure reduced guide still avoids overlapping the toolbar.
      if guide.intersects(toolbar.insetBy(dx: -gap / 2, dy: -gap / 2)) {
        guide = CGRect(
          x: basePlacement.guide.midX - scaledWidth / 2,
          y: basePlacement.guide.midY - scaledHeight / 2,
          width: scaledWidth,
          height: scaledHeight
        )
      }
    }

    let outlineFrame = guide.insetBy(dx: -outlineWidth, dy: -outlineWidth)
    let sourceRect = try AppKitCoordinateBridge.displayLocalSourceRect(guide, in: display)
    let capturePixels = try Coordinates.pixels(guide, display: display.bounds, scale: display.scale)

    let magX = layout.screen.width / capturePixels.width
    let magY = layout.screen.height / capturePixels.height
    let mag = max(magX, magY)
    let warning = UpscaleWarning(
      requiresUpscaling: mag > 1.001,
      capturedPixels: capturePixels.size,
      targetPanePixels: layout.screen.size,
      magnificationFactor: mag
    )

    return GuideOverlayGeometry(
      layout: layout,
      display: display,
      guide: guide,
      toolbar: toolbar,
      outlineFrame: outlineFrame,
      outlineWidth: outlineWidth,
      sourceRect: sourceRect,
      capturePixels: capturePixels,
      upscaleWarning: warning
    )
  }

  /// Resolves the next HUD toolbar frame in top-left global coordinates.
  /// - While `isAdjusting` is true (active slider drag), keeps `current` strictly anchored so the
  ///   control never shifts out from under the cursor.
  /// - Once settled, keeps `current` steady whenever it remains inside `display.visibleBounds`
  ///   and clear of `outlineFrame`; otherwise moves cleanly to `toolbar`.
  public func resolvedToolbarFrame(
    current: CGRect?,
    sameDisplay: Bool,
    isAdjusting: Bool,
    minimumGap: CGFloat = 6,
    clearance: CGFloat = 8
  ) -> CGRect {
    if isAdjusting, let current {
      return current
    }
    if sameDisplay, let current {
      let safe = display.visibleBounds.insetBy(dx: clearance, dy: clearance)
      let forbidden = outlineFrame.insetBy(dx: -minimumGap, dy: -minimumGap)
      if safe.contains(current) && !current.intersects(forbidden) {
        return current
      }
    }
    return toolbar
  }

  /// Clamps a dragged guide center so the guide and its outer outline remain inside usable space.
  public static func clampedCenter(
    _ proposed: CGPoint,
    guideSize: CGSize,
    in visibleBounds: CGRect,
    clearance: CGFloat = 8
  ) -> CGPoint {
    let safe = visibleBounds.insetBy(dx: clearance, dy: clearance)
    let halfW = guideSize.width / 2
    let halfH = guideSize.height / 2
    let minX = min(safe.midX, safe.minX + halfW)
    let maxX = max(safe.midX, safe.maxX - halfW)
    let minY = min(safe.midY, safe.minY + halfH)
    let maxY = max(safe.midY, safe.maxY - halfH)
    return CGPoint(
      x: min(maxX, max(minX, proposed.x)),
      y: min(maxY, max(minY, proposed.y))
    )
  }
}

public enum DisplayChangeError: Error, Equatable, Sendable {
  case displayDisconnected(UInt32)
  case displayGeometryChanged(expected: DisplayDescriptor, actual: DisplayDescriptor)
}

/// Validates that the display selected during setup has not disappeared, moved,
/// resized, or changed backing scale before capture begins.
public enum DisplayChangeValidator {
  public static func verifyUnchanged(
    expected: DisplayDescriptor,
    availableDisplays: [DisplayDescriptor],
    tolerance: CGFloat = 0.5
  ) throws {
    guard let live = availableDisplays.first(where: { $0.id == expected.id }) else {
      throw DisplayChangeError.displayDisconnected(expected.id)
    }
    let boundsMatch =
      abs(live.bounds.minX - expected.bounds.minX) <= tolerance
      && abs(live.bounds.minY - expected.bounds.minY) <= tolerance
      && abs(live.bounds.width - expected.bounds.width) <= tolerance
      && abs(live.bounds.height - expected.bounds.height) <= tolerance
    let scaleMatch = abs(live.scale - expected.scale) <= 0.01
    guard boundsMatch && scaleMatch else {
      throw DisplayChangeError.displayGeometryChanged(expected: expected, actual: live)
    }
  }
}

extension Orientation: Codable {
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    switch try container.decode(String.self) {
    case "vertical": self = .vertical
    case "horizontal": self = .horizontal
    default:
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid Orientation")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .vertical: try container.encode("vertical")
    case .horizontal: try container.encode("horizontal")
    }
  }
}

extension FrameLayout: Equatable {
  public static func == (lhs: FrameLayout, rhs: FrameLayout) -> Bool {
    lhs.screen == rhs.screen && lhs.camera == rhs.camera
  }
}

extension Placement: Equatable {
  public static func == (lhs: Placement, rhs: Placement) -> Bool {
    lhs.guide == rhs.guide && lhs.toolbar == rhs.toolbar
  }
}
