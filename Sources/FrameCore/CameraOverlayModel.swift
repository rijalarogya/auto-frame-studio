import CoreGraphics
import Foundation

// MARK: - Resting & Zoomed Layout Modes

public enum CameraRestingLayout: String, Codable, Equatable, Sendable, CaseIterable {
  case floating
  case splitScreenFirst
  case splitCameraFirst

  public var displayName: String {
    switch self {
    case .floating: "Floating"
    case .splitScreenFirst: "Split"
    case .splitCameraFirst: "Split Flip"
    }
  }

  public var isSplit: Bool { self != .floating }

  public var isCameraFirst: Bool { self == .splitCameraFirst }

  public var asZoomedLayout: CameraZoomedLayout {
    switch self {
    case .floating: .floating
    case .splitScreenFirst: .splitScreenFirst
    case .splitCameraFirst: .splitCameraFirst
    }
  }
}

public enum CameraZoomedLayout: String, Codable, Equatable, Sendable, CaseIterable {
  case floating
  case splitScreenFirst
  case splitCameraFirst
  case hidden

  public var displayName: String {
    switch self {
    case .floating: "Floating"
    case .splitScreenFirst: "Split"
    case .splitCameraFirst: "Split Flip"
    case .hidden: "Hidden"
    }
  }

  public var isSplit: Bool {
    self == .splitScreenFirst || self == .splitCameraFirst
  }

  public var isCameraFirst: Bool { self == .splitCameraFirst }
}

// MARK: - Overlay Shape, Anchors & Crop Enums

public enum CameraShape: String, Codable, Equatable, Sendable, CaseIterable {
  case circle
  case roundedRectangle
  case rectangle

  public var displayName: String {
    switch self {
    case .circle: "Circle"
    case .roundedRectangle: "Rounded"
    case .rectangle: "Rectangle"
    }
  }

  public var systemImage: String {
    switch self {
    case .circle: "circle"
    case .roundedRectangle: "app"
    case .rectangle: "rectangle"
    }
  }
}

public enum CameraAnchor: String, Codable, Equatable, Sendable, CaseIterable {
  case topLeft
  case topCenter
  case topRight
  case middleLeft
  case center
  case middleRight
  case bottomLeft
  case bottomCenter
  case bottomRight

  /// Normalized anchor position on the 0, 0.5, 1 grid in top-left coordinate space.
  public var normalizedPosition: CGPoint {
    switch self {
    case .topLeft: CGPoint(x: 0.0, y: 0.0)
    case .topCenter: CGPoint(x: 0.5, y: 0.0)
    case .topRight: CGPoint(x: 1.0, y: 0.0)
    case .middleLeft: CGPoint(x: 0.0, y: 0.5)
    case .center: CGPoint(x: 0.5, y: 0.5)
    case .middleRight: CGPoint(x: 1.0, y: 0.5)
    case .bottomLeft: CGPoint(x: 0.0, y: 1.0)
    case .bottomCenter: CGPoint(x: 0.5, y: 1.0)
    case .bottomRight: CGPoint(x: 1.0, y: 1.0)
    }
  }

  public var displayName: String {
    switch self {
    case .topLeft: "Top Left"
    case .topCenter: "Top Center"
    case .topRight: "Top Right"
    case .middleLeft: "Middle Left"
    case .center: "Center"
    case .middleRight: "Middle Right"
    case .bottomLeft: "Bottom Left"
    case .bottomCenter: "Bottom Center"
    case .bottomRight: "Bottom Right"
    }
  }
}

public enum CameraCropAspect: String, Codable, Equatable, Sendable, CaseIterable {
  case free
  case square1x1
  case landscape4x3
  case landscape16x9
  case portrait3x4
  case portrait9x16

  public var ratio: CGFloat? {
    switch self {
    case .free: nil
    case .square1x1: 1.0
    case .landscape4x3: 4.0 / 3.0
    case .landscape16x9: 16.0 / 9.0
    case .portrait3x4: 3.0 / 4.0
    case .portrait9x16: 9.0 / 16.0
    }
  }

  public var displayName: String {
    switch self {
    case .free: "Free"
    case .square1x1: "1:1"
    case .landscape4x3: "4:3"
    case .landscape16x9: "16:9"
    case .portrait3x4: "3:4"
    case .portrait9x16: "9:16"
    }
  }
}

public enum CropHandle: String, Sendable, CaseIterable {
  case topLeft
  case top
  case topRight
  case right
  case bottomRight
  case bottom
  case bottomLeft
  case left
}

// MARK: - Source Crop

/// Normalized top-left crop rectangle in raw (unmirrored) camera source coordinates (`0...1`).
public struct CameraSourceCrop: Codable, Equatable, Sendable {
  public static let minimumExtent: CGFloat = 0.15

  public var x: CGFloat
  public var y: CGFloat
  public var width: CGFloat
  public var height: CGFloat
  public var aspect: CameraCropAspect

  public init(
    x: CGFloat = 0,
    y: CGFloat = 0,
    width: CGFloat = 1,
    height: CGFloat = 1,
    aspect: CameraCropAspect = .free
  ) {
    let rawW = width.isFinite ? width : 1
    let rawH = height.isFinite ? height : 1
    let clampedW = min(1, max(Self.minimumExtent, rawW))
    let clampedH = min(1, max(Self.minimumExtent, rawH))
    let rawX = x.isFinite ? x : 0
    let rawY = y.isFinite ? y : 0
    self.width = clampedW
    self.height = clampedH
    self.x = min(1 - clampedW, max(0, rawX))
    self.y = min(1 - clampedH, max(0, rawY))
    self.aspect = aspect
  }

  private enum CodingKeys: String, CodingKey {
    case x, y, width, height, aspect
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let x = try container.decodeIfPresent(CGFloat.self, forKey: .x) ?? 0
    let y = try container.decodeIfPresent(CGFloat.self, forKey: .y) ?? 0
    let width = try container.decodeIfPresent(CGFloat.self, forKey: .width) ?? 1
    let height = try container.decodeIfPresent(CGFloat.self, forKey: .height) ?? 1
    let aspect = try container.decodeIfPresent(CameraCropAspect.self, forKey: .aspect) ?? .free
    self.init(x: x, y: y, width: width, height: height, aspect: aspect)
  }

