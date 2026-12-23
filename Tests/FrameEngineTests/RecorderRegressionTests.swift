@preconcurrency import AVFoundation
import Foundation
import FrameCore
@testable import FrameEngine
import Testing

struct RecorderRegressionTests {
  @Test func staticScreenAcrossConsecutiveTakes() async throws {
    let controller = CaptureSessionController()
    let rect = CGRect(x: 0, y: 0, width: 320, height: 180)
    let display = DisplayDescriptor(id: 1, name: "Fixture", bounds: rect, visibleBounds: rect, scale: 1, isPrimary: true)
    let layout = try FrameLayout(canvas: rect.size, orientation: .horizontal, screenFraction: 1, cameraEnabled: false)
    for _ in 0..<2 {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let package = ProjectPackage(rootURL: root)
      try package.markRecordingInProgress()
      let config = CaptureSessionConfig(projectPackage: package, title: "Static", layout: layout,
        canvasSize: rect.size, orientation: .horizontal, screenFraction: 1, display: display,
        guide: rect, cameraEnabled: false, microphoneEnabled: false)
      try controller.beginWriting(config: config, screenSize: (320,180))
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
      let image = try #require(buffer)
      var format: CMVideoFormatDescription?
      CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
      var sample: CMSampleBuffer?
      let start = CMClockGetTime(CMClockGetHostTimeClock()) - CMTime(seconds: 1, preferredTimescale: 600)
      var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: start, decodeTimeStamp: .invalid)
      CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: try #require(format),
        sampleTiming: &timing, sampleBufferOut: &sample)
      controller.acceptScreen(try #require(sample))
      let result = try await controller.stop()
      #expect(result.health.capturedFrames == 1)
      let asset = AVURLAsset(url: package.mediaDirectoryURL.appendingPathComponent("screen.mov"))
      let duration = try await asset.load(.duration).seconds
      #expect(duration >= 0.99)
      #expect(abs(duration - result.manifest.capture.durationSeconds) < 0.04)
      _ = try await SyntheticScreenRecorder.extractFrame(from: asset.url, at: 0.8)
    }
  }

  @Test func entireRetinaDisplayWithoutCamera() async throws {
    let controller = CaptureSessionController()
    let rect = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let display = DisplayDescriptor(id: 1, name: "Fixture", bounds: rect, visibleBounds: rect, scale: 2, isPrimary: true)
    let layout = try FrameLayout(canvas: rect.size, orientation: .horizontal, screenFraction: 1, cameraEnabled: false)
    do {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let package = ProjectPackage(rootURL: root)
      try package.markRecordingInProgress()
      let config = CaptureSessionConfig(projectPackage: package, title: "Static", layout: layout,
        canvasSize: rect.size, orientation: .horizontal, screenFraction: 1, display: display,
        guide: rect, source: .entireScreen, cameraEnabled: false, microphoneEnabled: false)
      try controller.beginWriting(config: config, screenSize: (3024,1964))
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(nil, 3024, 1964, kCVPixelFormatType_32BGRA, nil, &buffer)
      let image = try #require(buffer)
      var format: CMVideoFormatDescription?
      CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
      var sample: CMSampleBuffer?
      let start = CMClockGetTime(CMClockGetHostTimeClock()) - CMTime(seconds: 1, preferredTimescale: 600)
      var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: start, decodeTimeStamp: .invalid)
      CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: try #require(format),
        sampleTiming: &timing, sampleBufferOut: &sample)
      controller.acceptScreen(try #require(sample))
      let result = try await controller.stop()
      #expect(result.health.capturedFrames == 1)
      let asset = AVURLAsset(url: package.mediaDirectoryURL.appendingPathComponent("screen.mov"))
      let duration = try await asset.load(.duration).seconds
      #expect(duration >= 0.99)
      #expect(abs(duration - result.manifest.capture.durationSeconds) < 0.04)
      let decoded = try await SyntheticScreenRecorder.extractFrame(from: asset.url, at: 0.8)
      #expect(decoded.width == 3024 && decoded.height == 1964)
      #expect(result.manifest.capture.sourceRect == rect)
      #expect(result.manifest.aspectPolicy == .containWithBackground)
      let export = try await ExportEngine().export(package: package, manifest: result.manifest)
      let movie = try await SyntheticScreenRecorder.extractFrame(from: export.outputURL, at: 0.5)
      #expect(movie.width == 1662 && movie.height == 1080)
    }
  }

  @Test func duplicateTimestampsAndEmptySecondaryWritersDoNotFailStop() async throws {
    let controller = CaptureSessionController()
    let rect = CGRect(x: 0, y: 0, width: 320, height: 180)
    let display = DisplayDescriptor(id: 1, name: "Fixture", bounds: rect, visibleBounds: rect, scale: 1, isPrimary: true)
    let layout = try FrameLayout(canvas: CGSize(width: 1920, height: 1080), orientation: .horizontal, screenFraction: 0.65, cameraEnabled: true)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = ProjectPackage(rootURL: root)
    try package.markRecordingInProgress()

    // Enable camera & mic writers, but deliver only screen frames (including duplicate PTS) before stopping.
    let config = CaptureSessionConfig(
      projectPackage: package,
      title: "ShortTake",
      layout: layout,
      canvasSize: CGSize(width: 1920, height: 1080),
      orientation: .horizontal,
      screenFraction: 0.65,
      display: display,
      guide: rect,
      cameraEnabled: true,
      microphoneEnabled: true
    )
    try controller.beginWriting(config: config, screenSize: (320, 180))

    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
    let image = try #require(buffer)
    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
    let fmt = try #require(format)

    let base = CMClockGetTime(CMClockGetHostTimeClock()) - CMTime(seconds: 0.5, preferredTimescale: 600)
    for offset in [0.0, 0.0, 0.1, 0.05, 0.2] { // includes duplicate (0.0) and out-of-order (0.05) PTS
      var sample: CMSampleBuffer?
      var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: 30),
        presentationTimeStamp: base + CMTime(seconds: offset, preferredTimescale: 600),
        decodeTimeStamp: .invalid
      )
      CMSampleBufferCreateReadyWithImageBuffer(
        allocator: nil, imageBuffer: image, formatDescription: fmt, sampleTiming: &timing, sampleBufferOut: &sample
      )
      controller.acceptScreen(try #require(sample))
    }

    let result = try await controller.stop()
    #expect(result.health.capturedFrames == 3)
    #expect(result.manifest.tracks.screenRelativePath == "media/screen.mov")
    #expect(result.manifest.tracks.cameraRelativePath == nil)
    #expect(result.manifest.tracks.microphoneRelativePath == nil)
  }
}
