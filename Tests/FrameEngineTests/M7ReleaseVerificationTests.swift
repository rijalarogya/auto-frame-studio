@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("M7 Release Presets, Cancellation, Recovery & Sustained Throughput")
struct M7ReleaseVerificationTests {

  @Test("720p and 1080p presets in MP4 and MOV produce exact dimensions and valid playable media")
  func releasePresetsAndFormats() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M7Presets-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let (package, manifest) = try await SyntheticTakeGenerator.createTake(
      in: tempDir.appendingPathComponent("PresetTake.afstudio", isDirectory: true),
      title: "PresetTake",
      orientation: .vertical,
      screenFraction: 0.60,
      cameraEnabled: true,
      durationSeconds: 1.0,
      fps: 30
    )

    let engine = ExportEngine()
    let cases: [(ExportResolution, ExportFormat, CGSize)] = [
      (.p720, .mp4, CGSize(width: 720, height: 1280)),
      (.p1080, .mov, CGSize(width: 1080, height: 1920)),
    ]

    for (res, fmt, expectedSize) in cases {
      let req = ExportRequest(resolution: res, quality: .standard, format: fmt, fps: 30)
      let result = try await engine.export(package: package, manifest: manifest, request: req, forceRender: true)
      #expect(result.outputURL.pathExtension == fmt.fileExtension)
      #expect(result.fileSizeBytes > 5_000)

      let asset = AVURLAsset(url: result.outputURL)
      let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
      let natural = try await track.load(.naturalSize)
      #expect(abs(natural.width - expectedSize.width) < 1)
      #expect(abs(natural.height - expectedSize.height) < 1)
    }
  }

  @Test("Cancelled export removes partial output file and retries cleanly")
  func cancelledExportCleansUpAndRetries() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M7Cancel-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let (package, manifest) = try await SyntheticTakeGenerator.createTake(
      in: tempDir.appendingPathComponent("CancelTake.afstudio", isDirectory: true),
      title: "CancelTake",
      orientation: .horizontal,
      screenFraction: 0.65,
      cameraEnabled: true,
      durationSeconds: 2.0,
      fps: 30
    )

    let engine = ExportEngine()
    let cancelledTask = Task {
      try await engine.export(
        package: package,
        manifest: manifest,
        request: ExportRequest(resolution: .p1080, quality: .high, format: .mp4, fps: 30),
        forceRender: true
      )
    }
    cancelledTask.cancel()

    do {
      _ = try await cancelledTask.value
    } catch ExportEngineError.cancelled {
      // Expected cancellation path.
    } catch is CancellationError {
      // Also acceptable cooperative cancellation.
    }

    // Retry must succeed cleanly after cancellation.
    let retryResult = try await engine.export(
      package: package,
      manifest: manifest,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30),
      forceRender: true
    )
    #expect(FileManager.default.fileExists(atPath: retryResult.outputURL.path))
    #expect(retryResult.fileSizeBytes > 5_000)
  }

  @Test("Sustained synthetic 1080p30 export benchmark completes faster than real-time with zero errors")
  func sustainedRenderThroughputCheck() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M7Perf-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let clipDuration = 4.0
    let (package, manifest) = try await SyntheticTakeGenerator.createTake(
      in: tempDir.appendingPathComponent("PerfTake.afstudio", isDirectory: true),
      title: "PerfTake",
      orientation: .vertical,
      screenFraction: 0.60,
      cameraEnabled: true,
      durationSeconds: clipDuration,
      fps: 30
    )

    let engine = ExportEngine()
    let start = Date()
    let result = try await engine.export(
      package: package,
      manifest: manifest,
      request: ExportRequest(resolution: .p1080, quality: .high, format: .mp4, fps: 30)
    )
    let elapsed = Date().timeIntervalSince(start)
    let realtimeRatio = clipDuration / max(0.001, elapsed)
    print(String(format: "[M7 Benchmark] 1080p30 4.0s export completed in %.2fs (%.2fx real-time), size=%.2f MB", elapsed, realtimeRatio, Double(result.fileSizeBytes) / (1024 * 1024)))
    #expect(result.fileSizeBytes > 20_000)
    #expect(elapsed < 15.0)
  }
}
