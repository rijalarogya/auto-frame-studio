import CoreGraphics
import Foundation

/// A single click recorded inside the Auto Frame desktop guide.
/// Normalized coordinates are top-left (`0...1`) inside the captured screen guide.
public struct ClickEvent: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  /// Session-relative timestamp in seconds (pauses already subtracted).
  public let timestamp: Double
  public let normalizedX: CGFloat
  public let normalizedY: CGFloat

  public init(id: UUID = UUID(), timestamp: Double, normalizedX: CGFloat, normalizedY: CGFloat) {
    self.id = id
    self.timestamp = max(0, timestamp)
    self.normalizedX = min(1, max(0, normalizedX))
    self.normalizedY = min(1, max(0, normalizedY))
  }

  public var normalizedPoint: CGPoint { CGPoint(x: normalizedX, y: normalizedY) }
}

public enum ZoomEasing: String, Codable, Equatable, Sendable, CaseIterable {
  case easeInOut
  case smoothStep
  case linear
}

/// An editable click-zoom segment on the timeline (Screen 09).
public struct ZoomSegment: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public var startTime: Double
  public var endTime: Double
  public var strength: CGFloat
  public var focusX: CGFloat
  public var focusY: CGFloat
  public var easeDuration: Double
  public var easing: ZoomEasing
  public var followPointer: Bool

  public init(
    id: UUID = UUID(),
    startTime: Double,
    endTime: Double,
    strength: CGFloat = 1.6,
    focusX: CGFloat = 0.5,
    focusY: CGFloat = 0.5,
    easeDuration: Double = 0.65,
    easing: ZoomEasing = .easeInOut,
    followPointer: Bool = false
  ) {
    self.id = id
    self.startTime = max(0, startTime)
    self.endTime = max(self.startTime + 0.15, endTime)
    self.strength = min(3.0, max(1.05, strength))
    self.focusX = min(1, max(0, focusX))
    self.focusY = min(1, max(0, focusY))
    self.easeDuration = max(0.05, min((self.endTime - self.startTime) / 2.2, easeDuration))
    self.easing = easing
    self.followPointer = followPointer
  }

  public var duration: Double { max(0, endTime - startTime) }
  public var focusPoint: CGPoint { CGPoint(x: focusX, y: focusY) }
}

public struct ZoomFrameState: Equatable, Sendable {
  public let viewport: CGRect
  /// Eased zoom progress in `0...1` (`0` = resting, `1` = peak zoom).
  public let progress: CGFloat
  /// Effective zoom scale (`1.0` = resting, up to `segment.strength` at peak).
  public let scale: CGFloat
  /// Normalized `0...1` top-left focus point in screen space.
  public let focusPoint: CGPoint

  public init(viewport: CGRect, progress: CGFloat, scale: CGFloat, focusPoint: CGPoint) {
    self.viewport = viewport
    self.progress = min(1, max(0, progress))
    self.scale = max(1, scale)
    self.focusPoint = CGPoint(x: min(1, max(0, focusPoint.x)), y: min(1, max(0, focusPoint.y)))
  }

  public static let resting = ZoomFrameState(
    viewport: CGRect(x: 0, y: 0, width: 1, height: 1),
    progress: 0,
    scale: 1,
    focusPoint: CGPoint(x: 0.5, y: 0.5)
  )
}

