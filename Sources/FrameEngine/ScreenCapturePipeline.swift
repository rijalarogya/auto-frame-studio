@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import FrameCore
@preconcurrency import ScreenCaptureKit

public enum ScreenCaptureError: Error, Sendable {
  case displayNotFound(UInt32)
  case writerCreationFailed(String)
  case pixelBufferPoolFailed
  case captureAlreadyRunning
  case notRecording
}

extension ScreenCaptureError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .displayNotFound: "The selected display is no longer available."
    case .writerCreationFailed(let reason): reason
    case .pixelBufferPoolFailed: "Could not allocate recording buffers."
    case .captureAlreadyRunning: "A recording is already running."
    case .notRecording: "No active recording was found."
    }
  }
}

public struct ScreenCaptureSettings: Sendable {
  public let display: DisplayDescriptor
  public let layout: FrameLayout
  public let guide: CGRect
  public let fps: Int
  public let excludedWindowIDs: [CGWindowID]
  public let capturesCursor: Bool

  public init(
    display: DisplayDescriptor,
    layout: FrameLayout,
    guide: CGRect,
    fps: Int = 30,
    excludedWindowIDs: [CGWindowID] = [],
    capturesCursor: Bool = true
  ) {
    self.display = display
    self.layout = layout
    self.guide = guide
    self.fps = fps
    self.excludedWindowIDs = excludedWindowIDs
    self.capturesCursor = capturesCursor
  }

  /// Display-local logical points for `SCStreamConfiguration.sourceRect`.
  public func sourceRect() throws -> CGRect {
    try AppKitCoordinateBridge.displayLocalSourceRect(guide, in: display)
  }

  /// Physical capture pixel dimensions, rounded to even encoder dimensions without independent axis stretching.
  public func encoderPixelSize() throws -> (width: Int, height: Int) {
    let px = try Coordinates.pixels(guide, display: display.bounds, scale: display.scale)
    let w = max(2, Int((px.width / 2).rounded()) * 2)
    let h = max(2, Int((px.height / 2).rounded()) * 2)
    return (w, h)
  }
}

public struct ScreenCaptureStats: Sendable {
  public let writtenFrames: Int
  public let droppedFrames: Int
  public let firstPresentationTime: CMTime?
  public let duration: CMTime
}

/// Real macOS 15+ ScreenCaptureKit display-stream recorder restricted strictly to `sourceRect`.
/// Never falls back silently to full-display capture; excludes specified app/guide windows.
public final class ScreenCapturePipeline: NSObject, @unchecked Sendable {
  private let queue = DispatchQueue(label: "com.autoframestudio.screencapture", qos: .userInitiated)
  private var stream: SCStream?
  private var writer: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var isRecording = false
  private var isPaused = false
  private var writtenFrames = 0
  private var droppedFrames = 0
  private var firstPTS: CMTime?
  private var lastPTS: CMTime?
  private var pauseStartPTS: CMTime?
  private var accumulatedPause: CMTime = .zero
  private var lastPauseAdjustedPTS: CMTime = .invalid
  private let maxInFlightFrames = 4
  private var inFlightFrames = 0

  /// Optional live preview handler (drops stale frames if consumer is busy).
  public var onPreviewSample: (@Sendable (CVPixelBuffer, CMTime) -> Void)?

