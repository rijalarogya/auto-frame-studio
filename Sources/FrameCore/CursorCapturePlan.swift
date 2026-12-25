import CoreGraphics
import Foundation

/// Logical cursor glyph shapes captured alongside pointer coordinates for crisp vector re-rendering.
public enum CursorShapeKind: String, Codable, Equatable, Sendable, CaseIterable {
  case arrow
  case pointingHand
  case iBeam
  case crosshair
  case openHand
  case closedHand
}

/// Visual click emphasis style rendered around synthetic cursor clicks.
public enum CursorClickVisualStyle: String, Codable, Equatable, Sendable, CaseIterable {
  case none
  case ring
  case orb

  public var displayName: String {
    switch self {
    case .none: "None"
    case .ring: "Ring"
    case .orb: "Orb"
    }
  }
}

/// Recording-time cursor capture provenance. `bakedSystemCursor` defaults to `true`
/// so legacy recordings and unknown manifests never render a duplicate synthetic cursor.
public struct CursorCaptureMetadata: Codable, Equatable, Sendable {
  public var bakedSystemCursor: Bool
  public var sampleRateHz: Int
  public var coordinateSpace: String

  public init(
    bakedSystemCursor: Bool = true,
    sampleRateHz: Int = 120,
    coordinateSpace: String = "normalizedTopLeftScreen"
  ) {
    self.bakedSystemCursor = bakedSystemCursor
    self.sampleRateHz = max(1, sampleRateHz)
    self.coordinateSpace = coordinateSpace
  }

  private enum CodingKeys: String, CodingKey {
    case bakedSystemCursor
    case sampleRateHz
    case coordinateSpace
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.bakedSystemCursor = try container.decodeIfPresent(Bool.self, forKey: .bakedSystemCursor) ?? true
    let rawRate = try container.decodeIfPresent(Int.self, forKey: .sampleRateHz) ?? 120
    self.sampleRateHz = max(1, rawRate)
    self.coordinateSpace = try container.decodeIfPresent(String.self, forKey: .coordinateSpace)
      ?? "normalizedTopLeftScreen"
  }
}

/// Single timestamped cursor state recorded in normalized top-left screen coordinates (`0...1`).
public struct CursorSample: Codable, Equatable, Sendable {
  public var timestamp: Double
  public var normalizedX: CGFloat {
    didSet {
      let clamped = Self.clampUnit(normalizedX)
      if clamped != normalizedX { normalizedX = clamped }
    }
  }
  public var normalizedY: CGFloat {
    didSet {
      let clamped = Self.clampUnit(normalizedY)
      if clamped != normalizedY { normalizedY = clamped }
    }
  }
  public var shape: CursorShapeKind
  public var isPressed: Bool
  public var isVisible: Bool

  public init(
    timestamp: Double,
    normalizedX: CGFloat,
    normalizedY: CGFloat,
    shape: CursorShapeKind = .arrow,
    isPressed: Bool = false,
    isVisible: Bool = true
  ) {
    self.timestamp = timestamp.isFinite ? max(0, timestamp) : 0
    self.normalizedX = Self.clampUnit(normalizedX)
    self.normalizedY = Self.clampUnit(normalizedY)
    self.shape = shape
    self.isPressed = isPressed
    self.isVisible = isVisible
  }

  private enum CodingKeys: String, CodingKey {
    case timestamp
    case normalizedX
    case normalizedY
    case shape
    case isPressed
    case isVisible
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let rawTime = try container.decodeIfPresent(Double.self, forKey: .timestamp) ?? 0
    self.timestamp = rawTime.isFinite ? max(0, rawTime) : 0
    self.normalizedX = Self.clampUnit(try container.decodeIfPresent(CGFloat.self, forKey: .normalizedX) ?? 0)
    self.normalizedY = Self.clampUnit(try container.decodeIfPresent(CGFloat.self, forKey: .normalizedY) ?? 0)
    self.shape = try container.decodeIfPresent(CursorShapeKind.self, forKey: .shape) ?? .arrow
    self.isPressed = try container.decodeIfPresent(Bool.self, forKey: .isPressed) ?? false
    self.isVisible = try container.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
  }