  public static let full = CameraSourceCrop()

  public var normalizedRect: CGRect {
    let w = min(1, max(Self.minimumExtent, width.isFinite ? width : 1))
    let h = min(1, max(Self.minimumExtent, height.isFinite ? height : 1))
    let cx = min(1 - w, max(0, x.isFinite ? x : 0))
    let cy = min(1 - h, max(0, y.isFinite ? y : 0))
    return CGRect(x: cx, y: cy, width: w, height: h)
  }

  public var isFull: Bool {
    abs(x) < 1e-4 && abs(y) < 1e-4 && abs(width - 1) < 1e-4 && abs(height - 1) < 1e-4
  }

  public func effectiveAspectRatio(for sourceSize: CGSize) -> CGFloat {
    guard sourceSize.width > 0, sourceSize.height > 0,
      sourceSize.width.isFinite, sourceSize.height.isFinite
    else {
      return 1.0
    }
    let rect = normalizedRect
    let pixelW = rect.width * sourceSize.width
    let pixelH = max(1e-6, rect.height * sourceSize.height)
    return pixelW / pixelH
  }

  public func fittedToAspect(_ newAspect: CameraCropAspect, sourceSize: CGSize) -> CameraSourceCrop {
    let rect = normalizedRect
    guard let targetRatio = newAspect.ratio else {
      return CameraSourceCrop(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height, aspect: .free)
    }
    let srcAspect = Self.sanitizedSourceAspect(for: sourceSize)
    let normRatio = targetRatio / srcAspect

    let cx = rect.midX
    let cy = rect.midY
    let area = rect.width * rect.height

    var newW = sqrt(area * normRatio)
    var newH = sqrt(area / normRatio)

    // Fit within [0, 1] x [0, 1] without distorting aspect ratio.
    let downScale = min(1.0 / max(1e-6, newW), 1.0 / max(1e-6, newH))
    if downScale < 1.0 {
      newW *= downScale
      newH *= downScale
    }

    // Ensure both dimensions meet minimumExtent without distorting aspect ratio.
    let upScale = max(Self.minimumExtent / max(1e-6, newW), Self.minimumExtent / max(1e-6, newH))
    if upScale > 1.0 {
      newW *= upScale
      newH *= upScale
    }

    // Guard extreme source aspects where minimumExtent * normRatio > 1.
    if newW > 1.0 || newH > 1.0 {
      let clampScale = min(1.0 / max(1e-6, newW), 1.0 / max(1e-6, newH))
      newW = min(1.0, max(Self.minimumExtent, newW * clampScale))
      newH = min(1.0, max(Self.minimumExtent, newH * clampScale))
    }

    let newX = min(1.0 - newW, max(0.0, cx - newW / 2.0))
    let newY = min(1.0 - newH, max(0.0, cy - newH / 2.0))
    return CameraSourceCrop(x: newX, y: newY, width: newW, height: newH, aspect: newAspect)
  }

  public func panned(by normalizedDelta: CGSize) -> CameraSourceCrop {
    let rect = normalizedRect
    let dx = normalizedDelta.width.isFinite ? normalizedDelta.width : 0
    let dy = normalizedDelta.height.isFinite ? normalizedDelta.height : 0
    let nx = min(1.0 - rect.width, max(0.0, rect.minX + dx))
    let ny = min(1.0 - rect.height, max(0.0, rect.minY + dy))
    return CameraSourceCrop(x: nx, y: ny, width: rect.width, height: rect.height, aspect: aspect)
  }