/// Evaluates click events into editable `ZoomSegment`s and computes bounded normalized viewports.
public enum ZoomEvaluator {
  /// Builds non-overlapping `ZoomSegment`s from timestamped clicks, coalescing quick repeats
  /// within `coalesceWindow` seconds so rapid clicks hold and smoothly retarget without jank.
  public static func buildSegments(
    from clicks: [ClickEvent],
    strength: CGFloat = 1.6,
    holdDuration: Double = 0.85,
    easeDuration: Double = 0.68,
    coalesceWindow: Double = 0.75,
    clipDuration: Double? = nil
  ) -> [ZoomSegment] {
    let sorted = clicks.sorted { $0.timestamp < $1.timestamp }
    guard !sorted.isEmpty else { return [] }

    var segments: [ZoomSegment] = []
    for click in sorted {
      let desiredStart = max(0, click.timestamp - easeDuration * 0.58)
      let desiredEndRaw = click.timestamp + holdDuration + easeDuration
      let desiredEnd = clipDuration.map { min($0, desiredEndRaw) } ?? desiredEndRaw
      guard desiredEnd > desiredStart + 0.15 else { continue }

      if var last = segments.last, click.timestamp <= last.endTime + coalesceWindow {
        // Coalesce quick repeat click: extend hold and blend focus toward latest click.
        last.endTime = max(last.endTime, desiredEnd)
        last.followPointer = true
        segments[segments.count - 1] = last
      } else {
        segments.append(
          ZoomSegment(
            startTime: desiredStart,
            endTime: desiredEnd,
            strength: strength,
            focusX: click.normalizedX,
            focusY: click.normalizedY,
            easeDuration: easeDuration,
            followPointer: true
          )
        )
      }
    }
    return segments
  }

  /// Evaluates the full zoom state (bounded normalized viewport, eased progress, scale, and focus point)
  /// at `time`. Returns `.resting` when outside all zoom segments.
  public static func evaluate(
    at time: Double,
    segments: [ZoomSegment],
    clicks: [ClickEvent] = [],
    pointerPath: [ClickEvent] = []
  ) -> ZoomFrameState {
    guard let active = segments.first(where: { time >= $0.startTime && time <= $0.endTime }) else {
      return .resting
    }

    let elapsed = time - active.startTime
    let remaining = active.endTime - time
    let ease = max(0.05, min(active.easeDuration, active.duration / 2.0))

    let progress: CGFloat
    if elapsed < ease {
      progress = applyEasing(CGFloat(elapsed / ease), mode: active.easing)
    } else if remaining < ease {
      progress = applyEasing(CGFloat(remaining / ease), mode: active.easing)
    } else {
      progress = 1.0
    }

    let currentScale = 1 + (active.strength - 1) * progress
    guard currentScale > 1.0001 else {
      return .resting
    }

    // Optional smooth focus tracking across rapid clicks inside the same segment.
    // Interpolate *bounded* targets. Clamping the intermediate focus instead
    // creates a stop/start at the edge and a sideways kick during zoom-out.
    func target(_ point: CGPoint) -> CGPoint {
      boundedViewport(scale: active.strength, focus: point).origin
    }
    var rawFocus = active.focusPoint
    var focus = target(active.focusPoint)
    if active.followPointer, !pointerPath.isEmpty,
       let point = trackedFocus(at: time, segment: active, samples: pointerPath) {
      rawFocus = point
      focus = target(point)
    } else if active.followPointer {
      let segmentClicks = clicks
        .filter { $0.timestamp >= active.startTime && $0.timestamp <= active.endTime }
        .sorted { $0.timestamp < $1.timestamp }
      if let first = segmentClicks.first {
        rawFocus = first.normalizedPoint
        focus = target(first.normalizedPoint)
      }
      for (prev, next) in zip(segmentClicks, segmentClicks.dropFirst()) {
        // Overlapping, equal-length ramps keep rapid retargets continuous
        // without relying on the order in which the player requests frames.
        let start = max(active.startTime, max(prev.timestamp - 0.1, next.timestamp - 0.54))
        if time <= start { break }
        let u = applyEasing(CGFloat((time - start) / 0.62), mode: .easeInOut)
        let from = target(prev.normalizedPoint), to = target(next.normalizedPoint)
        focus.x += (to.x - from.x) * u
        focus.y += (to.y - from.y) * u
        rawFocus.x += (next.normalizedX - prev.normalizedX) * u
        rawFocus.y += (next.normalizedY - prev.normalizedY) * u
      }
    }

    let ratio = progress * active.strength / currentScale
    let viewport = CGRect(x: focus.x * ratio, y: focus.y * ratio, width: 1 / currentScale, height: 1 / currentScale)
    return ZoomFrameState(viewport: viewport, progress: progress, scale: currentScale, focusPoint: rawFocus)
  }

