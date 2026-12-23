@preconcurrency import AVFoundation
import Foundation
import FrameCore
import FrameEngine
import Testing

@Test func pointerTracksMotionWithinBounds() {
  let click = ClickEvent(timestamp: 1, normalizedX: 0.5, normalizedY: 0.5)
  let zoom = ZoomEvaluator.buildSegments(from: [click], strength: 2)
  let path = (0...25).map { i in
    ClickEvent(timestamp: 1 + Double(i) / 25, normalizedX: 0.5 + Double(i) / 50, normalizedY: 0.5)
  }
  func crop(_ time: Double) -> CGRect {
    ZoomEvaluator.normalizedViewport(at: time, segments: zoom, clicks: [click], pointerPath: path)
  }
  #expect(abs(crop(1.4).midX - 0.7) < 0.01)
  #expect(crop(1.8).maxX <= 1)
  #expect(crop(1.4) == crop(1.4))
  var fixed = zoom
  fixed[0].followPointer = false
  #expect(ZoomEvaluator.normalizedViewport(at: 1.4, segments: fixed, pointerPath: path).midX == 0.5)
}

@Test func subtitleBrandingRoundTrip() throws {
  var track = SubtitleTrack(cues: [SubtitleCue(startTime: 0, endTime: 1, text: "Test")])
  let original = try JSONDecoder().decode(SubtitleTrack.self, from: JSONEncoder().encode(track))
  #expect(LocalTranscriber.overlayFrame(from: original, at: 0.1)?.backgroundOpacity == 0.78)
  track.style.backgroundOpacity = 0.35
  track.style.backgroundColorHex = "#204080"
  track.style.textOpacity = 0.9
  track.style.textColorHex = "#FFFFAA"
  track.style.highlightColorHex = "#FF0055"
  let decoded = try JSONDecoder().decode(SubtitleTrack.self, from: JSONEncoder().encode(track))
  let overlay = try #require(LocalTranscriber.overlayFrame(from: decoded, at: 0.1))
  #expect(overlay.backgroundColorHex == "#204080")
  #expect(overlay.backgroundOpacity == 0.35)
  #expect(overlay.textOpacity == 0.9)
  #expect(overlay.textColorHex == "#FFFFAA")
  #expect(overlay.highlightColorHex == "#FF0055")
}

@Test("Preview renders at full canvas resolution in both orientations")
@MainActor func fullResolutionPreview() async throws {
  for orientation in [Orientation.vertical, .horizontal] {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (package, manifest) = try await SyntheticTakeGenerator.createTake(
      in: folder, orientation: orientation, durationSeconds: 0.5, flashTimes: [])
    let item = try await ExportEngine().makePreviewPlayerItem(package: package, manifest: manifest)
    let composition = try #require(item.videoComposition)
    #expect(composition.renderSize == manifest.capture.canvasSize)
    #expect(composition.renderScale == 1)
  }
}