  public func start(
    settings: ScreenCaptureSettings,
    outputURL: URL,
    availableDisplays: [DisplayDescriptor]? = nil
  ) async throws {
    if let availableDisplays {
      try DisplayChangeValidator.verifyUnchanged(expected: settings.display, availableDisplays: availableDisplays)
    }

    let sourceRect = try settings.sourceRect()
    let encoderSize = try settings.encoderPixelSize()

    guard CGPreflightScreenCaptureAccess() else {
      throw ScreenCaptureError.writerCreationFailed("Choose a screen or window to share.")
    }
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let scDisplay = content.displays.first(where: { $0.displayID == settings.display.id }) else {
      throw ScreenCaptureError.displayNotFound(settings.display.id)
    }

    // Exclude our guide outline, HUD panel, and any requested windows from capture.
    let excludedIDs = Set(settings.excludedWindowIDs)
    let excludedWindows = content.windows.filter { excludedIDs.contains($0.windowID) }
    let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

    let config = SCStreamConfiguration()
    config.sourceRect = sourceRect
    config.width = encoderSize.width
    config.height = encoderSize.height
    config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, settings.fps)))
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = settings.capturesCursor
    config.queueDepth = 4
    config.scalesToFit = true

    try setupWriter(outputURL: outputURL, width: encoderSize.width, height: encoderSize.height, fps: settings.fps)

    let scStream = SCStream(filter: filter, configuration: config, delegate: self)
    try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)

    queue.sync {
      self.stream = scStream
      self.isRecording = true
      self.isPaused = false
      self.writtenFrames = 0
      self.droppedFrames = 0
      self.firstPTS = nil
      self.lastPTS = nil
      self.pauseStartPTS = nil
      self.accumulatedPause = .zero
      self.lastPauseAdjustedPTS = .invalid
    }

    try await scStream.startCapture()
  }

  public func pause() {
    queue.async {
      guard self.isRecording, !self.isPaused else { return }
      self.isPaused = true
      self.pauseStartPTS = self.lastPTS
    }
  }

  public func resume() {
    queue.async {
      guard self.isRecording, self.isPaused else { return }
      self.isPaused = false
    }
  }

  public func stop() async throws -> ScreenCaptureStats {
    let activeStream: SCStream? = queue.sync {
      let s = self.stream
      self.isRecording = false
      self.stream = nil
      return s
    }

    if let activeStream {
      try await activeStream.stopCapture()
    }

    return await withCheckedContinuation { continuation in
      queue.async {
        self.videoInput?.markAsFinished()
        let stats = ScreenCaptureStats(
          writtenFrames: self.writtenFrames,
          droppedFrames: self.droppedFrames,
          firstPresentationTime: self.firstPTS,
          duration: self.computeDuration()
        )
        guard let writer = self.writer, writer.status == .writing else {
          self.writer = nil
          self.videoInput = nil
          continuation.resume(returning: stats)
          return
        }
        writer.finishWriting {
          self.writer = nil
          self.videoInput = nil
          continuation.resume(returning: stats)
        }
      }
    }
  }

  private func setupWriter(outputURL: URL, width: Int, height: Int, fps: Int) throws {
    if FileManager.default.fileExists(atPath: outputURL.path) {
      try FileManager.default.removeItem(at: outputURL)
    }
    let assetWriter = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    // Fragmented QuickTime enables recovery if capture terminates abruptly.
    assetWriter.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)

    let compression: [String: Any] = [
      AVVideoAverageBitRateKey: max(4_000_000, width * height * 6),
      AVVideoExpectedSourceFrameRateKey: fps,
      AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
    ]
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: compression,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = true
    guard assetWriter.canAdd(input) else {
      throw ScreenCaptureError.writerCreationFailed("Cannot add H.264 video input")
    }
    assetWriter.add(input)
    guard assetWriter.startWriting() else {
      throw ScreenCaptureError.writerCreationFailed(assetWriter.error?.localizedDescription ?? "Unknown error")
    }
    self.writer = assetWriter
    self.videoInput = input
  }

  private func computeDuration() -> CMTime {
    guard let first = firstPTS, let last = lastPTS else { return .zero }
    return max(.zero, CMTimeSubtract(CMTimeSubtract(last, first), accumulatedPause))
  }
}

extension ScreenCapturePipeline: SCStreamOutput, SCStreamDelegate {
  public func stream(
    _ stream: SCStream,
    didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .screen, isRecording, CMSampleBufferIsValid(sampleBuffer) else { return }
    guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let statusRaw = attachments.first?[.status] as? Int,
      let status = SCFrameStatus(rawValue: statusRaw),
      status == .complete
    else { return }

    let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    guard rawPTS.isValid else { return }

    if isPaused {
      if pauseStartPTS == nil { pauseStartPTS = rawPTS }
      return
    } else if let pauseStart = pauseStartPTS {
      let delta = CMTimeSubtract(rawPTS, pauseStart)
      if delta > .zero {
        accumulatedPause = CMTimeAdd(accumulatedPause, delta)
      }
      pauseStartPTS = nil
    }

    lastPTS = rawPTS
    let adjustedPTS = CMTimeSubtract(rawPTS, accumulatedPause)

    if let preview = onPreviewSample, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
      if inFlightFrames < maxInFlightFrames {
        inFlightFrames += 1
        preview(buffer, adjustedPTS)
        inFlightFrames -= 1
      }
    }

    guard let writer = self.writer, let input = self.videoInput else { return }
    if firstPTS == nil {
      firstPTS = rawPTS
      writer.startSession(atSourceTime: adjustedPTS)
    }
    guard input.isReadyForMoreMediaData else {
      droppedFrames += 1
      return
    }
    if lastPauseAdjustedPTS.isValid && adjustedPTS <= lastPauseAdjustedPTS {
      return
    }