  public var normalizedPoint: CGPoint {
    CGPoint(x: normalizedX, y: normalizedY)
  }

  private static func clampUnit(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 0 }
    return min(1, max(0, value))
  }
}

/// Non-destructive post-capture cursor presentation preferences.
public struct CursorRenderSettings: Codable, Equatable, Sendable {
  public var enabled: Bool
  public var scale: CGFloat {
    didSet {
      let clamped = Self.clampScale(scale)
      if clamped != scale { scale = clamped }
    }
  }
  public var shadowOpacity: Double {
    didSet {
      let clamped = Self.clampUnitDouble(shadowOpacity)
      if clamped != shadowOpacity { shadowOpacity = clamped }
    }
  }
  public var smoothing: Double {
    didSet {
      let clamped = Self.clampUnitDouble(smoothing)
      if clamped != smoothing { smoothing = clamped }
    }
  }
  public var motionBlurStrength: Double {
    didSet {
      let clamped = Self.clampUnitDouble(motionBlurStrength)
      if clamped != motionBlurStrength { motionBlurStrength = clamped }
    }
  }
  public var clickStyle: CursorClickVisualStyle
  public var clickColorHex: String

  public init(
    enabled: Bool = true,
    scale: CGFloat = 1.25,
    shadowOpacity: Double = 0.35,
    smoothing: Double = 0.45,
    motionBlurStrength: Double = 0.25,
    clickStyle: CursorClickVisualStyle = .ring,
    clickColorHex: String = "#C8E94A"
  ) {
    self.enabled = enabled
    self.scale = Self.clampScale(scale)
    self.shadowOpacity = Self.clampUnitDouble(shadowOpacity)
    self.smoothing = Self.clampUnitDouble(smoothing)
    self.motionBlurStrength = Self.clampUnitDouble(motionBlurStrength)
    self.clickStyle = clickStyle
    self.clickColorHex = clickColorHex
  }

  private enum CodingKeys: String, CodingKey {
    case enabled
    case scale
    case shadowOpacity
    case smoothing
    case motionBlurStrength
    case clickStyle
    case clickColorHex
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    self.scale = Self.clampScale(try container.decodeIfPresent(CGFloat.self, forKey: .scale) ?? 1.25)
    self.shadowOpacity = Self.clampUnitDouble(try container.decodeIfPresent(Double.self, forKey: .shadowOpacity) ?? 0.35)
    self.smoothing = Self.clampUnitDouble(try container.decodeIfPresent(Double.self, forKey: .smoothing) ?? 0.45)
    self.motionBlurStrength = Self.clampUnitDouble(try container.decodeIfPresent(Double.self, forKey: .motionBlurStrength) ?? 0.25)
    self.clickStyle = try container.decodeIfPresent(CursorClickVisualStyle.self, forKey: .clickStyle) ?? .ring
    self.clickColorHex = try container.decodeIfPresent(String.self, forKey: .clickColorHex) ?? "#C8E94A"
  }

  private static func clampScale(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 1.25 }
    return min(3.0, max(0.75, value))
  }

  private static func clampUnitDouble(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    return min(1.0, max(0.0, value))
  }
}

/// Complete persisted cursor recording bundle serialized into `ProjectManifest.cursorCaptureJSON`.
public struct CursorCaptureBundle: Codable, Equatable, Sendable {
  public var metadata: CursorCaptureMetadata
  public var settings: CursorRenderSettings
  public var samples: [CursorSample]

  public init(
    metadata: CursorCaptureMetadata = CursorCaptureMetadata(),
    settings: CursorRenderSettings = CursorRenderSettings(),
    samples: [CursorSample] = []
  ) {
    self.metadata = metadata
    self.settings = settings
    self.samples = samples
  }

