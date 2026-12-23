import Foundation

/// A kept contiguous range of the immutable source media (in source seconds).
public struct TimeRangeSegment: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public var start: Double
  public var end: Double

  public init(id: UUID = UUID(), start: Double, end: Double) {
    self.id = id
    self.start = max(0, start)
    self.end = max(self.start, end)
  }

  public var duration: Double { max(0, end - start) }
}

/// Non-destructive edit list and bidirectional time map over immutable source recordings.
/// Drives `AVMutableComposition`, audio mix, clicks, zooms, and subtitles in lockstep.
public struct EditTimeline: Codable, Equatable, Sendable {
  private var layerEdits: LayerEdits?
  public var layers: LayerEdits {
    get { layerEdits ?? LayerEdits() }
    set { layerEdits = newValue }
  }
  public let sourceDuration: Double
  public private(set) var segments: [TimeRangeSegment]

  public init(sourceDuration: Double, segments: [TimeRangeSegment]? = nil) {
    let clampedDur = max(0.033, sourceDuration)
    self.sourceDuration = clampedDur
    if let segments, !segments.isEmpty {
      self.segments = Self.normalized(segments, maxDuration: clampedDur)
    } else {
      self.segments = [TimeRangeSegment(start: 0, end: clampedDur)]
    }
  }

  public var outputDuration: Double {
    segments.reduce(0) { $0 + $1.duration }
  }

  /// Maps an output timeline timestamp (0...outputDuration) into immutable source media time.
  public func sourceTime(forOutputTime outputTime: Double) -> Double? {
    guard outputTime >= -1e-6 else { return nil }
    var cursor: Double = 0
    for (idx, seg) in segments.enumerated() {
      let segEnd = cursor + seg.duration
      let isLast = idx == segments.count - 1
      if outputTime < segEnd || (isLast && outputTime <= segEnd + 1e-6) {
        let local = min(seg.duration, max(0, outputTime - cursor))
        return seg.start + local
      }
      cursor = segEnd
    }
    return nil
  }

  /// Maps an immutable source media timestamp into post-edit output time.
  /// Returns `nil` if that source moment was trimmed or ripple-deleted.
  public func outputTime(forSourceTime sourceTime: Double) -> Double? {
    var cursor: Double = 0
    for seg in segments {
      if sourceTime >= seg.start - 1e-6 && sourceTime <= seg.end + 1e-6 {
        let local = min(seg.duration, max(0, sourceTime - seg.start))
        return cursor + local
      }
      cursor += seg.duration
    }
    return nil
  }

  /// Maps source-timed `ClickEvent`s into output timeline time, dropping clicks inside cut regions.
  public func mappedClicks(from sourceClicks: [ClickEvent]) -> [ClickEvent] {
    sourceClicks.compactMap { click in
      guard let outT = outputTime(forSourceTime: click.timestamp) else { return nil }
      return ClickEvent(id: click.id, timestamp: outT, normalizedX: click.normalizedX, normalizedY: click.normalizedY)
    }
  }

  /// A blade cut without a deletion is continuous for captions and motion.
  public var continuousRanges: [TimeRangeSegment] {
    var ranges: [TimeRangeSegment] = []
    for seg in segments {
      if let last = ranges.last, abs(last.end - seg.start) < 0.000001 {
        ranges[ranges.count - 1].end = seg.end
      } else { ranges.append(seg) }
    }
    return ranges
  }

  /// Maps source-timed `ZoomSegment`s across all active timeline segments so zooms stay aligned after cuts.
  public func mappedZoomSegments(from sourceZooms: [ZoomSegment]) -> [ZoomSegment] {
    var result: [ZoomSegment] = []
    var cursor: Double = 0
    for seg in continuousRanges {
      for zoom in sourceZooms {
        let overlapStart = max(seg.start, zoom.startTime)
        let overlapEnd = min(seg.end, zoom.endTime)
        if overlapEnd - overlapStart > 0.05 {
          let outStart = cursor + (overlapStart - seg.start)
          let outEnd = cursor + (overlapEnd - seg.start)
          result.append(
            ZoomSegment(
              id: zoom.id,
              startTime: outStart,
              endTime: outEnd,
              strength: zoom.strength,
              focusX: zoom.focusX,
              focusY: zoom.focusY,
              easeDuration: zoom.easeDuration,
              easing: zoom.easing,
              followPointer: zoom.followPointer
            )
          )
        }
      }
      cursor += seg.duration
    }
    return result.sorted { $0.startTime < $1.startTime }
  }

  /// Splits the segment containing `outputTime` into two adjacent segments at `outputTime`.
  @discardableResult
  public mutating func split(atOutputTime outputTime: Double, minimumSegmentDuration: Double = 0.05) -> Bool {
    var cursor: Double = 0
    for (idx, seg) in segments.enumerated() {
      let segEnd = cursor + seg.duration
      if outputTime > cursor + minimumSegmentDuration && outputTime < segEnd - minimumSegmentDuration {
        let splitSource = seg.start + (outputTime - cursor)
        let left = TimeRangeSegment(start: seg.start, end: splitSource)
        let right = TimeRangeSegment(start: splitSource, end: seg.end)
        segments.replaceSubrange(idx...idx, with: [left, right])
        return true
      }
      cursor = segEnd
    }
    return false
  }