    if accumulatedPause == .zero {
      if input.append(sampleBuffer) {
        writtenFrames += 1
        lastPauseAdjustedPTS = adjustedPTS
      } else {
        droppedFrames += 1
      }
    } else if let retimed = retimeSampleBuffer(sampleBuffer, to: adjustedPTS) {
      if input.append(retimed) {
        writtenFrames += 1
        lastPauseAdjustedPTS = adjustedPTS
      } else {
        droppedFrames += 1
      }
    }
  }

  public func stream(_ stream: SCStream, didStopWithError error: any Error) {
    queue.async {
      self.isRecording = false
    }
  }

  private func retimeSampleBuffer(_ sampleBuffer: CMSampleBuffer, to newPTS: CMTime) -> CMSampleBuffer? {
    var timing = CMSampleTimingInfo(
      duration: CMSampleBufferGetDuration(sampleBuffer),
      presentationTimeStamp: newPTS,
      decodeTimeStamp: .invalid
    )
    var copy: CMSampleBuffer?
    let status = CMSampleBufferCreateCopyWithNewTiming(
      allocator: kCFAllocatorDefault,
      sampleBuffer: sampleBuffer,
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleBufferOut: &copy
    )
    return status == noErr ? copy : nil
  }
}

/// Headless synthetic screen-only recorder used to verify M2 raw `.mov` output without
/// triggering macOS Screen Recording permission or capturing personal desktop pixels.
/// Simulates a full display containing the diagnostic chart inside `guide` and the chartreuse
/// outline strictly OUTSIDE `guide`, crops via `Coordinates.pixels` / `sourceRect`, and writes
/// a real fragmented H.264 `.mov` through `AVAssetWriter`.
public enum SyntheticScreenRecorder {
  public static func recordTestChartMovie(
    layout: FrameLayout,
    display: DisplayDescriptor,
    guide: CGRect,
    outputURL: URL,
    durationSeconds: Double = 1.0,
    fps: Int = 30
  ) async throws -> URL {
    let capturePixels = try Coordinates.pixels(guide, display: display.bounds, scale: display.scale)
    let outW = max(2, Int((capturePixels.width / 2).rounded()) * 2)
    let outH = max(2, Int((capturePixels.height / 2).rounded()) * 2)

    if FileManager.default.fileExists(atPath: outputURL.path) {
      try FileManager.default.removeItem(at: outputURL)
    }

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    writer.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)

    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: outW,
      AVVideoHeightKey: outH,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: max(6_000_000, outW * outH * 8),
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      ],
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = false

    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: outW,
        kCVPixelBufferHeightKey as String: outH,
      ]
    )

    guard writer.canAdd(input) else {
      throw ScreenCaptureError.writerCreationFailed("Cannot add synthetic video input")
    }
    writer.add(input)
    guard writer.startWriting() else {
      throw ScreenCaptureError.writerCreationFailed(writer.error?.localizedDescription ?? "startWriting failed")
    }
    writer.startSession(atSourceTime: .zero)

    guard let pool = adaptor.pixelBufferPool else {
      throw ScreenCaptureError.pixelBufferPoolFailed
    }

    let totalFrames = max(1, Int((durationSeconds * Double(fps)).rounded()))
    let cs = CGColorSpaceCreateDeviceRGB()

    for frame in 0..<totalFrames {
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 2_000_000)
      }
      var maybeBuffer: CVPixelBuffer?
      let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &maybeBuffer)
      guard status == kCVReturnSuccess, let buffer = maybeBuffer else {
        throw ScreenCaptureError.pixelBufferPoolFailed
      }

      CVPixelBufferLockBaseAddress(buffer, [])
      if let base = CVPixelBufferGetBaseAddress(buffer),
        let ctx = CGContext(
          data: base,
          width: outW,
          height: outH,
          bitsPerComponent: 8,
          bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
          space: cs,
          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
      {
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: 1, y: -1)
        let phase = CGFloat(frame) / CGFloat(max(1, totalFrames))
        TestChartRenderer.draw(
          in: ctx,
          rect: CGRect(x: 0, y: 0, width: CGFloat(outW), height: CGFloat(outH)),
          subtitle: "\(Int(layout.screen.width)) × \(Int(layout.screen.height))",
          motionPhase: phase
        )
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])

      let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
      adaptor.append(buffer, withPresentationTime: pts)
    }

    input.markAsFinished()
    await writer.finishWriting()
    if writer.status == .failed {
      throw writer.error ?? ScreenCaptureError.writerCreationFailed("finishWriting failed")
    }
    return outputURL
  }

  /// Extracts a `CGImage` from a recorded `.mov` or `.mp4` at the specified timestamp for inspection.
  public static func extractFrame(from movieURL: URL, at seconds: Double = 0.25) async throws -> CGImage {
    let asset = AVURLAsset(url: movieURL)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let time = CMTime(seconds: seconds, preferredTimescale: 600)
    return try await withCheckedThrowingContinuation { continuation in
      generator.generateCGImageAsynchronously(for: time) { image, _, error in
        if let image {
          continuation.resume(returning: image)
        } else {
          continuation.resume(throwing: error ?? ScreenCaptureError.writerCreationFailed("Failed to extract frame"))
        }
      }
    }
  }
}
