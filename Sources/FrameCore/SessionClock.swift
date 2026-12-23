import Foundation

/// Deterministic shared-clock timeline mapper for synchronized multi-track capture.
/// Converts raw source timestamps into session-relative timestamps while subtracting
/// identical pause intervals from screen, camera, microphone, system audio, and clicks.
public struct SessionClock: Equatable, Sendable {
  public private(set) var sessionStart: Double?
  public private(set) var completedPauses: [PauseRange] = []
  public private(set) var activePauseStart: Double?

  public init() {}

  public var isPaused: Bool { activePauseStart != nil }

  public mutating func begin(at rawSeconds: Double) {
    if sessionStart == nil {
      sessionStart = rawSeconds
    }
  }

  public mutating func pause(at rawSeconds: Double) {
    guard sessionStart != nil, activePauseStart == nil else { return }
    activePauseStart = rawSeconds
  }

  public mutating func resume(at rawSeconds: Double) {
    guard let pauseStart = activePauseStart else { return }
    if rawSeconds > pauseStart {
      completedPauses.append(PauseRange(startSeconds: pauseStart, endSeconds: rawSeconds))
    }
    activePauseStart = nil
  }

  /// Maps a raw timestamp on the shared clock to a continuous recording timestamp.
  /// Returns `nil` if the timestamp falls inside a paused interval or before session start.
  public func recordingTime(for rawSeconds: Double) -> Double? {
    guard let start = sessionStart, rawSeconds >= start else { return nil }
    if let active = activePauseStart, rawSeconds >= active {
      return nil
    }
    var pausedBefore: Double = 0
    for pause in completedPauses {
      if rawSeconds >= pause.startSeconds && rawSeconds < pause.endSeconds {
        return nil
      }
      if rawSeconds >= pause.endSeconds {
        pausedBefore += pause.duration
      }
    }
    return max(0, (rawSeconds - start) - pausedBefore)
  }

  public func elapsed(at rawSeconds: Double) -> Double {
    guard let start = sessionStart else { return 0 }
    return max(0, (activePauseStart ?? rawSeconds) - start - totalPausedDuration)
  }

  public var totalPausedDuration: Double {
    completedPauses.reduce(0) { $0 + $1.duration }
  }
}

/// Evaluates frame drop rates and separates static screen intervals from dropped capture frames.
public struct CaptureHealthReport: Equatable, Sendable {
  public let capturedFrames: Int
  public let droppedFrames: Int
  public let staticIdleIntervals: Int
  public let maxQueueDepth: Int

  public init(
    capturedFrames: Int,
    droppedFrames: Int,
    staticIdleIntervals: Int = 0,
    maxQueueDepth: Int = 0
  ) {
    self.capturedFrames = max(0, capturedFrames)
    self.droppedFrames = max(0, droppedFrames)
    self.staticIdleIntervals = max(0, staticIdleIntervals)
    self.maxQueueDepth = max(0, maxQueueDepth)
  }

  public var dropFraction: Double {
    let total = capturedFrames + droppedFrames
    guard total > 0 else { return 0 }
    return Double(droppedFrames) / Double(total)
  }

  /// Target from docs/PLAN.md: under 0.1% dropped frames under continuous motion.
  public var meetsDropTarget: Bool { dropFraction < 0.001 }

  public var isOverloaded: Bool { dropFraction >= 0.02 || maxQueueDepth >= 8 }
}

/// Verifies A/V sync alignment between visual flash timestamps and audio tone timestamps.
public struct AVSyncMeasurement: Equatable, Sendable {
  public let startErrorSeconds: Double
  public let middleErrorSeconds: Double
  public let endErrorSeconds: Double

  public init(startErrorSeconds: Double, middleErrorSeconds: Double, endErrorSeconds: Double) {
    self.startErrorSeconds = startErrorSeconds
    self.middleErrorSeconds = middleErrorSeconds
    self.endErrorSeconds = endErrorSeconds
  }

  public var maxAbsoluteErrorMs: Double {
    max(abs(startErrorSeconds), max(abs(middleErrorSeconds), abs(endErrorSeconds))) * 1000.0
  }

  /// Target from docs/PLAN.md: absolute A/V error below one frame (33.3 ms at 30 fps).
  public var withinOneFrameAt30FPS: Bool {
    maxAbsoluteErrorMs < 33.333
  }
}