  /// Evaluates the bounded normalized viewport `(x, y, width, height)` in `0...1` top-left space
  /// at `time`. Returns full `(0, 0, 1, 1)` when outside all zoom segments.
  /// Always clamps inside `[0, 1] × [0, 1]` so corner clicks never reveal out-of-bounds margins.
  public static func normalizedViewport(
    at time: Double,
    segments: [ZoomSegment],
    clicks: [ClickEvent] = [],
    pointerPath: [ClickEvent] = []
  ) -> CGRect {
    evaluate(at: time, segments: segments, clicks: clicks, pointerPath: pointerPath).viewport
  }

  // Timestamp-based sampling keeps scrubbing, playback and export identical.
  // Use a symmetric kernel to suppress jitter without trailing the pointer.
  private static func trackedFocus(at time: Double, segment: ZoomSegment, samples: [ClickEvent]) -> CGPoint? {
    var lo = 0, hi = samples.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if samples[mid].timestamp < max(segment.startTime, time - 0.16) { lo = mid + 1 }
      else { hi = mid }
    }
    var x = 0.0, y = 0.0, sum = 0.0
    for sample in samples[lo...] {
      if sample.timestamp > min(time + 0.16, segment.endTime) { break }
      let delta = (sample.timestamp - time) / 0.07
      let weight = exp(-0.5 * delta * delta)
      x += sample.normalizedX * weight
      y += sample.normalizedY * weight
      sum += weight
    }
    if sum > 0 { return CGPoint(x: x / sum, y: y / sum) }
    if lo > 0, samples[lo - 1].timestamp >= segment.startTime,
       samples[lo - 1].timestamp <= segment.endTime { return samples[lo - 1].normalizedPoint }
    return nil
  }

  /// Computes a normalized viewport of size `(1/scale, 1/scale)` centered on `focus`
  /// and strictly clamped inside `[0, 1] × [0, 1]`.
  public static func boundedViewport(scale: CGFloat, focus: CGPoint) -> CGRect {
    let clampedScale = max(1.0, scale)
    let w = 1.0 / clampedScale
    let h = 1.0 / clampedScale
    let fx = min(1.0, max(0.0, focus.x))
    let fy = min(1.0, max(0.0, focus.y))
    let x = min(1.0 - w, max(0.0, fx - w / 2.0))
    let y = min(1.0 - h, max(0.0, fy - h / 2.0))
    return CGRect(x: x, y: y, width: w, height: h)
  }

  /// Records a click only if `globalTopLeftPoint` lies inside `guide`.
  /// Outside clicks return `nil` immediately and never create a zoom.
  public static func recordClickIfInside(
    globalTopLeftPoint: CGPoint,
    guide: CGRect,
    timestamp: Double
  ) -> ClickEvent? {
    guard let norm = Coordinates.normalized(globalTopLeftPoint, in: guide) else {
      return nil
    }
    return ClickEvent(timestamp: timestamp, normalizedX: norm.x, normalizedY: norm.y)
  }

  private static func applyEasing(_ t: CGFloat, mode: ZoomEasing) -> CGFloat {
    let u = min(1, max(0, t))
    switch mode {
    case .linear:
      return u
    case .smoothStep:
      return u * u * (3 - 2 * u)
    case .easeInOut:
      return u * u * u * (10 + u * (6 * u - 15))
    }
  }
}

extension ProjectManifest {
  public func loadClicks() -> [ClickEvent] {
    guard let data = clicksJSON else { return [] }
    return (try? JSONDecoder().decode([ClickEvent].self, from: data)) ?? []
  }

  public mutating func saveClicks(_ clicks: [ClickEvent]) {
    clicksJSON = try? JSONEncoder().encode(clicks)
  }

  public func loadZoomSegments() -> [ZoomSegment] {
    guard let data = zoomsJSON else { return [] }
    return (try? JSONDecoder().decode([ZoomSegment].self, from: data)) ?? []
  }

  public mutating func saveZoomSegments(_ segments: [ZoomSegment]) {
    zoomsJSON = try? JSONEncoder().encode(segments)
    bumpRevision()
  }
}