  public func resized(
    handle: CropHandle,
    deltaNormalized: CGSize,
    sourceSize: CGSize,
    minSize: CGFloat = 0.15
  ) -> CameraSourceCrop {
    let rect = normalizedRect
    let dx = deltaNormalized.width.isFinite ? deltaNormalized.width : 0
    let dy = deltaNormalized.height.isFinite ? deltaNormalized.height : 0
    let effectiveMin = min(1.0, max(Self.minimumExtent, minSize.isFinite ? minSize : Self.minimumExtent))

    let left = rect.minX
    let right = rect.maxX
    let top = rect.minY
    let bottom = rect.maxY

    guard let targetRatio = aspect.ratio else {
      var newLeft = left
      var newRight = right
      var newTop = top
      var newBottom = bottom

      switch handle {
      case .topLeft:
        newLeft = Self.clamp(left + dx, 0, right - effectiveMin)
        newTop = Self.clamp(top + dy, 0, bottom - effectiveMin)
      case .top:
        newTop = Self.clamp(top + dy, 0, bottom - effectiveMin)
      case .topRight:
        newRight = Self.clamp(right + dx, left + effectiveMin, 1)
        newTop = Self.clamp(top + dy, 0, bottom - effectiveMin)
      case .right:
        newRight = Self.clamp(right + dx, left + effectiveMin, 1)
      case .bottomRight:
        newRight = Self.clamp(right + dx, left + effectiveMin, 1)
        newBottom = Self.clamp(bottom + dy, top + effectiveMin, 1)
      case .bottom:
        newBottom = Self.clamp(bottom + dy, top + effectiveMin, 1)
      case .bottomLeft:
        newLeft = Self.clamp(left + dx, 0, right - effectiveMin)
        newBottom = Self.clamp(bottom + dy, top + effectiveMin, 1)
      case .left:
        newLeft = Self.clamp(left + dx, 0, right - effectiveMin)
      }

      return CameraSourceCrop(
        x: newLeft,
        y: newTop,
        width: newRight - newLeft,
        height: newBottom - newTop,
        aspect: .free
      )
    }

    // Aspect-locked resize in normalized source space: w / h = normRatio.
    let srcAspect = Self.sanitizedSourceAspect(for: sourceSize)
    let normRatio = targetRatio / srcAspect
    let minW = max(effectiveMin, effectiveMin * normRatio)
    let minH = minW / normRatio

    switch handle {
    case .topLeft:
      let maxW = min(right, bottom * normRatio)
      let rawW = right - (left + dx)
      let rawH = bottom - (top + dy)
      let candidateW = abs(dx) >= abs(dy) * normRatio ? rawW : rawH * normRatio
      let newW = Self.clamp(candidateW, min(minW, maxW), maxW)
      let newH = newW / normRatio
      return CameraSourceCrop(x: right - newW, y: bottom - newH, width: newW, height: newH, aspect: aspect)

    case .topRight:
      let maxW = min(1.0 - left, bottom * normRatio)
      let rawW = (right + dx) - left
      let rawH = bottom - (top + dy)
      let candidateW = abs(dx) >= abs(dy) * normRatio ? rawW : rawH * normRatio
      let newW = Self.clamp(candidateW, min(minW, maxW), maxW)
      let newH = newW / normRatio
      return CameraSourceCrop(x: left, y: bottom - newH, width: newW, height: newH, aspect: aspect)

    case .bottomLeft:
      let maxW = min(right, (1.0 - top) * normRatio)
      let rawW = right - (left + dx)
      let rawH = (bottom + dy) - top
      let candidateW = abs(dx) >= abs(dy) * normRatio ? rawW : rawH * normRatio
      let newW = Self.clamp(candidateW, min(minW, maxW), maxW)
      let newH = newW / normRatio
      return CameraSourceCrop(x: right - newW, y: top, width: newW, height: newH, aspect: aspect)

    case .bottomRight:
      let maxW = min(1.0 - left, (1.0 - top) * normRatio)
      let rawW = (right + dx) - left
      let rawH = (bottom + dy) - top
      let candidateW = abs(dx) >= abs(dy) * normRatio ? rawW : rawH * normRatio
      let newW = Self.clamp(candidateW, min(minW, maxW), maxW)
      let newH = newW / normRatio
      return CameraSourceCrop(x: left, y: top, width: newW, height: newH, aspect: aspect)

    case .left:
      let maxW = min(right, 1.0 * normRatio)
      let rawW = right - (left + dx)
      let newW = Self.clamp(rawW, min(minW, maxW), maxW)
      let newH = newW / normRatio
      let newY = Self.clamp(rect.midY - newH / 2.0, 0, 1.0 - newH)
      return CameraSourceCrop(x: right - newW, y: newY, width: newW, height: newH, aspect: aspect)

    case .right:
      let maxW = min(1.0 - left, 1.0 * normRatio)
      let rawW = (right + dx) - left
      let newW = Self.clamp(rawW, min(minW, maxW), maxW)
      let newH = newW / normRatio
      let newY = Self.clamp(rect.midY - newH / 2.0, 0, 1.0 - newH)
      return CameraSourceCrop(x: left, y: newY, width: newW, height: newH, aspect: aspect)

    case .top:
      let maxH = min(bottom, 1.0 / normRatio)
      let rawH = bottom - (top + dy)
      let newH = Self.clamp(rawH, min(minH, maxH), maxH)
      let newW = newH * normRatio
      let newX = Self.clamp(rect.midX - newW / 2.0, 0, 1.0 - newW)
      return CameraSourceCrop(x: newX, y: bottom - newH, width: newW, height: newH, aspect: aspect)

    case .bottom:
      let maxH = min(1.0 - top, 1.0 / normRatio)
      let rawH = (bottom + dy) - top
      let newH = Self.clamp(rawH, min(minH, maxH), maxH)
      let newW = newH * normRatio
      let newX = Self.clamp(rect.midX - newW / 2.0, 0, 1.0 - newW)
      return CameraSourceCrop(x: newX, y: top, width: newW, height: newH, aspect: aspect)
    }
  }

  private static func sanitizedSourceAspect(for sourceSize: CGSize) -> CGFloat {
    guard sourceSize.width > 0, sourceSize.height > 0,
      sourceSize.width.isFinite, sourceSize.height.isFinite
    else {
      return 16.0 / 9.0
    }
    return sourceSize.width / sourceSize.height
  }

  private static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
    let hi = max(lower, upper)
    return min(hi, max(lower, value))
  }
}

// MARK: - Overlay Border, Shadow & Style

public struct CameraBorderStyle: Codable, Equatable, Sendable {
  /// Stroke width in reference pixels at 1080p (`0...16`).
  public var width: CGFloat
  public var colorHex: String
  public var opacity: Double

  public init(width: CGFloat = 0, colorHex: String = "#FFFFFF", opacity: Double = 0.9) {
    self.width = min(16, max(0, width.isFinite ? width : 0))
    self.colorHex = colorHex
    self.opacity = min(1, max(0, opacity.isFinite ? opacity : 0.9))
  }

  private enum CodingKeys: String, CodingKey {
    case width, colorHex, opacity
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let width = try container.decodeIfPresent(CGFloat.self, forKey: .width) ?? 0
    let colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#FFFFFF"
    let opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.9
    self.init(width: width, colorHex: colorHex, opacity: opacity)
  }

  public static let none = CameraBorderStyle()

  public var isVisible: Bool {
    width > 0.01 && opacity > 0.001
  }
}

public struct CameraShadowStyle: Codable, Equatable, Sendable {
  /// Blur radius in reference pixels at 1080p (`0...64`).
  public var radius: CGFloat
  public var opacity: Double
  /// Vertical offset in reference pixels at 1080p (`-32...32`, positive = downward).
  public var offsetY: CGFloat

  public init(radius: CGFloat = 0, opacity: Double = 0, offsetY: CGFloat = 8) {
    self.radius = min(64, max(0, radius.isFinite ? radius : 0))
    self.opacity = min(1, max(0, opacity.isFinite ? opacity : 0))
    self.offsetY = min(32, max(-32, offsetY.isFinite ? offsetY : 8))
  }

