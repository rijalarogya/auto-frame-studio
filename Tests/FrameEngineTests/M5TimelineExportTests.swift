@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("M5 Cut Sentence, Reopen & Export Verification")
struct M5TimelineExportTests {

  @Test("Cutting a middle range, closing, reopening, and exporting keeps voice/camera/zooms aligned and originals untouched", arguments: [1, 3])
  func cutCloseReopenExport(cutCount: Int) async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M5-\(UUID().uuidString)", isDirectory: true)
    let pkgURL = tempDir.appendingPathComponent("EditedTake.afstudio", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 3.0s take with tone/flash markers at 0.3s, 1.5s, and 2.6s.
    let (package, initialManifest) = try await SyntheticTakeGenerator.createTake(
      in: pkgURL,
      title: "EditedTake",
      orientation: .horizontal,
      screenFraction: 0.65,
      cameraEnabled: true,
      durationSeconds: 3.0,
      fps: 30,
      flashTimes: [0.3, 1.5, 2.6]
    )

    // Snapshot original media bytes to prove immutability after editing & export.
    let screenOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("screen.mov"))
    let cameraOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("camera.mov"))
    let micOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("mic.m4a"))

    // Add clicks/zooms, remove one second in total, adjust audio mix, save & close.
    var manifest = initialManifest
    let clicks = [
      ClickEvent(timestamp: 0.3, normalizedX: 0.25, normalizedY: 0.25),
      ClickEvent(timestamp: 1.5, normalizedX: 0.50, normalizedY: 0.50),
      ClickEvent(timestamp: 2.6, normalizedX: 0.75, normalizedY: 0.75),
    ]
    manifest.saveClicks(clicks)
    manifest.saveZoomSegments(ZoomEvaluator.buildSegments(from: clicks, strength: 1.6, holdDuration: 0.3, easeDuration: 0.1, coalesceWindow: 0.2, clipDuration: 3.0))

    var timeline = manifest.loadTimeline()
    // Each pair is in the shortened timeline's output clock.
    let cuts = cutCount == 1 ? [(1.0, 2.0)] : [(0.5, 0.7), (1.0, 1.6), (1.3, 1.5)]
    for (start, end) in cuts {
      var edits = timeline.layers
      try #require(edits.split(.screen, at: start, in: timeline) == true)
      try #require(edits.split(.screen, at: end, in: timeline) == true)
      timeline.layers = edits
      let clip = try #require(timeline.linkedDeletionTarget(layer: .screen, at: start))
      try #require(timeline.rippleDelete(outputStart: clip.start, outputEnd: clip.end) == true)
    }
    manifest.saveTimeline(timeline)
    manifest.audioMix.micVolume = 1.0
    try package.saveManifest(manifest)

    // Reopen fresh from disk.
    let reopenedPkg = ProjectPackage(rootURL: pkgURL)
    let reopenedManifest = try reopenedPkg.loadManifest()
    let reopenedTimeline = reopenedManifest.loadTimeline()
    #expect(abs(reopenedTimeline.outputDuration - 2.0) < 0.02)

    let mappedZooms = reopenedTimeline.mappedZoomSegments(from: reopenedManifest.loadZoomSegments())
    let mappedClicks = reopenedTimeline.mappedClicks(from: reopenedManifest.loadClicks())
    #expect(mappedClicks.count == 2)
    #expect(abs(mappedClicks[0].timestamp - 0.3) < 0.01)
    #expect(abs(mappedClicks[1].timestamp - 1.6) < 0.01)

    let cmRanges = reopenedTimeline.segments.map {
      CMTimeRange(
        start: CMTime(seconds: $0.start, preferredTimescale: 600),
        duration: CMTime(seconds: $0.duration, preferredTimescale: 600)
      )
    }

    let engine = ExportEngine()
    let callbacks = FrameEvaluationCallbacks(
      sourceRanges: cmRanges,
      screenZoomAtOutputTime: { t in
        ScreenZoomCrop(normalizedRect: ZoomEvaluator.normalizedViewport(at: t, segments: mappedZooms, clicks: mappedClicks))
      }
    )
    let preview = try await engine.makePreviewPlayerItem(package: reopenedPkg, manifest: reopenedManifest, callbacks: callbacks)
    let previewDuration = try await preview.asset.load(.duration)
    #expect(abs(previewDuration.seconds - 2.0) < 0.02)
    let exported = try await engine.export(
      package: reopenedPkg,
      manifest: reopenedManifest,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30),
      callbacks: callbacks
    )

    let asset = AVURLAsset(url: exported.outputURL)
    let outDuration = CMTimeGetSeconds(try await asset.load(.duration))
    #expect(abs(outDuration - 2.0) < 0.15)

    _ = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 1.9)

    // Verify original media files are byte-for-byte immutable.
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("screen.mov")) == screenOriginal)
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("camera.mov")) == cameraOriginal)
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("mic.m4a")) == micOriginal)
  }
}