  private enum CodingKeys: String, CodingKey {
    case metadata
    case settings
    case samples
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.metadata = try container.decodeIfPresent(CursorCaptureMetadata.self, forKey: .metadata)
      ?? CursorCaptureMetadata()
    self.settings = try container.decodeIfPresent(CursorRenderSettings.self, forKey: .settings)
      ?? CursorRenderSettings()
    self.samples = try container.decodeIfPresent([CursorSample].self, forKey: .samples) ?? []
  }
}

/// Deterministic evaluated cursor pose at a single frame timestamp.
public struct SmoothedCursorState: Equatable, Sendable {
  public let position: CGPoint
  /// Normalized screen units per second, driving subtle directional motion blur.
  public let velocity: CGVector
  public let shape: CursorShapeKind
  public let isPressed: Bool
  public let isVisible: Bool

  public init(
    position: CGPoint,
    velocity: CGVector,
    shape: CursorShapeKind,
    isPressed: Bool,
    isVisible: Bool
  ) {
    self.position = position
    self.velocity = velocity
    self.shape = shape
    self.isPressed = isPressed
    self.isVisible = isVisible
  }
}

/// Enforces the zero-double-cursor invariant and deterministic timestamp-based cursor smoothing.
public enum CursorRenderPolicy {
  /// Returns `true` only when the screen recording intentionally omitted the macOS system cursor,
  /// synthetic cursor rendering is enabled, and captured cursor samples are present.
  public static func shouldRenderSyntheticCursor(bundle: CursorCaptureBundle?) -> Bool {
    guard let bundle else { return false }
    guard !bundle.metadata.bakedSystemCursor else { return false }
    guard bundle.settings.enabled else { return false }
    return !bundle.samples.isEmpty
  }

  /// Evaluates cursor position, velocity, shape, press state, and visibility deterministically at `time`.
  /// Uses a symmetric timestamp-based Gaussian kernel (`ZoomEvaluator` style) so scrubbing,
  /// playback, and offline export produce identical poses regardless of frame request order.
  public static func smoothedCursorState(
    at time: Double,
    samples: [CursorSample],
    smoothing: Double
  ) -> SmoothedCursorState? {
    guard !samples.isEmpty, time.isFinite else { return nil }

    let ordered = ensureSorted(samples)
    let clampedSmoothing = smoothing.isFinite ? min(1.0, max(0.0, smoothing)) : 0.0
    let reference = nearestSample(at: time, in: ordered)
    let position = evaluatePosition(at: time, in: ordered, smoothing: clampedSmoothing)

    let velocity: CGVector
    if ordered.count >= 2, let firstT = ordered.first?.timestamp, let lastT = ordered.last?.timestamp {
      let dt = 1.0 / 240.0
      if time < firstT - dt || time > lastT + dt {
        velocity = .zero
      } else {
        let t0 = max(firstT, time - dt)
        let t1 = min(lastT, time + dt)
        let span = t1 - t0
        if span > 1e-6 {
          let p0 = evaluatePosition(at: t0, in: ordered, smoothing: clampedSmoothing)
          let p1 = evaluatePosition(at: t1, in: ordered, smoothing: clampedSmoothing)
          velocity = CGVector(
            dx: (p1.x - p0.x) / CGFloat(span),
            dy: (p1.y - p0.y) / CGFloat(span)
          )
        } else {
          velocity = .zero
        }
      }
    } else {
      velocity = .zero
    }

    return SmoothedCursorState(
      position: position,
      velocity: velocity,
      shape: reference.shape,
      isPressed: reference.isPressed,
      isVisible: reference.isVisible
    )
  }