  private enum CodingKeys: String, CodingKey {
    case radius, opacity, offsetY
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let radius = try container.decodeIfPresent(CGFloat.self, forKey: .radius) ?? 0
    let opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0
    let offsetY = try container.decodeIfPresent(CGFloat.self, forKey: .offsetY) ?? 8
    self.init(radius: radius, opacity: opacity, offsetY: offsetY)
  }

  public static let none = CameraShadowStyle()

  public var isVisible: Bool {
    radius > 0.01 && opacity > 0.001
  }
}

public struct CameraOverlayStyle: Codable, Equatable, Sendable {
  public var shape: CameraShape
  /// Fraction of `min(width, height)` clamped to `0...0.5` (used when `shape == .roundedRectangle`).
  public var cornerRadius: CGFloat
  public var border: CameraBorderStyle
  public var shadow: CameraShadowStyle
  /// Optional explicit edge shape override for Split layouts (`nil` matches Composition card corners).
  public var splitShape: CameraShape?

  public init(
    shape: CameraShape = .circle,
    cornerRadius: CGFloat = 0.18,
    border: CameraBorderStyle = .none,
    shadow: CameraShadowStyle = .none,
    splitShape: CameraShape? = nil
  ) {
    self.shape = shape
    self.cornerRadius = min(0.5, max(0, cornerRadius.isFinite ? cornerRadius : 0.18))
    self.border = border
    self.shadow = shadow
    self.splitShape = splitShape
  }

  private enum CodingKeys: String, CodingKey {
    case shape, cornerRadius, border, shadow, splitShape
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let shape = try container.decodeIfPresent(CameraShape.self, forKey: .shape) ?? .circle
    let cornerRadius = try container.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? 0.18
    let border = try container.decodeIfPresent(CameraBorderStyle.self, forKey: .border) ?? .none
    let shadow = try container.decodeIfPresent(CameraShadowStyle.self, forKey: .shadow) ?? .none
    let splitShape = try container.decodeIfPresent(CameraShape.self, forKey: .splitShape)
    self.init(shape: shape, cornerRadius: cornerRadius, border: border, shadow: shadow, splitShape: splitShape)
  }

  public static let defaultCircle = CameraOverlayStyle()

  public func resolvedShape(isFloating: Bool, isHiddenBackground: Bool) -> CameraShape {
    if isFloating {
      return shape
    }
    return splitShape ?? (isHiddenBackground ? .rectangle : .roundedRectangle)
  }
}

// MARK: - Zoom Coordination

public enum CameraZoomLayoutMode: String, Codable, Equatable, Sendable, CaseIterable {
  case stayFixed
  case shrink
  case avoidZoomFocus
  case customZoomed

  public var displayName: String {
    switch self {
    case .stayFixed: "Stay fixed"
    case .shrink: "Shrink"
    case .avoidZoomFocus: "Avoid zoom"
    case .customZoomed: "Custom zoomed"
    }
  }
}

public struct CameraZoomCoordination: Codable, Equatable, Sendable {
  public var mode: CameraZoomLayoutMode
  public var zoomedSize: CGFloat
  public var zoomedX: CGFloat?
  public var zoomedY: CGFloat?
  public var zoomedOpacity: Double
  /// Target camera layout while a zoom segment is active (`nil` follows resting layout).
  public var zoomedLayout: CameraZoomedLayout?

  public init(
    mode: CameraZoomLayoutMode = .stayFixed,
    zoomedSize: CGFloat = 0.20,
    zoomedX: CGFloat? = nil,
    zoomedY: CGFloat? = nil,
    zoomedOpacity: Double = 1.0,
    zoomedLayout: CameraZoomedLayout? = nil
  ) {
    self.mode = mode
    self.zoomedSize = min(0.55, max(0.15, zoomedSize.isFinite ? zoomedSize : 0.20))
    self.zoomedX = zoomedX.map { min(1, max(0, $0.isFinite ? $0 : 0.5)) }
    self.zoomedY = zoomedY.map { min(1, max(0, $0.isFinite ? $0 : 0.5)) }
    self.zoomedOpacity = min(1.0, max(0.2, zoomedOpacity.isFinite ? zoomedOpacity : 1.0))
    self.zoomedLayout = zoomedLayout
  }

  private enum CodingKeys: String, CodingKey {
    case mode, zoomedSize, zoomedX, zoomedY, zoomedOpacity, zoomedLayout
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let mode = try container.decodeIfPresent(CameraZoomLayoutMode.self, forKey: .mode) ?? .stayFixed
    let zoomedSize = try container.decodeIfPresent(CGFloat.self, forKey: .zoomedSize) ?? 0.20
    let zoomedX = try container.decodeIfPresent(CGFloat.self, forKey: .zoomedX)
    let zoomedY = try container.decodeIfPresent(CGFloat.self, forKey: .zoomedY)
    let zoomedOpacity = try container.decodeIfPresent(Double.self, forKey: .zoomedOpacity) ?? 1.0
    let zoomedLayout = try container.decodeIfPresent(CameraZoomedLayout.self, forKey: .zoomedLayout)
    self.init(
      mode: mode,
      zoomedSize: zoomedSize,
      zoomedX: zoomedX,
      zoomedY: zoomedY,
      zoomedOpacity: zoomedOpacity,
      zoomedLayout: zoomedLayout
    )
  }

  public static let fixed = CameraZoomCoordination()

  public func resolvedZoomedLayout(resting: CameraRestingLayout) -> CameraZoomedLayout {
    zoomedLayout ?? resting.asZoomedLayout
  }
}

// MARK: - Per-Segment Camera Overrides

