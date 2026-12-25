import Foundation
import FrameCore
import Testing

struct LayerAndCaptionTests {
  @Test func editsPreserveSyncAndPersist() throws {
    var timeline = EditTimeline(sourceDuration: 9)
    var edit = timeline.layers
    #expect(edit.split(.camera, at: 3, in: timeline) == true)
    edit.linked = false
    #expect(edit.split(.camera, at: 6, in: timeline) == true)
    #expect(edit.clips(.screen, in: timeline).count == 2)
    let cam = edit.clips(.camera, in: timeline)
    #expect(cam.count == 3)
    edit.toggleLift(cam[1], in: timeline)
    let lifted = edit.clips(.camera, in: timeline)[1]
    edit.toggleMute(lifted)
    let voiceOver = edit.clips(.camera, in: timeline)[1]
    #expect(voiceOver.hidden && !voiceOver.audioSilent)
    edit.toggleMute(voiceOver)
    edit.toggleMute(cam[0])
    #expect(!edit.canLift(edit.clips(.screen, in: timeline)[1], in: timeline))
    timeline.layers = edit
    let track = SubtitleTrack(cues: [SubtitleCue(startTime: 0, endTime: 9, text: "one two three four five six seven eight nine")])
    let text = track.paged().mapped(through: timeline).cues.map(\.text).joined(separator: " ")
    #expect(text == "seven eight nine")
    edit.linked = true
    timeline.layers = edit
    #expect(edit.clips(.screen, in: timeline).count == 3)
    #expect(timeline.rippleDelete(outputStart: 0, outputEnd: 3) == true)
    let saved = try JSONDecoder().decode(EditTimeline.self, from: JSONEncoder().encode(timeline))
    #expect(saved == timeline)
    #expect(saved.outputDuration == 6)
    #expect(saved.layers.clips(.camera, in: saved).first?.hidden == true)
    #expect(track.paged().mapped(through: saved).cues.first?.startTime == 3)
  }

  @Test func timedAndImportedPages() throws {
    let words = ["A","quick","test","with","another","pause","here"].enumerated().map { i, value in
      let start = Double(i) * 0.25 + (i >= 5 ? 1 : 0)
      return SubtitleWord(text: value, startTime: start, endTime: start + 0.2)
    }
    let track = SubtitleTrack(cues: [
      SubtitleCue(startTime: 0, endTime: 3, text: words.map(\.text).joined(separator: " "), words: words),
      SubtitleCue(startTime: 3, endTime: 6, text: "one two three four five six seven eight nine")
    ]).paged()
    #expect(track.cues.allSatisfy { $0.text.split(separator: " ").count <= 4 })
    #expect(track.cue(at: 1)?.text == "another")
    #expect(track.cue(at: 1.8) == nil)
    #expect(track.cue(at: 2.3)?.activeWord(at: 2.3) == "pause")
    #expect(track.cue(at: 5.9)?.text == "nine")
    #expect(zip(track.cues, track.cues.dropFirst()).allSatisfy { $0.endTime <= $1.startTime })
  }

  @Test func bladeCutDoesNotRestartZoomOrCaption() throws {
    var timeline = EditTimeline(sourceDuration: 8)
    #expect(timeline.split(atOutputTime: 4) == true)
    let zoom = ZoomSegment(startTime: 2, endTime: 6, strength: 2, focusX: 0.75, focusY: 0.15)
    let mapped = timeline.mappedZoomSegments(from: [zoom])
    #expect(mapped == [zoom])
    #expect(ZoomEvaluator.normalizedViewport(at: 4, segments: mapped).width == 0.5)
    let cue = SubtitleCue(startTime: 3, endTime: 5, text: "No restart")
    #expect(SubtitleTrack(cues: [cue]).mapped(through: timeline).cues == [cue])
  }

  @Test func panNeverExposesAnEdge() {
    for pane in [CGSize(width: 1080, height: 768), CGSize(width: 420, height: 1080)] {
      let source = CGSize(width: 1280, height: 720)
      for scale: CGFloat in [1, 1.5, 3] {
        let cam = CameraTransform(scale: scale)
        let rect = cam.frame(source: source, pane: pane)
        let moved = cam.panned(by: CGSize(width: -5000, height: 5000), overflow: CGSize(width: rect.width - pane.width, height: rect.height - pane.height))
        let frame = moved.frame(source: source, pane: pane)
        #expect(abs(frame.maxX - pane.width) < 0.001)
        #expect(abs(frame.minY) < 0.001)
        #expect(frame.insetBy(dx: -0.001, dy: -0.001).contains(CGRect(origin: .zero, size: pane)))
      }
    }
  }
}

extension LayerAndCaptionTests {
  @Test func keyboardDeleteRespectsLinkedClipBoundaries() throws {
    var timeline = EditTimeline(sourceDuration: 9)
    #expect(timeline.linkedDeletionTarget(layer: .screen, at: 0) == nil)
    var edits = timeline.layers
    _ = edits.split(.screen, at: 3, in: timeline)
    _ = edits.split(.camera, at: 6, in: timeline)
    timeline.layers = edits
    let middle = try #require(timeline.linkedDeletionTarget(layer: .camera, at: 3))
    #expect(middle.start == 3 && middle.end == 6)
    #expect(timeline.linkedDeletionTarget(layer: .screen, at: 9)?.start == 6)
    timeline.layers.linked = false
    #expect(timeline.linkedDeletionTarget(layer: .camera, at: 4) == nil)
    timeline.layers.linked = true
    _ = timeline.rippleDelete(outputStart: middle.start, outputEnd: middle.end)
    #expect(timeline.outputDuration == 6)
    #expect(timeline.linkedDeletionTarget(layer: .screen, at: 3)?.sourceStart == 6)
  }
}

extension LayerAndCaptionTests {
  @Test func repeatedSplitsAfterRippleKeepTheCorrectSideOfEachCut() throws {
    var timeline = EditTimeline(sourceDuration: 10)
    for (start, end) in [(0.3, 1.1), (0.6, 1.2), (2.1, 2.9)] {
      let before = timeline.continuousRanges
      for time in [start, end] {
        var edits = timeline.layers
        #expect(edits.split(.screen, at: time, in: timeline) == true)
        timeline.layers = edits
      }
      #expect(timeline.continuousRanges == before)
      let middle = try #require(timeline.linkedDeletionTarget(layer: .camera, at: start))
      try #require(abs(middle.start - start) < 1e-9 && abs(middle.end - end) < 1e-9)
      #expect(timeline.rippleDelete(outputStart: middle.start, outputEnd: middle.end) == true)
      timeline = try JSONDecoder().decode(EditTimeline.self, from: JSONEncoder().encode(timeline))
    }
    #expect(abs(timeline.outputDuration - 7.8) < 1e-9)
    #expect(timeline.segments.last?.end == 10)
    #expect(timeline.segments.count == 4)
  }
}