  /// Trims the start and/or end of a single segment within `[0, sourceDuration]` without overlapping neighbors.
  @discardableResult
  public mutating func trim(segmentID: UUID, newStart: Double, newEnd: Double, minimumDuration: Double = 0.05) -> Bool {
    guard let idx = segments.firstIndex(where: { $0.id == segmentID }) else { return false }
    let minAllowed = idx > 0 ? segments[idx - 1].end : 0
    let maxAllowed = idx + 1 < segments.count ? segments[idx + 1].start : sourceDuration
    let clampedStart = min(maxAllowed - minimumDuration, max(minAllowed, newStart))
    let clampedEnd = max(clampedStart + minimumDuration, min(maxAllowed, newEnd))
    guard clampedEnd - clampedStart >= minimumDuration else { return false }
    segments[idx].start = clampedStart
    segments[idx].end = clampedEnd
    return true
  }

  /// Ripple-deletes an entire segment by ID (always keeps at least one segment).
  @discardableResult
  public mutating func rippleDelete(segmentID: UUID) -> Bool {
    guard segments.count > 1, let idx = segments.firstIndex(where: { $0.id == segmentID }) else {
      return false
    }
    segments.remove(at: idx)
    return true
  }

  /// Ripple-deletes an arbitrary output range `[outputStart, outputEnd]` (e.g., cutting out a sentence).
  @discardableResult
  public mutating func rippleDelete(outputStart: Double, outputEnd: Double) -> Bool {
    let start = max(0, outputStart)
    let end = min(outputDuration, outputEnd)
    guard end - start > 0.02 else { return false }

    var next: [TimeRangeSegment] = []
    var cursor: Double = 0
    for seg in segments {
      let segOutStart = cursor
      let segOutEnd = cursor + seg.duration
      if segOutEnd <= start || segOutStart >= end {
        next.append(seg)
      } else {
        if start > segOutStart + 0.02 {
          let cutSource = seg.start + (start - segOutStart)
          next.append(TimeRangeSegment(start: seg.start, end: cutSource))
        }
        if end < segOutEnd - 0.02 {
          let cutSource = seg.start + (end - segOutStart)
          next.append(TimeRangeSegment(start: cutSource, end: seg.end))
        }
      }
      cursor = segOutEnd
    }
    guard !next.isEmpty else { return false }
    segments = next
    return true
  }

  private static func normalized(_ raw: [TimeRangeSegment], maxDuration: Double) -> [TimeRangeSegment] {
    raw
      .map { TimeRangeSegment(id: $0.id, start: min(maxDuration, max(0, $0.start)), end: min(maxDuration, max(0, $0.end))) }
      .filter { $0.duration > 0.001 }
      .sorted { $0.start < $1.start }
  }
}

/// Generic value-type Undo / Redo history stack for timeline, zoom, and subtitle edits.
public struct UndoHistory<State: Equatable & Sendable>: Sendable {
  private var undoStack: [State] = []
  private var redoStack: [State] = []
  public private(set) var current: State
  private let maxDepth: Int

  public init(initial: State, maxDepth: Int = 100) {
    self.current = initial
    self.maxDepth = max(1, maxDepth)
  }

  public var canUndo: Bool { !undoStack.isEmpty }
  public var canRedo: Bool { !redoStack.isEmpty }

  public mutating func commit(_ next: State) {
    guard next != current else { return }
    undoStack.append(current)
    if undoStack.count > maxDepth {
      undoStack.removeFirst()
    }
    current = next
    redoStack.removeAll()
  }

  /// Replaces `current` in place without pushing an additional undo step,
  /// used to coalesce continuous slider drags into a single undo action.
  public mutating func replaceCurrent(_ next: State) {
    guard next != current else { return }
    current = next
    redoStack.removeAll()
  }

  @discardableResult
  public mutating func undo() -> State? {
    guard let prev = undoStack.popLast() else { return nil }
    redoStack.append(current)
    current = prev
    return current
  }

  @discardableResult
  public mutating func redo() -> State? {
    guard let next = redoStack.popLast() else { return nil }
    undoStack.append(current)
    current = next
    return current
  }
}

extension ProjectManifest {
  public func loadTimeline() -> EditTimeline {
    if let data = timelineJSON, let decoded = try? JSONDecoder().decode(EditTimeline.self, from: data) {
      return decoded
    }
    return EditTimeline(sourceDuration: capture.durationSeconds)
  }

  public mutating func saveTimeline(_ timeline: EditTimeline) {
    timelineJSON = try? JSONEncoder().encode(timeline)
    bumpRevision()
  }
}
