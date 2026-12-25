import Foundation

public enum MediaLayer: String, Codable, Sendable, CaseIterable {
  case screen = "Screen", camera = "Camera"
  public var pairedAudio: String { self == .camera ? "Microphone" : "System audio" }
}

public struct LayerClip: Identifiable, Equatable, Sendable {
  public let layer: MediaLayer
  public let start: Double
  public let duration: Double
  public let sourceStart: Double
  public let hidden: Bool
  public let muted: Bool
  public let audioSilent: Bool
  public var id: Double { sourceStart }
  public var end: Double { start + duration }
  public var sourceRange: Range<Double> { sourceStart..<(sourceStart + duration) }
}

/// Independent edits stay in source time. A lift leaves the other layer in
/// sync. Only a linked ripple changes the output clock.
public struct LayerEdits: Codable, Equatable, Sendable {
  public var linked = true
  private var cuts: [MediaLayer: Set<Double>] = [:]
  private var hidden: [MediaLayer: [Range<Double>]] = [:]
  private var keepAudio: [MediaLayer: [Range<Double>]] = [:]
  private var muted: [MediaLayer: [Range<Double>]] = [:]

  public init() {}

  public func clips(_ layer: MediaLayer, in timeline: EditTimeline) -> [LayerClip] {
    let boundaries = linked ? (cuts[.screen] ?? []).union(cuts[.camera] ?? []) : cuts[layer] ?? []
    var cursor = 0.0
    var result: [LayerClip] = []
    for segment in timeline.segments {
      let points = [segment.start] + boundaries.filter { $0 > segment.start + 0.00001 && $0 < segment.end - 0.00001 }.sorted() + [segment.end]
      for (a, b) in zip(points, points.dropFirst()) {
        let mid = (a + b) / 2
        let lifted = hidden[layer]?.contains { $0.contains(mid) } == true
        let silent = muted[layer]?.contains { $0.contains(mid) } == true
        let keep = keepAudio[layer]?.contains { $0.contains(mid) } == true
        result.append(LayerClip(layer: layer, start: cursor, duration: b - a, sourceStart: a,
          hidden: lifted, muted: silent, audioSilent: lifted ? !keep : silent))
        cursor += b - a
      }
    }
    return result
  }

  @discardableResult
  public mutating func split(_ layer: MediaLayer, at time: Double, in timeline: EditTimeline) -> Bool {
    guard let clip = clips(layer, in: timeline).first(where: { time >= $0.start + 0.05 && time <= $0.end - 0.05 }) else { return false }
    for target in linked ? MediaLayer.allCases : [layer] {
      cuts[target, default: []].insert(clip.sourceStart + (time - clip.start))
    }
    return true
  }

  public func canLift(_ clip: LayerClip, in timeline: EditTimeline) -> Bool {
    guard !linked else { return false }
    if clip.hidden { return true }
    return !clips(clip.layer == .screen ? .camera : .screen, in: timeline).contains {
      $0.hidden && $0.start < clip.end - 0.00001 && $0.end > clip.start + 0.00001
    }
  }

  public mutating func toggleLift(_ clip: LayerClip, in timeline: EditTimeline) {
    guard canLift(clip, in: timeline) else { return }
    cuts[clip.layer, default: []].formUnion([clip.sourceStart, clip.sourceRange.upperBound])
    Self.set(clip, in: &hidden, remove: clip.hidden)
    Self.set(clip, in: &keepAudio, remove: true)
  }

  public mutating func toggleMute(_ clip: LayerClip) {
    cuts[clip.layer, default: []].formUnion([clip.sourceStart, clip.sourceRange.upperBound])
    if clip.hidden {
      Self.set(clip, in: &keepAudio, remove: !clip.audioSilent)
    } else {
      Self.set(clip, in: &muted, remove: clip.muted)
    }
  }

  private static func set(_ clip: LayerClip, in table: inout [MediaLayer: [Range<Double>]], remove: Bool) {
    let r = clip.sourceRange
    if !remove { table[clip.layer, default: []].append(r); return }
    table[clip.layer] = table[clip.layer, default: []].flatMap { existing -> [Range<Double>] in
      if !existing.overlaps(r) { return [existing] }
      var parts: [Range<Double>] = []
      if existing.lowerBound < r.lowerBound { parts.append(existing.lowerBound..<r.lowerBound) }
      if existing.upperBound > r.upperBound { parts.append(r.upperBound..<existing.upperBound) }
      return parts
    }
  }
}

extension Array where Element == LayerClip {
  /// Source-to-output arithmetic can put a cut a fraction of a microsecond
  /// past the playhead. A cut belongs to the clip on its right.
  public func clip(at time: Double) -> LayerClip? {
    first { time + 1e-6 < $0.end } ?? last
  }
}

extension EditTimeline {
  /// Mirror the transport Delete action. Never ripple an unlinked or only clip.
  public func linkedDeletionTarget(layer: MediaLayer, at time: Double) -> LayerClip? {
    guard layers.linked else { return nil }
    let clips = layers.clips(layer, in: self)
    guard clips.count > 1 else { return nil }
    return clips.clip(at: time)
  }
}