public struct CameraSegmentOverride: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public var sourceStart: Double
  public var sourceEnd: Double
  public var transform: CameraTransform

  public init(
    id: UUID = UUID(),
    sourceStart: Double,
    sourceEnd: Double,
    transform: CameraTransform
  ) {
    self.id = id
    let start = max(0, sourceStart.isFinite ? sourceStart : 0)
    self.sourceStart = start
    self.sourceEnd = max(start, sourceEnd.isFinite ? sourceEnd : start)
    self.transform = transform
  }

  public func contains(sourceTime: Double) -> Bool {
    sourceTime + 1e-6 >= sourceStart && sourceTime + 1e-6 < sourceEnd
  }
}

public struct CameraOverrideTrack: Codable, Equatable, Sendable {
  public var overrides: [CameraSegmentOverride]
  public var transitionDuration: Double

  public init(overrides: [CameraSegmentOverride] = [], transitionDuration: Double = 0.18) {
    self.overrides = overrides.sorted { $0.sourceStart < $1.sourceStart }
    self.transitionDuration = min(1.0, max(0.0, transitionDuration.isFinite ? transitionDuration : 0.18))
  }

  private enum CodingKeys: String, CodingKey {
    case overrides, transitionDuration
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let overrides = try container.decodeIfPresent([CameraSegmentOverride].self, forKey: .overrides) ?? []
    let transitionDuration = try container.decodeIfPresent(Double.self, forKey: .transitionDuration) ?? 0.18
    self.init(overrides: overrides, transitionDuration: transitionDuration)
  }

  public func override(for clip: LayerClip) -> CameraSegmentOverride? {
    let clipStart = clip.sourceStart
    let clipEnd = clip.sourceRange.upperBound
    if let exact = overrides.first(where: {
      abs($0.sourceStart - clipStart) <= 1e-5 && abs($0.sourceEnd - clipEnd) <= 1e-5
    }) {
      return exact
    }
    let mid = clipStart + clip.duration * 0.5
    return overrides.first(where: { $0.contains(sourceTime: mid) })
  }

  public mutating func setOverride(_ transform: CameraTransform, for clip: LayerClip) {
    let clipStart = clip.sourceStart
    let clipEnd = clip.sourceRange.upperBound
    guard clipEnd > clipStart + 1e-5 else { return }
    removeOverlappingRange(clipStart..<clipEnd)
    overrides.append(CameraSegmentOverride(sourceStart: clipStart, sourceEnd: clipEnd, transform: transform))
    overrides.sort { $0.sourceStart < $1.sourceStart }
  }

  public mutating func removeOverride(for clip: LayerClip) {
    let clipStart = clip.sourceStart
    let clipEnd = clip.sourceRange.upperBound
    removeOverlappingRange(clipStart..<clipEnd)
  }

  public func resolvedTransform(
    atOutputTime outputTime: Double,
    timeline: EditTimeline,
    global: CameraTransform
  ) -> CameraTransform {
    guard !overrides.isEmpty else { return global }

    let totalOut = max(0, timeline.outputDuration)
    let clampedOut = min(totalOut, max(0, outputTime.isFinite ? outputTime : 0))
    guard let sourceTime = timeline.sourceTime(forOutputTime: clampedOut) ?? timeline.segments.last?.end else {
      return global
    }

    // Locate the continuous range containing sourceTime so transitions only cross
    // continuous boundaries (blade cuts without ripple deletion).
    let ranges = timeline.continuousRanges
    let activeRange: TimeRangeSegment? = ranges.first(where: {
      sourceTime + 1e-6 >= $0.start && sourceTime < $0.end - 1e-6
    }) ?? ranges.first(where: {
      sourceTime >= $0.start - 1e-6 && sourceTime <= $0.end + 1e-6
    })

    guard let range = activeRange else {
      return lookupTransform(atSourceTime: sourceTime, inclusiveEnd: true, global: global)
    }

    let clampedTransition = min(1.0, max(0.0, transitionDuration.isFinite ? transitionDuration : 0))
    let isAtRangeEnd = sourceTime >= range.end - 1e-6
    guard clampedTransition > 0.001 else {
      return lookupTransform(atSourceTime: sourceTime, inclusiveEnd: isAtRangeEnd, global: global)
    }

    // Partition the active continuous range at every interior override boundary.
    var interiorBoundaries: [Double] = []
    for ov in overrides {
      if ov.sourceStart > range.start + 1e-4 && ov.sourceStart < range.end - 1e-4 {
        interiorBoundaries.append(ov.sourceStart)
      }
      if ov.sourceEnd > range.start + 1e-4 && ov.sourceEnd < range.end - 1e-4 {
        interiorBoundaries.append(ov.sourceEnd)
      }
    }
    interiorBoundaries.sort()

    var points: [Double] = [range.start]
    for b in interiorBoundaries {
      if let last = points.last, b - last > 1e-4 {
        points.append(b)
      }
    }
    if let last = points.last, range.end - last > 1e-4 {
      points.append(range.end)
    }
    guard points.count >= 3 else {
      return lookupTransform(atSourceTime: sourceTime, inclusiveEnd: isAtRangeEnd, global: global)
    }

    let intervalCount = points.count - 1
    var activeIndex = intervalCount - 1
    for i in 0..<intervalCount {
      if sourceTime + 1e-6 < points[i + 1] {
        activeIndex = i
        break
      }
    }

    let currentMid = (points[activeIndex] + points[activeIndex + 1]) * 0.5
    let currentTransform = lookupTransform(atSourceTime: currentMid, inclusiveEnd: false, global: global)
    let currentLen = points[activeIndex + 1] - points[activeIndex]
    let halfTarget = clampedTransition * 0.5

    // Check left boundary (transitioning from previous interval into current).
    if activeIndex > 0 {
      let boundary = points[activeIndex]
      let prevLen = boundary - points[activeIndex - 1]
      let half = min(halfTarget, prevLen * 0.5, currentLen * 0.5)
      let dist = sourceTime - boundary
      if half > 1e-4 && dist >= -1e-6 && dist < half {
        let prevMid = (points[activeIndex - 1] + boundary) * 0.5
        let prevTransform = lookupTransform(atSourceTime: prevMid, inclusiveEnd: false, global: global)
        let u = min(1.0, max(0.0, 0.5 + 0.5 * (dist / half)))
        return interpolateBubble(from: prevTransform, to: currentTransform, base: currentTransform, progress: u)
      }
    }

    // Check right boundary (transitioning from current interval into next).
    if activeIndex + 1 < intervalCount {
      let boundary = points[activeIndex + 1]
      let nextLen = points[activeIndex + 2] - boundary
      let half = min(halfTarget, currentLen * 0.5, nextLen * 0.5)
      let dist = boundary - sourceTime
      if half > 1e-4 && dist >= -1e-6 && dist < half {
        let nextMid = (boundary + points[activeIndex + 2]) * 0.5
        let nextTransform = lookupTransform(atSourceTime: nextMid, inclusiveEnd: false, global: global)
        let u = min(1.0, max(0.0, 0.5 - 0.5 * (dist / half)))
        return interpolateBubble(from: currentTransform, to: nextTransform, base: currentTransform, progress: u)
      }
    }

    return currentTransform
  }

