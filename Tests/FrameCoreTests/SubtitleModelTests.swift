import Foundation
import FrameCore
import Testing

@Suite("M6 Subtitle Model, Editing & SRT Codec")
struct SubtitleModelTests {

  @Test("Edit a word, split a cue, delete a range, and round-trip SRT identically")
  func editSplitDeleteAndSRTRoundTrip() throws {
    var track = SubtitleTrack(
      languageCode: "en-US",
      cues: [
        SubtitleCue(startTime: 0.2, endTime: 2.0, text: "Hello wrld from Auto Frame"),
        SubtitleCue(startTime: 2.2, endTime: 3.5, text: "This sentence gets deleted"),
        SubtitleCue(startTime: 3.8, endTime: 5.0, text: "Final crisp demo"),
      ]
    )

    // 1. Edit a word.
    let firstID = track.cues[0].id
    let didReplace = track.replaceWord(in: firstID, matching: "wrld", with: "world")
    #expect(didReplace)
    #expect(track.cues[0].text == "Hello world from Auto Frame")

    // 2. Split the first cue at 1.1s.
    let didSplit = track.splitCue(id: firstID, at: 1.1)
    #expect(didSplit)
    #expect(track.cues.count == 4)
    #expect(abs(track.cues[0].endTime - 1.1) < 1e-6)
    #expect(abs(track.cues[1].startTime - 1.1) < 1e-6)

    // 3. Delete middle range [2.1s ... 3.6s].
    track.deleteRange(start: 2.1, end: 3.6)
    #expect(track.cues.count == 3)
    #expect(!track.cues.contains(where: { $0.text.contains("deleted") }))

    // 4. Ripple-sync with an EditTimeline that cuts [2.1s ... 3.6s] (1.5s cut).
    var timeline = EditTimeline(sourceDuration: 5.2)
    let didCut = timeline.rippleDelete(outputStart: 2.1, outputEnd: 3.6)
    #expect(didCut)
    let mapped = track.mapped(through: timeline)
    #expect(mapped.cues.count == 3)
    // "Final crisp demo" originally at 3.8...5.0 shifts left by 1.5s to 2.3...3.5!
    #expect(abs(mapped.cues[2].startTime - 2.3) < 0.01)
    #expect(abs(mapped.cues[2].endTime - 3.5) < 0.01)

    // 5. Round-trip SRT encode -> parse matches timestamps and text.
    let srt = SRTCodec.encode(mapped.cues)
    #expect(srt.contains("00:00:02,300 --> 00:00:03,500"))
    #expect(srt.contains("Final crisp demo"))

    let parsed = SRTCodec.parse(srt)
    #expect(parsed.count == mapped.cues.count)
    for (a, b) in zip(mapped.cues, parsed) {
      #expect(a.text == b.text)
      #expect(abs(a.startTime - b.startTime) < 0.002)
      #expect(abs(a.endTime - b.endTime) < 0.002)
    }
  }
}