  private static func ensureSorted(_ samples: [CursorSample]) -> [CursorSample] {
    guard samples.count > 1 else { return samples }
    for idx in 1..<samples.count where samples[idx].timestamp < samples[idx - 1].timestamp {
      return samples.sorted { $0.timestamp < $1.timestamp }
    }
    return samples
  }

  private static func lowerBound(for targetTime: Double, in samples: [CursorSample]) -> Int {
    var lo = 0
    var hi = samples.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if samples[mid].timestamp < targetTime {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }

  private static func nearestSample(at time: Double, in samples: [CursorSample]) -> CursorSample {
    let idx = lowerBound(for: time, in: samples)
    if idx == 0 { return samples[0] }
    if idx >= samples.count { return samples[samples.count - 1] }
    let prev = samples[idx - 1]
    let next = samples[idx]
    return (time - prev.timestamp) <= (next.timestamp - time) ? prev : next
  }

  private static func linearPosition(at time: Double, in samples: [CursorSample]) -> CGPoint {
    let idx = lowerBound(for: time, in: samples)
    if idx == 0 { return samples[0].normalizedPoint }
    if idx >= samples.count { return samples[samples.count - 1].normalizedPoint }
    let prev = samples[idx - 1]
    let next = samples[idx]
    let span = next.timestamp - prev.timestamp
    guard span > 1e-9 else { return next.normalizedPoint }
    let u = CGFloat(min(1.0, max(0.0, (time - prev.timestamp) / span)))
    return CGPoint(
      x: min(1, max(0, prev.normalizedX + (next.normalizedX - prev.normalizedX) * u)),
      y: min(1, max(0, prev.normalizedY + (next.normalizedY - prev.normalizedY) * u))
    )
  }

  private static func evaluatePosition(
    at time: Double,
    in samples: [CursorSample],
    smoothing: Double
  ) -> CGPoint {
    if samples.count == 1 {
      return samples[0].normalizedPoint
    }
    if smoothing <= 0.0001 {
      return linearPosition(at: time, in: samples)
    }

    let sigma = 0.09 * smoothing
    let radius = max(0.015, sigma * 3.0)
    let lo = lowerBound(for: time - radius, in: samples)

    var visibleX = 0.0
    var visibleY = 0.0
    var visibleSum = 0.0
    var allX = 0.0
    var allY = 0.0
    var allSum = 0.0

    for sample in samples[lo...] {
      if sample.timestamp > time + radius { break }
      let delta = (sample.timestamp - time) / sigma
      let weight = exp(-0.5 * delta * delta)
      allX += Double(sample.normalizedX) * weight
      allY += Double(sample.normalizedY) * weight
      allSum += weight
      if sample.isVisible {
        visibleX += Double(sample.normalizedX) * weight
        visibleY += Double(sample.normalizedY) * weight
        visibleSum += weight
      }
    }

    if visibleSum > 1e-12 {
      return CGPoint(
        x: min(1, max(0, CGFloat(visibleX / visibleSum))),
        y: min(1, max(0, CGFloat(visibleY / visibleSum)))
      )
    }
    if allSum > 1e-12 {
      return CGPoint(
        x: min(1, max(0, CGFloat(allX / allSum))),
        y: min(1, max(0, CGFloat(allY / allSum)))
      )
    }
    return linearPosition(at: time, in: samples)
  }
}

extension ProjectManifest {
  public func loadCursorCaptureBundle() -> CursorCaptureBundle? {
    guard let data = cursorCaptureJSON else { return nil }
    return try? JSONDecoder().decode(CursorCaptureBundle.self, from: data)
  }

  public mutating func saveCursorCaptureBundle(_ bundle: CursorCaptureBundle) {
    cursorCaptureJSON = try? JSONEncoder().encode(bundle)
    bumpRevision()
  }

  /// Always `true` for legacy manifests without an explicit independent cursor bundle.
  public var hasBakedSystemCursor: Bool {
    loadCursorCaptureBundle()?.metadata.bakedSystemCursor ?? true
  }
}