  private mutating func removeOverlappingRange(_ range: Range<Double>) {
    let tolerance = 1e-4
    overrides = overrides.flatMap { existing -> [CameraSegmentOverride] in
      if existing.sourceEnd <= range.lowerBound + 1e-5 || existing.sourceStart >= range.upperBound - 1e-5 {
        return [existing]
      }
      var kept: [CameraSegmentOverride] = []
      if existing.sourceStart < range.lowerBound - tolerance {
        kept.append(
          CameraSegmentOverride(
            sourceStart: existing.sourceStart,
            sourceEnd: range.lowerBound,
            transform: existing.transform
          )
        )
      }
      if existing.sourceEnd > range.upperBound + tolerance {
        kept.append(
          CameraSegmentOverride(
            sourceStart: range.upperBound,
            sourceEnd: existing.sourceEnd,
            transform: existing.transform
          )
        )
      }
      return kept
    }
  }

  private func lookupTransform(atSourceTime sourceTime: Double, inclusiveEnd: Bool, global: CameraTransform) -> CameraTransform {
    if let match = overrides.first(where: { $0.contains(sourceTime: sourceTime) }) {
      return match.transform
    }
    if inclusiveEnd,
      let endMatch = overrides.last(where: { sourceTime >= $0.sourceStart - 1e-6 && sourceTime <= $0.sourceEnd + 1e-6 })
    {
      return endMatch.transform
    }
    return global
  }

  private func interpolateBubble(
    from: CameraTransform,
    to: CameraTransform,
    base: CameraTransform,
    progress: Double
  ) -> CameraTransform {
    guard let fromBubble = from.bubble, let toBubble = to.bubble else {
      return base
    }
    guard fromBubble != toBubble else { return base }
    let u = CGFloat(min(1.0, max(0.0, progress)))
    let eased = u * u * (3.0 - 2.0 * u)
    var result = base
    result.bubble = CameraBubble(
      size: fromBubble.size + (toBubble.size - fromBubble.size) * eased,
      x: fromBubble.x + (toBubble.x - fromBubble.x) * eased,
      y: fromBubble.y + (toBubble.y - fromBubble.y) * eased
    )
    return result
  }
}

extension ProjectManifest {
  public func loadCameraOverrides() -> CameraOverrideTrack {
    guard let data = cameraOverridesJSON,
      let decoded = try? JSONDecoder().decode(CameraOverrideTrack.self, from: data)
    else {
      return CameraOverrideTrack()
    }
    return decoded
  }

  public mutating func saveCameraOverrides(_ track: CameraOverrideTrack) {
    cameraOverridesJSON = try? JSONEncoder().encode(track)
    bumpRevision()
  }
}

// MARK: - Placement & Coordination Geometry

public enum CameraPlacementGeometry {
  /// Returns the letterboxed/pillarboxed video rectangle fitted inside `containerSize`.
  public static func fittedVideoRect(canvasSize: CGSize, in containerSize: CGSize) -> CGRect {
    guard canvasSize.width > 0, canvasSize.height > 0,
      containerSize.width > 0, containerSize.height > 0,
      canvasSize.width.isFinite, canvasSize.height.isFinite,
      containerSize.width.isFinite, containerSize.height.isFinite
    else {
      return .zero
    }
    let scale = min(containerSize.width / canvasSize.width, containerSize.height / canvasSize.height)
    let w = canvasSize.width * scale
    let h = canvasSize.height * scale
    return CGRect(
      x: (containerSize.width - w) * 0.5,
      y: (containerSize.height - h) * 0.5,
      width: w,
      height: h
    )
  }

  /// Computes the floating camera overlay dimensions in canvas pixels for the given shape & crop aspect.
  public static func overlaySize(
    for bubble: CameraBubble,
    style: CameraOverlayStyle = .defaultCircle,
    sourceCrop: CameraSourceCrop = .full,
    cameraSourceSize: CGSize = CGSize(width: 1280, height: 720),
    in canvasSize: CGSize
  ) -> CGSize {
    guard canvasSize.width > 0, canvasSize.height > 0,
      canvasSize.width.isFinite, canvasSize.height.isFinite
    else {
      return .zero
    }
    let clampedSize = min(0.55, max(0.15, bubble.size.isFinite ? bubble.size : 0.28))
    let diameter = min(canvasSize.width, canvasSize.height) * clampedSize

    if style.shape == .circle {
      return CGSize(width: diameter, height: diameter)
    }

    let rawAspect = sourceCrop.effectiveAspectRatio(for: cameraSourceSize)
    let aspect = min(2.2, max(0.45, rawAspect.isFinite ? rawAspect : 1.0))
    let rootAspect = sqrt(aspect)
    var w = diameter * rootAspect
    var h = diameter / rootAspect

    let maxW = canvasSize.width * 0.85
    let maxH = canvasSize.height * 0.85
    let downScale = min(1.0, min(maxW / max(1e-6, w), maxH / max(1e-6, h)))
    w *= downScale
    h *= downScale
    return CGSize(width: w, height: h)
  }

