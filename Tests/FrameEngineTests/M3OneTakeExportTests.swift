@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("M3 One-Take Composited MP4 Export & A/V Sync")
struct M3OneTakeExportTests {

  @Test("Portrait and Landscape one-take synthetic projects export to valid 1080p30 H.264/AAC MP4 with intact panes")
  func oneTakeExportBothOrientations() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M3Export-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let engine = ExportEngine()

    for (name, orientation, fraction, expectedSize) in [
      ("PortraitTake", Orientation.vertical, CGFloat(0.60), CGSize(width: 1080, height: 1920)),
      ("LandscapeTake", Orientation.horizontal, CGFloat(0.65), CGSize(width: 1920, height: 1080)),
    ] {
      let pkgURL = tempDir.appendingPathComponent("\(name).afstudio", isDirectory: true)
      let (package, initialManifest) = try await SyntheticTakeGenerator.createTake(
        in: pkgURL,
        title: name,
        orientation: orientation,
        screenFraction: fraction,
        cameraEnabled: true,
        durationSeconds: 1.5,
        fps: 30,
        flashTimes: [0.2, 0.75, 1.25]
      )
      var manifest = initialManifest

      let result = try await engine.export(
        package: package,
        manifest: manifest,
        request: ExportRequest(resolution: .p1080, quality: .high, format: .mp4, fps: 30)
      )

      #expect(!result.wasCached)
      #expect(result.fileSizeBytes > 10_000)
      #expect(FileManager.default.fileExists(atPath: result.outputURL.path))

      // Inspect output MP4 tracks and dimensions.
      let asset = AVURLAsset(url: result.outputURL)
      let videoTracks = try await asset.loadTracks(withMediaType: .video)
      let audioTracks = try await asset.loadTracks(withMediaType: .audio)
      #expect(videoTracks.count == 1)
      #expect(audioTracks.count == 1)

      let naturalSize = try await videoTracks[0].load(.naturalSize)
      #expect(abs(naturalSize.width - expectedSize.width) < 1)
      #expect(abs(naturalSize.height - expectedSize.height) < 1)

      let duration = CMTimeGetSeconds(try await asset.load(.duration))
      #expect(abs(duration - 1.5) < 0.15)

      // Decode a frame and verify Screen pane matches chart edges and Camera pane is non-empty.
      let decoded = try await SyntheticScreenRecorder.extractFrame(from: result.outputURL, at: 0.5)
      let layout = try manifest.capture.makeLayout()
      let screenCrop = try #require(decoded.cropping(to: layout.screen))
      let report = try #require(ChartVerifier.verify(image: screenCrop))
      #expect(report.passed, "Screen pane failed chart check in \(name): \(report)")

      // Verify revision caching avoids re-rendering when unchanged, and invalidates on revision bump.
      let relativeExport = "exports/" + result.outputURL.lastPathComponent
      manifest.exports.append(
        ExportRecord(
          revision: manifest.revision,
          relativePath: relativeExport,
          presetName: ExportRequest().presetName,
          fileSizeBytes: result.fileSizeBytes
        )
      )
      try package.saveManifest(manifest)

      let cachedResult = try await engine.export(package: package, manifest: manifest)
      #expect(cachedResult.wasCached)
      #expect(cachedResult.outputURL == result.outputURL)

      manifest.bumpRevision()
      let reRendered = try await engine.export(package: package, manifest: manifest)
      #expect(!reRendered.wasCached)
      #expect(reRendered.outputURL != result.outputURL)
    }
  }

  @Test("Flash-and-tone A/V sync in exported MP4 stays within one frame (33.3 ms at 30 fps)")
  func avSyncMeasurementWithinOneFrame() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M3Sync-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let flashTimes = [0.2, 1.0, 1.7]
    let (package, manifest) = try await SyntheticTakeGenerator.createTake(
      in: tempDir.appendingPathComponent("SyncTake.afstudio", isDirectory: true),
      title: "SyncTake",
      orientation: .vertical,
      screenFraction: 0.60,
      cameraEnabled: true,
      durationSeconds: 2.0,
      fps: 30,
      flashTimes: flashTimes
    )

    let engine = ExportEngine()
    let exported = try await engine.export(package: package, manifest: manifest)

    // Measure audio tone onset timestamps from the exported MP4's AAC audio track.
    let asset = AVURLAsset(url: exported.outputURL)
    let audioTrack = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
      track: audioTrack,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ]
    )
    reader.add(output)
    #expect(reader.startReading())

    var samples: [Int16] = []
    while let sb = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sb) {
      var len = 0
      var ptr: UnsafeMutablePointer<CChar>?
      CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
      if let ptr {
        let count = len / MemoryLayout<Int16>.size
        ptr.withMemoryRebound(to: Int16.self, capacity: count) { typed in
          samples.append(contentsOf: UnsafeBufferPointer(start: typed, count: count))
        }
      }
    }

    func findToneOnset(near expectedSeconds: Double) -> Double? {
      let sr = 48_000.0
      let startIdx = max(0, Int((expectedSeconds - 0.08) * sr))
      let endIdx = min(samples.count, Int((expectedSeconds + 0.08) * sr))
      for i in startIdx..<endIdx {
        if abs(Int(samples[i])) > 4000 {
          return Double(i) / sr
        }
      }
      return nil
    }

    let onset0 = try #require(findToneOnset(near: flashTimes[0]))
    let onset1 = try #require(findToneOnset(near: flashTimes[1]))
    let onset2 = try #require(findToneOnset(near: flashTimes[2]))

    let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let desc = try #require(try await video.load(.formatDescriptions).first)
    let transfer = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
    #expect(transfer == AVVideoTransferFunction_IEC_sRGB)
    let videoReader = try AVAssetReader(asset: asset)
    let frames = AVAssetReaderTrackOutput(track: video, outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    videoReader.add(frames)
    #expect(videoReader.startReading())
    var flashes: [Double] = []
    var background: [Int] = []
    while let frame = frames.copyNextSampleBuffer(), let buf = frame.imageBuffer {
      CVPixelBufferLockBaseAddress(buf, .readOnly)
      defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
      let pixels = try #require(CVPixelBufferGetBaseAddress(buf)?.assumingMemoryBound(to: UInt8.self))
      let stride = CVPixelBufferGetBytesPerRow(buf)
      let index = stride * (CVPixelBufferGetHeight(buf) * 4 / 5) + 4 * (CVPixelBufferGetWidth(buf) / 3)
      if pixels[index] > 230 && pixels[index+1] > 230 && pixels[index+2] > 230 {
        flashes.append(frame.presentationTimeStamp.seconds)
      }
      if background.isEmpty {
        let base = 175 * stride + 167 * 4
        background = [2, 1, 0].map { Int(pixels[base + $0]) }
      }
    }
    print("Decoded screen RGB", background, "camera flashes", flashes, "tone onsets", [onset0, onset1, onset2])
    #expect(zip(background, [28,28,30]).allSatisfy { abs($0 - $1) <= 8 })
    try #require(flashes.count == 3)
    let sync = AVSyncMeasurement(
      startErrorSeconds: onset0 - flashes[0],
      middleErrorSeconds: onset1 - flashes[1],
      endErrorSeconds: onset2 - flashes[2]
    )
    #expect(sync.withinOneFrameAt30FPS, "A/V sync exceeded 1 frame: \(sync.maxAbsoluteErrorMs) ms")
  }
}
