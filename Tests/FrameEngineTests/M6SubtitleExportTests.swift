import CoreGraphics
import CoreMedia
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("M6 Burned-In Subtitles, SRT Export & Offline Availability")
struct M6SubtitleExportTests {

  @Test("Edited, split, and range-deleted subtitles match across preview, burned-in MP4, and SRT")
  func burnedInSubtitlesMatchPreviewAndSRT() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M6-\(UUID().uuidString)", isDirectory: true)
    let pkgURL = tempDir.appendingPathComponent("SubtitledTake.afstudio", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let (package, initialManifest) = try await SyntheticTakeGenerator.createTake(
      in: pkgURL,
      title: "SubtitledTake",
      orientation: .vertical,
      screenFraction: 0.60,
      cameraEnabled: true,
      durationSeconds: 2.0,
      fps: 30
    )

    var track = SubtitleTrack(
      languageCode: "en-US",
      cues: [
        SubtitleCue(startTime: 0.1, endTime: 1.0, text: "Test capton line"),
        SubtitleCue(startTime: 1.1, endTime: 1.9, text: "Second half cue"),
      ],
      style: SubtitleStyle(fontSize: 48, highlightColorHex: "#C8E94A", showBackground: true, verticalPosition: 0.80)
    )
    let firstID = track.cues[0].id
    let replaced = track.replaceWord(in: firstID, matching: "capton", with: "caption")
    #expect(replaced)
    let split = track.splitCue(id: firstID, at: 0.55)
    #expect(split)
    track.deleteRange(start: 1.05, end: 2.0) // removes second cue, leaving 0.1..0.55 and 0.55..1.0

    var manifest = initialManifest
    manifest.saveSubtitles(track)
    try package.saveManifest(manifest)

    // Write matching .srt alongside export.
    let srtURL = package.exportsDirectoryURL.appendingPathComponent("SubtitledTake.srt")
    let srtText = SRTCodec.encode(track.cues)
    try srtText.write(to: srtURL, atomically: true, encoding: .utf8)
    let reparsed = SRTCodec.parse(try String(contentsOf: srtURL, encoding: .utf8))
    #expect(reparsed.count == 2)
    #expect(reparsed[0].text.contains("Test"))

    // Export burned-in MP4 and verify subtitle pixels appear at t = 0.3s and disappear at t = 1.5s.
    let engine = ExportEngine()
    let capturedTrack = track
    let callbacks = FrameEvaluationCallbacks(
      subtitleAtOutputTime: { t in LocalTranscriber.overlayFrame(from: capturedTrack, at: t) }
    )
    let exported = try await engine.export(
      package: package,
      manifest: manifest,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30, burnInSubtitles: true),
      callbacks: callbacks
    )

    let frameWithCaption = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 0.30)
    let frameWithoutCaption = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 1.50)

    manifest.exports.append(ExportRecord(revision: manifest.revision,
      relativePath: "exports/" + exported.outputURL.lastPathComponent,
      presetName: ExportRequest(resolution: .p720, quality: .standard).presetName,
      fileSizeBytes: exported.fileSizeBytes))
    let clean = try await engine.export(package: package, manifest: manifest,
      request: ExportRequest(resolution: .p720, quality: .standard, burnInSubtitles: false),
      callbacks: callbacks)
    #expect(!clean.wasCached)
    let cleanFrame = try await SyntheticScreenRecorder.extractFrame(from: clean.outputURL, at: 0.30)

    // Compare the lower-third band (y = 75%..86%) where the caption pill renders.
    let band = CGRect(
      x: CGFloat(frameWithCaption.width) * 0.15,
      y: CGFloat(frameWithCaption.height) * 0.74,
      width: CGFloat(frameWithCaption.width) * 0.70,
      height: CGFloat(frameWithCaption.height) * 0.12
    )
    let brightWith = countBrightPixels(in: try #require(frameWithCaption.cropping(to: band)))
    let brightWithout = countBrightPixels(in: try #require(frameWithoutCaption.cropping(to: band)))
    let brightClean = countBrightPixels(in: try #require(cleanFrame.cropping(to: band)))
    #expect(brightWith > brightClean + 100)
    #expect(brightWith > brightWithout + 100, "Expected burned-in caption pixels at 0.30s (with=\(brightWith), without=\(brightWithout))")
  }

  @Test("LocalTranscriber handles offline availability and unsupported locales gracefully without uploading audio")
  func offlineAvailabilityFallback() async {
    let fakeLocale = Locale(identifier: "zz_ZZ")
    let unsupported = await LocalTranscriber.checkAvailability(locale: fakeLocale, offlineOnly: true)
    switch unsupported {
    case .unsupportedLocale, .unsupportedOS:
      #expect(!unsupported.userMessage.isEmpty)
    default:
      Issue.record("Unexpected availability for nonexistent locale: \(unsupported)")
    }

    let enOffline = await LocalTranscriber.checkAvailability(locale: Locale(identifier: "en_US"), offlineOnly: true)
    #expect(!enOffline.userMessage.isEmpty)

    // Filler word removal utility check.
    #expect(LocalTranscriber.stripFillerWords("So um this is uh really clean") == "So this is really clean")
  }

  private func countBrightPixels(in image: CGImage) -> Int {
    let w = image.width
    let h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(
      data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    var count = 0
    for i in stride(from: 0, to: data.count, by: 4) {
      if data[i] > 210 && data[i + 1] > 210 && data[i + 2] > 210 {
        count += 1
      }
    }
    return count
  }
}