  /// Computes the floating camera overlay rectangle in top-left canvas coordinates.
  public static func overlayFrame(
    for bubble: CameraBubble,
    style: CameraOverlayStyle = .defaultCircle,
    sourceCrop: CameraSourceCrop = .full,
    cameraSourceSize: CGSize = CGSize(width: 1280, height: 720),
    in canvasSize: CGSize
  ) -> CGRect {
    let size = overlaySize(
      for: bubble,
      style: style,
      sourceCrop: sourceCrop,
      cameraSourceSize: cameraSourceSize,
      in: canvasSize
    )
    guard size.width > 0, size.height > 0 else { return .zero }
    let travelW = max(0, canvasSize.width - size.width)
    let travelH = max(0, canvasSize.height - size.height)
    let bx = min(1, max(0, bubble.x.isFinite ? bubble.x : 0.5))
    let by = min(1, max(0, bubble.y.isFinite ? bubble.y : 0.5))
    return CGRect(x: travelW * bx, y: travelH * by, width: size.width, height: size.height)
  }

  /// Maps a rectangle from top-left canvas pixels into top-left container coordinates inside `videoRect`.
  public static func canvasToContainer(_ rect: CGRect, videoRect: CGRect, canvasSize: CGSize) -> CGRect {
    guard canvasSize.width > 0, canvasSize.height > 0,
      videoRect.width > 0, videoRect.height > 0,
      canvasSize.width.isFinite, canvasSize.height.isFinite,
      videoRect.width.isFinite, videoRect.height.isFinite
    else {
      return .zero
    }
    let sx = videoRect.width / canvasSize.width
    let sy = videoRect.height / canvasSize.height
    return CGRect(
      x: videoRect.minX + rect.minX * sx,
      y: videoRect.minY + rect.minY * sy,
      width: rect.width * sx,
      height: rect.height * sy
    )
  }

  /// Computes the updated bubble for a pointer drag with zero forced snapping.
  /// `grabOffsetInContainer` is `dragStartLocation - initialOverlayRectInContainer.origin`.
  public static func draggedBubble(
    from initialBubble: CameraBubble,
    grabOffsetInContainer: CGSize,
    pointerInContainer: CGPoint,
    overlaySizeInCanvas: CGSize,
    videoRect: CGRect,
    canvasSize: CGSize
  ) -> CameraBubble {
    guard videoRect.width > 0, videoRect.height > 0,
      canvasSize.width > 0, canvasSize.height > 0,
      videoRect.width.isFinite, videoRect.height.isFinite,
      canvasSize.width.isFinite, canvasSize.height.isFinite
    else {
      return initialBubble
    }
    let ox = grabOffsetInContainer.width.isFinite ? grabOffsetInContainer.width : 0
    let oy = grabOffsetInContainer.height.isFinite ? grabOffsetInContainer.height : 0
    let px = pointerInContainer.x.isFinite ? pointerInContainer.x : videoRect.minX
    let py = pointerInContainer.y.isFinite ? pointerInContainer.y : videoRect.minY

    let containerOriginX = px - ox
    let containerOriginY = py - oy
    let canvasOriginX = (containerOriginX - videoRect.minX) * (canvasSize.width / videoRect.width)
    let canvasOriginY = (containerOriginY - videoRect.minY) * (canvasSize.height / videoRect.height)

    let travelW = canvasSize.width - overlaySizeInCanvas.width
    let travelH = canvasSize.height - overlaySizeInCanvas.height
    let newX = travelW > 0.001 ? min(1, max(0, canvasOriginX / travelW)) : min(1, max(0, initialBubble.x))
    let newY = travelH > 0.001 ? min(1, max(0, canvasOriginY / travelH)) : min(1, max(0, initialBubble.y))
    return CameraBubble(size: initialBubble.size, x: newX, y: newY)
  }

  /// Nudges `bubble` by `deltaCanvasPixels` in top-left canvas coordinates, clamped strictly inside `canvasSize`.
  public static func nudgedBubble(
    _ bubble: CameraBubble,
    deltaCanvasPixels: CGSize,
    overlaySizeInCanvas: CGSize,
    in canvasSize: CGSize
  ) -> CameraBubble {
    guard canvasSize.width > 0, canvasSize.height > 0,
      canvasSize.width.isFinite, canvasSize.height.isFinite
    else {
      return bubble
    }
    let dx = deltaCanvasPixels.width.isFinite ? deltaCanvasPixels.width : 0
    let dy = deltaCanvasPixels.height.isFinite ? deltaCanvasPixels.height : 0
    let travelW = canvasSize.width - overlaySizeInCanvas.width
    let travelH = canvasSize.height - overlaySizeInCanvas.height

    let currentX = travelW * min(1, max(0, bubble.x))
    let currentY = travelH * min(1, max(0, bubble.y))
    let nextX = travelW > 0.001 ? min(1, max(0, (currentX + dx) / travelW)) : min(1, max(0, bubble.x))
    let nextY = travelH > 0.001 ? min(1, max(0, (currentY + dy) / travelH)) : min(1, max(0, bubble.y))
    return CameraBubble(size: bubble.size, x: nextX, y: nextY)
  }

  /// Places `bubble` at one of the 9 quick anchors with edge inset `marginFraction * min(canvasW, canvasH)`.
  public static func anchoredBubble(
    _ bubble: CameraBubble,
    to anchor: CameraAnchor,
    marginFraction: CGFloat = 0.04,
    overlaySizeInCanvas: CGSize,
    in canvasSize: CGSize
  ) -> CameraBubble {
    guard canvasSize.width > 0, canvasSize.height > 0,
      canvasSize.width.isFinite, canvasSize.height.isFinite
    else {
      return bubble
    }
    let pos = anchor.normalizedPosition
    let margin = max(0, marginFraction.isFinite ? marginFraction : 0.04) * min(canvasSize.width, canvasSize.height)
    let travelW = canvasSize.width - overlaySizeInCanvas.width
    let travelH = canvasSize.height - overlaySizeInCanvas.height

    let x: CGFloat
    if pos.x < 0.25 {
      x = travelW > 0.001 ? min(0.5, max(0, margin / travelW)) : 0
    } else if pos.x > 0.75 {
      x = travelW > 0.001 ? min(1, max(0.5, (travelW - margin) / travelW)) : 1
    } else {
      x = 0.5
    }

    let y: CGFloat
    if pos.y < 0.25 {
      y = travelH > 0.001 ? min(0.5, max(0, margin / travelH)) : 0
    } else if pos.y > 0.75 {
      y = travelH > 0.001 ? min(1, max(0.5, (travelH - margin) / travelH)) : 1
    } else {
      y = 0.5
    }

    return CameraBubble(size: bubble.size, x: min(1, max(0, x)), y: min(1, max(0, y)))
  }

  /// Resolve the same visible camera for preview hit testing and frame rendering.
  /// A solo camera fills the stage, so it has no floating target.
  public static func visibleOverlay(
    camera: CameraTransform, zoom: ZoomFrameState, screenHidden: Bool,
    previewZoomTarget: Bool = false, cameraSourceSize: CGSize, in canvas: CGSize
  ) -> (bubble: CameraBubble, opacity: Double)? {
    guard !screenHidden, camera.resolvedRestingLayout == .floating else { return nil }
    let resting = camera.bubble ?? camera.savedFloatingBubble ?? CameraBubble()
    let preview = previewZoomTarget && camera.zoomCoordination.mode == .customZoomed
    return coordinatedBubble(
      resting: resting, coordination: camera.zoomCoordination,
      zoomProgress: preview ? 1 : zoom.progress, zoomFocus: zoom.focusPoint,
      overlayStyle: camera.overlayStyle, sourceCrop: camera.sourceCrop,
      cameraSourceSize: cameraSourceSize, in: canvas
    )
  }

  /// Coordinates floating camera size, position, and opacity during an active screen click-zoom.
  public static func coordinatedBubble(
    resting: CameraBubble,
    coordination: CameraZoomCoordination,
    zoomProgress: CGFloat,
    zoomFocus: CGPoint,
    overlayStyle: CameraOverlayStyle = .defaultCircle,
    sourceCrop: CameraSourceCrop = .full,
    cameraSourceSize: CGSize = CGSize(width: 1280, height: 720),
    in canvasSize: CGSize
  ) -> (bubble: CameraBubble, opacity: Double) {
    let p = min(1, max(0, zoomProgress.isFinite ? zoomProgress : 0))
    guard coordination.mode != .stayFixed, p > 0.0001 else {
      return (resting, 1.0)
    }

    let targetSize = min(0.55, max(0.15, coordination.zoomedSize.isFinite ? coordination.zoomedSize : 0.20))
    let targetOpacity = min(1.0, max(0.2, coordination.zoomedOpacity.isFinite ? coordination.zoomedOpacity : 1.0))

    func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
    let blendedOpacity = 1.0 + (targetOpacity - 1.0) * Double(p)

    switch coordination.mode {
    case .stayFixed:
      return (resting, 1.0)

    case .shrink:
      let bubble = CameraBubble(
        size: lerp(resting.size, targetSize),
        x: resting.x,
        y: resting.y
      )
      return (bubble, blendedOpacity)

    case .customZoomed:
      let tx = coordination.zoomedX.map { min(1, max(0, $0)) } ?? resting.x
      let ty = coordination.zoomedY.map { min(1, max(0, $0)) } ?? resting.y
      let bubble = CameraBubble(
        size: lerp(resting.size, targetSize),
        x: lerp(resting.x, tx),
        y: lerp(resting.y, ty)
      )
      return (bubble, blendedOpacity)

    case .avoidZoomFocus:
      guard canvasSize.width > 0, canvasSize.height > 0 else {
        return (resting, 1.0)
      }
      let restingRect = overlayFrame(
        for: resting,
        style: overlayStyle,
        sourceCrop: sourceCrop,
        cameraSourceSize: cameraSourceSize,
        in: canvasSize
      )
      let normRect = CGRect(
        x: restingRect.minX / canvasSize.width,
        y: restingRect.minY / canvasSize.height,
        width: restingRect.width / canvasSize.width,
        height: restingRect.height / canvasSize.height
      )
      let focus = CGPoint(
        x: min(1, max(0, zoomFocus.x.isFinite ? zoomFocus.x : 0.5)),
        y: min(1, max(0, zoomFocus.y.isFinite ? zoomFocus.y : 0.5))
      )
      let expanded = normRect.insetBy(dx: -0.10, dy: -0.10)
      guard expanded.contains(focus) else {
        return (resting, 1.0)
      }

      let targetX: CGFloat = focus.x >= 0.5 ? 0.04 : 0.96
      var targetY: CGFloat = resting.y

      // Preserve vertical hemisphere unless the moved overlay would still overlap focus vertically.
      let candidateBubble = CameraBubble(size: targetSize, x: targetX, y: targetY)
      let candidateRect = overlayFrame(
        for: candidateBubble,
        style: overlayStyle,
        sourceCrop: sourceCrop,
        cameraSourceSize: cameraSourceSize,
        in: canvasSize
      )
      let candidateNorm = CGRect(
        x: candidateRect.minX / canvasSize.width,
        y: candidateRect.minY / canvasSize.height,
        width: candidateRect.width / canvasSize.width,
        height: candidateRect.height / canvasSize.height
      ).insetBy(dx: -0.06, dy: -0.06)
      if candidateNorm.contains(focus) {
        targetY = focus.y >= 0.5 ? 0.04 : 0.96
      }

      let bubble = CameraBubble(
        size: lerp(resting.size, targetSize),
        x: lerp(resting.x, targetX),
        y: lerp(resting.y, targetY)
      )
      return (bubble, blendedOpacity)
    }
  }
}
