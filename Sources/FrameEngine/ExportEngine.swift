@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import FrameCore

public enum ExportFormat: String, Codable, Sendable, CaseIterable {
  case mp4
  case mov

  public var avFileType: AVFileType {
    switch self {
    case .mp4: .mp4
    case .mov: .mov
    }
  }

  public var fileExtension: String { rawValue }
}

public enum ExportResolution: String, Codable, Sendable, CaseIterable {
  case p720 = "720p"
  case p1080 = "1080p"

  /// Match the source aspect within the preset, rounding only to even encoder dimensions.
  public func fittedSize(for source: CGSize) -> CGSize {
    let limits = outputSize(for: source.width >= source.height ? .horizontal : .vertical)
    guard source.width > 0, source.height > 0, source.width.isFinite, source.height.isFinite else { return limits }
    let factor = min(limits.width / source.width, limits.height / source.height)
    return CGSize(width: max(2, (source.width * factor / 2).rounded() * 2),
                  height: max(2, (source.height * factor / 2).rounded() * 2))
  }

  public func outputSize(for orientation: Orientation) -> CGSize {
    switch (self, orientation) {
    case (.p720, .vertical): CGSize(width: 720, height: 1280)
    case (.p720, .horizontal): CGSize(width: 1280, height: 720)
    case (.p1080, .vertical): CGSize(width: 1080, height: 1920)
    case (.p1080, .horizontal): CGSize(width: 1920, height: 1080)
    }
  }
}

public enum ExportQuality: String, Codable, Sendable, CaseIterable {
  case standard
  case high
  case archival

  public var targetBitRateMbps: Double {
    switch self {
    case .standard: 6.0
    case .high: 10.0
    case .archival: 18.0
    }
  }
}

public struct ExportRequest: Equatable, Sendable {
  public let resolution: ExportResolution
  public let quality: ExportQuality
  public let format: ExportFormat
  public let fps: Int
  public let burnInSubtitles: Bool
  public let outputFileName: String?

  public init(
    resolution: ExportResolution = .p1080,
    quality: ExportQuality = .high,
    format: ExportFormat = .mp4,
    fps: Int = 30,
    burnInSubtitles: Bool = true,
    outputFileName: String? = nil
  ) {
    self.resolution = resolution
    self.quality = quality
    self.format = format
    self.fps = fps
    self.burnInSubtitles = burnInSubtitles
    self.outputFileName = outputFileName
  }

  public var presetName: String {
    "v2 " + displayName + (burnInSubtitles ? " · captions on" : " · captions off")
  }

  public var displayName: String {
    "\(resolution.rawValue) · \(fps)fps · \(quality.rawValue.capitalized) \(format.rawValue.uppercased())"
  }
}

public struct ExportResult: Equatable, Sendable {
  public let outputURL: URL
  public let revision: Int
  public let durationSeconds: Double
  public let fileSizeBytes: Int64
  public let wasCached: Bool
}

public enum ExportEngineError: Error, Sendable {
  case missingScreenTrack
  case emptyTimeline
  case cancelled
  case insufficientDiskSpace(requiredBytes: Int64, availableBytes: Int64)
  case readerFailed(String)
  case writerFailed(String)
}

extension ExportEngineError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .missingScreenTrack: "The screen recording is missing or unreadable."
    case .emptyTimeline: "There are no clips to export."
    case .cancelled: "Export cancelled."
    case .insufficientDiskSpace: "There is not enough free space to export this video."
    case .readerFailed(let reason), .writerFailed(let reason): reason
    }
  }
}

/// Evaluates frame-by-frame zoom and caption overlays at any output timestamp.
public struct FrameEvaluationCallbacks: Sendable {
  public let sourceRanges: [CMTimeRange]
  public let screenZoomAtOutputTime: @Sendable (Double) -> ScreenZoomCrop
  public let subtitleAtOutputTime: @Sendable (Double) -> SubtitleOverlayFrame?
  public let zoomStateAtOutputTime: (@Sendable (Double) -> ZoomFrameState)?

  public init(
    sourceRanges: [CMTimeRange] = [],
    screenZoomAtOutputTime: @escaping @Sendable (Double) -> ScreenZoomCrop = { _ in .full },
    subtitleAtOutputTime: @escaping @Sendable (Double) -> SubtitleOverlayFrame? = { _ in nil },
    zoomStateAtOutputTime: (@Sendable (Double) -> ZoomFrameState)? = nil
  ) {
    self.sourceRanges = sourceRanges
    self.screenZoomAtOutputTime = screenZoomAtOutputTime
    self.subtitleAtOutputTime = subtitleAtOutputTime
    self.zoomStateAtOutputTime = zoomStateAtOutputTime
  }
}

/// Shared composition + Metal/CoreImage + AVAssetWriter export engine for M3–M7.
/// Supports revision-keyed caching, cancellation on stale edits, edited time ranges,
/// independent audio mix (mic + system audio with ducking), zoom, and burned-in captions.
public final class ExportEngine: @unchecked Sendable {
  private let compositor: SceneCompositor

  public init(compositor: SceneCompositor = SceneCompositor()) {
    self.compositor = compositor
  }

  /// Builds an `AVPlayerItem` using the exact same `AVMutableComposition`, `AutoFrameVideoCompositor`,
  /// and `AVMutableAudioMix` as final export so preview and MP4 stay in agreement.
  @MainActor
  public func makePreviewPlayerItem(
    package: ProjectPackage,
    manifest: ProjectManifest,
    callbacks: FrameEvaluationCallbacks = FrameEvaluationCallbacks(),
    previewScale: CGFloat = 1
  ) async throws -> AVPlayerItem {
    let baseSize = manifest.loadComposition().effectiveCanvasSize(original: manifest.capture.canvasSize)
    let renderSize = CGSize(
      width: max(2, Int((baseSize.width * previewScale / 2).rounded()) * 2),
      height: max(2, Int((baseSize.height * previewScale / 2).rounded()) * 2)
    )
    let (composition, videoComp, audioMix) = try await buildComposition(
      package: package,
      manifest: manifest,
      renderSize: renderSize,
      fps: manifest.capture.fps,
      callbacks: callbacks
    )
    let item = AVPlayerItem(asset: composition)
    item.videoComposition = videoComp
    item.audioMix = audioMix
    return item
  }

  /// Exports the project to a separate MP4 or MOV file using hardware-accelerated H.264 + AAC.
  /// Checks revision cache first (unless `forceRender` is true) and checks free disk space.
  public func export(
    package: ProjectPackage,
    manifest: ProjectManifest,
    request: ExportRequest = ExportRequest(),
    callbacks: FrameEvaluationCallbacks = FrameEvaluationCallbacks(),
    forceRender: Bool = false,
    onProgress: (@Sendable (Double) -> Void)? = nil
  ) async throws -> ExportResult {
    // Return cached finished result if revision & preset match an existing file on disk.
    if !forceRender,
      let cached = manifest.exports.last(where: { record in
        guard record.revision == manifest.revision, record.presetName == request.presetName else { return false }
        let stem = URL(fileURLWithPath: record.relativePath).deletingPathExtension().lastPathComponent
        return stem == (request.outputFileName ?? manifest.title)
      }),
      let cachedURL = package.resolveRelative(cached.relativePath),
      FileManager.default.fileExists(atPath: cachedURL.path)
    {
      onProgress?(1.0)
      return ExportResult(
        outputURL: cachedURL,
        revision: manifest.revision,
        durationSeconds: manifest.loadTimeline().outputDuration,
        fileSizeBytes: cached.fileSizeBytes,
        wasCached: true
      )
    }

    // Disk space preflight check (estimate required bytes with 2x headroom).
    let estimatedBytes = Int64(max(1.0, manifest.capture.durationSeconds) * (request.quality.targetBitRateMbps * 125_000) * 2.0)
    if let freeBytes = availableDiskBytes(at: package.rootURL), freeBytes < estimatedBytes {
      throw ExportEngineError.insufficientDiskSpace(requiredBytes: estimatedBytes, availableBytes: freeBytes)
    }

    let effectiveCallbacks = FrameEvaluationCallbacks(
      sourceRanges: callbacks.sourceRanges,
      screenZoomAtOutputTime: callbacks.screenZoomAtOutputTime,
      subtitleAtOutputTime: { t in request.burnInSubtitles ? callbacks.subtitleAtOutputTime(t) : nil },
      zoomStateAtOutputTime: callbacks.zoomStateAtOutputTime
    )
    let effectiveBase = manifest.loadComposition().effectiveCanvasSize(original: manifest.capture.canvasSize)
    let renderSize = request.resolution.fittedSize(for: effectiveBase)
    let (composition, videoComp, audioMix): (AVMutableComposition, AVMutableVideoComposition, AVMutableAudioMix)
    do {
      (composition, videoComp, audioMix) = try await buildComposition(
        package: package,
        manifest: manifest,
        renderSize: renderSize,
        fps: request.fps,
        callbacks: effectiveCallbacks
      )
    } catch {
      throw ExportEngineError.readerFailed("buildComposition failed: \(error)")
    }

    try Task.checkCancellation()
    let totalDuration = CMTimeGetSeconds(composition.duration)
    guard totalDuration > 0.001 else {
      throw ExportEngineError.emptyTimeline
    }

    let outputURL = try package.uniqueExportURL(
      baseName: request.outputFileName ?? manifest.title,
      fileExtension: request.format.fileExtension
    )

    // Render with AVAssetReader (applying our Metal AutoFrameVideoCompositor + AudioMix) -> AVAssetWriter (H.264 + AAC).
    let reader = try AVAssetReader(asset: composition)
    let videoTracks = try await composition.loadTracks(withMediaType: .video)
    guard !videoTracks.isEmpty else {
      throw ExportEngineError.missingScreenTrack
    }

    let videoOutput = AVAssetReaderVideoCompositionOutput(
      videoTracks: videoTracks,
      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    videoOutput.videoComposition = videoComp
    videoOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(videoOutput) else {
      throw ExportEngineError.readerFailed("Cannot attach video composition output")
    }
    reader.add(videoOutput)

    let audioTracks = try await composition.loadTracks(withMediaType: .audio)
    var audioOutput: AVAssetReaderAudioMixOutput?
    if !audioTracks.isEmpty {
      let aOut = AVAssetReaderAudioMixOutput(
        audioTracks: audioTracks,
        audioSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM,
          AVSampleRateKey: 48_000,
          AVNumberOfChannelsKey: 2,
          AVLinearPCMBitDepthKey: 16,
          AVLinearPCMIsFloatKey: false,
          AVLinearPCMIsBigEndianKey: false,
          AVLinearPCMIsNonInterleaved: false,
        ]
      )
      aOut.audioMix = audioMix
      aOut.alwaysCopiesSampleData = false
      if reader.canAdd(aOut) {
        reader.add(aOut)
        audioOutput = aOut
      }
    }

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: request.format.avFileType)
    writer.shouldOptimizeForNetworkUse = true

    let bitRate = Int(request.quality.targetBitRateMbps * 1_000_000)
    let videoInput = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoColorPropertiesKey: SDRVideo.properties,
        AVVideoWidthKey: Int(renderSize.width),
        AVVideoHeightKey: Int(renderSize.height),
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: bitRate,
          AVVideoExpectedSourceFrameRateKey: request.fps,
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ],
      ]
    )
    videoInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(videoInput) else {
      throw ExportEngineError.writerFailed("Cannot add H.264 video input")
    }
    writer.add(videoInput)

    var audioInput: AVAssetWriterInput?
    if audioOutput != nil {
      let aIn = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVSampleRateKey: 48_000,
          AVNumberOfChannelsKey: 2,
          AVEncoderBitRateKey: 192_000,
        ]
      )
      aIn.expectsMediaDataInRealTime = false
      if writer.canAdd(aIn) {
        writer.add(aIn)
        audioInput = aIn
      }
    }

    guard reader.startReading() else {
      throw ExportEngineError.readerFailed(reader.error?.localizedDescription ?? "startReading failed")
    }
    guard writer.startWriting() else {
      reader.cancelReading()
      throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
    }
    writer.startSession(atSourceTime: .zero)

    // Interleave video and audio reading cleanly with cooperative Task cancellation.
    var videoDone = false
    var audioDone = (audioOutput == nil || audioInput == nil)

    while !videoDone || !audioDone {
      if Task.isCancelled {
        reader.cancelReading()
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: outputURL)
        throw ExportEngineError.cancelled
      }

      var progressed = false
      if !videoDone && videoInput.isReadyForMoreMediaData {
        if let sample = videoOutput.copyNextSampleBuffer() {
          let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
          if pts.isFinite && totalDuration > 0 {
            onProgress?(min(0.98, max(0, pts / totalDuration)))
          }
          if !videoInput.append(sample) {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "Video append failed")
          }
          progressed = true
        } else {
          videoInput.markAsFinished()
          videoDone = true
        }
      }

      if !audioDone, let aOut = audioOutput, let aIn = audioInput, aIn.isReadyForMoreMediaData {
        if let sample = aOut.copyNextSampleBuffer() {
          if !aIn.append(sample) {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "Audio append failed")
          }
          progressed = true
        } else {
          aIn.markAsFinished()
          audioDone = true
        }
      }

      if !progressed {
        try? await Task.sleep(nanoseconds: 1_000_000)
      }
    }

    await writer.finishWriting()
    if writer.status == .failed || reader.status == .failed {
      try? FileManager.default.removeItem(at: outputURL)
      throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "Export failed")
    }

    onProgress?(1.0)
    let attrs = try FileManager.default.attributesOfItem(atPath: outputURL.path)
    let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

    return ExportResult(
      outputURL: outputURL,
      revision: manifest.revision,
      durationSeconds: totalDuration,
      fileSizeBytes: fileSize,
      wasCached: false
    )
  }

  private func buildComposition(
    package: ProjectPackage,
    manifest: ProjectManifest,
    renderSize: CGSize,
    fps: Int,
    callbacks: FrameEvaluationCallbacks
  ) async throws -> (AVMutableComposition, AVMutableVideoComposition, AVMutableAudioMix) {
    guard let screenURL = package.resolveRelative(manifest.tracks.screenRelativePath),
      FileManager.default.fileExists(atPath: screenURL.path)
    else {
      throw ExportEngineError.missingScreenTrack
    }

    let screenAsset = AVURLAsset(url: screenURL)
    let screenDuration = try await screenAsset.load(.duration)
    let screenVideoTracks = try await screenAsset.loadTracks(withMediaType: .video)
    guard let srcScreenTrack = screenVideoTracks.first else {
      throw ExportEngineError.missingScreenTrack
    }

    let timeline = manifest.loadTimeline()
    let ranges: [CMTimeRange]
    if callbacks.sourceRanges.isEmpty {
      ranges = timeline.continuousRanges.map {
        CMTimeRange(start: CMTime(seconds: $0.start, preferredTimescale: 60000),
                    duration: CMTime(seconds: $0.duration, preferredTimescale: 60000))
      }
    } else {
      ranges = callbacks.sourceRanges.filter { CMTimeGetSeconds($0.duration) > 0.001 }
    }
    guard !ranges.isEmpty else { throw ExportEngineError.emptyTimeline }

    let composition = AVMutableComposition()
    guard let compScreenTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: 1) else {
      throw ExportEngineError.writerFailed("Failed to create screen composition track")
    }

    // Keep strong references to source assets for the duration of composition building
    // (AVAssetTrack does not retain its parent AVAsset).
    var retainedAssets: [AVURLAsset] = [screenAsset]

    // Optional camera track.
    var compCameraTrack: AVMutableCompositionTrack?
    var srcCameraTrack: AVAssetTrack?
    var cameraDuration: CMTime = .zero
    if manifest.capture.cameraEnabled,
      let camURL = package.resolveRelative(manifest.tracks.cameraRelativePath),
      FileManager.default.fileExists(atPath: camURL.path)
    {
      let camAsset = AVURLAsset(url: camURL)
      retainedAssets.append(camAsset)
      cameraDuration = try await camAsset.load(.duration)
      if let camSrc = try await camAsset.loadTracks(withMediaType: .video).first {
        srcCameraTrack = camSrc
        compCameraTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: 2)
      }
    }

    // Optional microphone and system audio tracks.
    var compMicTrack: AVMutableCompositionTrack?
    var srcMicTrack: AVAssetTrack?
    var micDuration: CMTime = .zero
    if let micURL = package.resolveRelative(manifest.tracks.microphoneRelativePath),
      FileManager.default.fileExists(atPath: micURL.path)
    {
      let micAsset = AVURLAsset(url: micURL)
      retainedAssets.append(micAsset)
      micDuration = try await micAsset.load(.duration)
      if let src = try await micAsset.loadTracks(withMediaType: .audio).first {
        srcMicTrack = src
        compMicTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: 3)
      }
    }

    var compSysTrack: AVMutableCompositionTrack?
    var srcSysTrack: AVAssetTrack?
    var sysDuration: CMTime = .zero
    if let sysURL = package.resolveRelative(manifest.tracks.systemAudioRelativePath),
      FileManager.default.fileExists(atPath: sysURL.path)
    {
      let sysAsset = AVURLAsset(url: sysURL)
      retainedAssets.append(sysAsset)
      sysDuration = try await sysAsset.load(.duration)
      if let src = try await sysAsset.loadTracks(withMediaType: .audio).first {
        srcSysTrack = src
        compSysTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: 4)
      }
    }

    // Insert every active timeline range identically across all linked tracks so voice, camera,
    // screen, clicks, zooms, and captions remain frame-accurate after trims/splits/ripple deletes.
    var cursor: CMTime = .zero
    for range in ranges {
      let clampedScreen = clampRange(range, to: screenDuration)
      guard CMTimeGetSeconds(clampedScreen.duration) > 0.001 else { continue }
      do {
        try compScreenTrack.insertTimeRange(clampedScreen, of: srcScreenTrack, at: cursor)
      } catch {
        throw ExportEngineError.readerFailed("insert screen (\(CMTimeGetSeconds(clampedScreen.start))..\(CMTimeGetSeconds(clampedScreen.duration))) failed: \(error)")
      }

      if let cTrack = compCameraTrack, let cSrc = srcCameraTrack {
        let clampedCam = clampRange(clampedScreen, to: cameraDuration)
        if CMTimeGetSeconds(clampedCam.duration) > 0.001 {
          do {
            try cTrack.insertTimeRange(clampedCam, of: cSrc, at: cursor)
          } catch {
            throw ExportEngineError.readerFailed("insert camera failed: \(error)")
          }
        }
      }
      if let mTrack = compMicTrack, let mSrc = srcMicTrack {
        let clampedMic = clampRange(clampedScreen, to: micDuration)
        if CMTimeGetSeconds(clampedMic.duration) > 0.001 {
          do {
            try mTrack.insertTimeRange(clampedMic, of: mSrc, at: cursor)
          } catch {
            throw ExportEngineError.readerFailed("insert mic failed: \(error)")
          }
        }
      }
      if let sTrack = compSysTrack, let sSrc = srcSysTrack {
        let clampedSys = clampRange(clampedScreen, to: sysDuration)
        if CMTimeGetSeconds(clampedSys.duration) > 0.001 {
          do {
            try sTrack.insertTimeRange(clampedSys, of: sSrc, at: cursor)
          } catch {
            throw ExportEngineError.readerFailed("insert system audio failed: \(error)")
          }
        }
      }

      cursor = CMTimeAdd(cursor, clampedScreen.duration)
    }

    let hasCameraTrack = manifest.capture.cameraEnabled && compCameraTrack != nil
    let cameraNaturalSize: CGSize
    if let cSrc = srcCameraTrack {
      let rawSize = try await cSrc.load(.naturalSize)
      let xform = try await cSrc.load(.preferredTransform)
      let transformed = rawSize.applying(xform)
      let w = abs(transformed.width)
      let h = abs(transformed.height)
      cameraNaturalSize = (w > 0 && h > 0) ? CGSize(width: w, height: h) : CGSize(width: 1280, height: 720)
    } else {
      cameraNaturalSize = CGSize(width: 1280, height: 720)
    }

    let compositionSettings = manifest.loadComposition()
    let cameraOverrides = manifest.loadCameraOverrides()
    let splitLayout = try FrameLayout(
      canvas: renderSize,
      orientation: manifest.capture.orientation,
      screenFraction: manifest.capture.screenFraction,
      cameraEnabled: hasCameraTrack,
      bubble: nil
    )
    let fullCanvasLayout = try FrameLayout(
      canvas: renderSize,
      orientation: manifest.capture.orientation,
      screenFraction: manifest.capture.screenFraction,
      cameraEnabled: false
    )

    let screenClips = timeline.layers.clips(.screen, in: timeline)
    let cameraClips = timeline.layers.clips(.camera, in: timeline)
    let screenGaps = screenClips.filter(\.hidden)
    let cameraGaps = cameraClips.filter(\.hidden)
    let mappedZooms = timeline.mappedZoomSegments(from: manifest.loadZoomSegments())
    let mappedClicks = timeline.mappedClicks(from: manifest.loadClicks()).filter { click in
      !screenGaps.contains { $0.start <= click.timestamp && click.timestamp < $0.end }
    }
    let mappedPointerPath = timeline.mappedClicks(from: manifest.pointerPath ?? []).filter { sample in
      !screenGaps.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
    }.sorted { $0.timestamp < $1.timestamp }

    let cameraTransform = manifest.cameraTransform
    let aspectPolicy = manifest.aspectPolicy
    let packageRootURL = package.rootURL
    let zoomsEnabled = manifest.resolvedZoomsEnabled
    let instruction = AutoFrameCompositionInstruction(
      timeRange: CMTimeRange(start: .zero, duration: cursor),
      screenTrackID: compScreenTrack.trackID,
      cameraTrackID: compCameraTrack?.trackID,
      specProvider: { outputTime in
        let hideScreen = screenGaps.contains { $0.start <= outputTime && outputTime < $0.end }
        let hideCamera = cameraGaps.contains { $0.start <= outputTime && outputTime < $0.end }
        var cam = cameraOverrides.resolvedTransform(atOutputTime: outputTime, timeline: timeline, global: cameraTransform)
        var camOpacity = 1.0
        let zoomState: ZoomFrameState = (hideScreen || !zoomsEnabled) ? .resting : (
          callbacks.zoomStateAtOutputTime?(outputTime)
            ?? ZoomEvaluator.evaluate(at: outputTime, segments: mappedZooms, clicks: mappedClicks, pointerPath: mappedPointerPath)
        )
        let rawScreenZoom = callbacks.screenZoomAtOutputTime(outputTime)
        let effectiveScreenZoom: ScreenZoomCrop = zoomsEnabled
          ? rawScreenZoom
          : ScreenZoomCrop(
            normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            highlight: rawScreenZoom.highlight,
            intensity: rawScreenZoom.intensity
          )
        let frameLayout: FrameLayout
        if compositionSettings.isBalancedV2 {
          frameLayout = hasCameraTrack ? splitLayout : fullCanvasLayout
        } else if hasCameraTrack, let coord = CameraPlacementGeometry.visibleOverlay(
          camera: cam, zoom: zoomState, screenHidden: hideScreen,
          cameraSourceSize: cameraNaturalSize, in: renderSize
        ) {
          cam.bubble = coord.bubble
          camOpacity = coord.opacity
          let overlayRect = CameraPlacementGeometry.overlayFrame(
            for: coord.bubble,
            style: cam.overlayStyle,
            sourceCrop: cam.sourceCrop,
            cameraSourceSize: cameraNaturalSize,
            in: renderSize
          )
          frameLayout = fullCanvasLayout.withFloatingCamera(overlayRect, in: renderSize)
        } else if hasCameraTrack {
          frameLayout = splitLayout
        } else {
          frameLayout = fullCanvasLayout
        }
        return SceneRenderSpec(
          canvasSize: renderSize,
          layout: frameLayout,
          soloLayer: hideScreen ? .camera : (hideCamera ? .screen : nil),
          cameraTransform: cam,
          screenZoom: effectiveScreenZoom,
          aspectPolicy: aspectPolicy,
          subtitle: callbacks.subtitleAtOutputTime(outputTime),
          composition: compositionSettings,
          cameraOpacity: camOpacity,
          packageRootURL: packageRootURL,
          zoomState: zoomState,
          zoomsEnabled: zoomsEnabled
        )
      }
    )

    let videoComp = AVMutableVideoComposition()
    videoComp.customVideoCompositorClass = AutoFrameVideoCompositor.self
    videoComp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    videoComp.colorTransferFunction = AVVideoTransferFunction_IEC_sRGB
    videoComp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    videoComp.renderSize = renderSize
    videoComp.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
    videoComp.instructions = [instruction]

    let audioMix = AVMutableAudioMix()
    var inputParams: [AVMutableAudioMixInputParameters] = []
    func mix(_ track: AVCompositionTrack, clips: [LayerClip], volume: Float) {
      let params = AVMutableAudioMixInputParameters(track: track)
      // Anchor both ends. Successive setVolume points interpolate, which would
      // fade a muted clip back in before the following cut.
      for clip in clips {
        let level: Float = clip.audioSilent ? 0 : volume
        let range = CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: 60000),
                                end: CMTime(seconds: clip.end, preferredTimescale: 60000))
        params.setVolumeRamp(fromStartVolume: level, toEndVolume: level, timeRange: range)
      }
      inputParams.append(params)
    }
    if let track = compMicTrack {
      let volume: Float = manifest.audioMix.micMuted ? 0 : min(1, manifest.audioMix.micVolume)
      mix(track, clips: manifest.capture.cameraEnabled ? cameraClips : screenClips, volume: volume)
    }
    if let track = compSysTrack {
      let volume: Float = manifest.audioMix.systemMuted ? 0 : min(1, manifest.audioMix.systemVolume)
      mix(track, clips: screenClips, volume: manifest.audioMix.duckSystemDuringSpeech ? volume * 0.35 : volume)
    }
    audioMix.inputParameters = inputParams

    _ = retainedAssets
    return (composition, videoComp, audioMix)
  }

  private func clampRange(_ range: CMTimeRange, to maxDuration: CMTime) -> CMTimeRange {
    let start = min(max(.zero, range.start), maxDuration)
    let end = min(CMTimeAdd(range.start, range.duration), maxDuration)
    let dur = max(.zero, CMTimeSubtract(end, start))
    return CMTimeRange(start: start, duration: dur)
  }

  private func availableDiskBytes(at url: URL) -> Int64? {
    let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return values?.volumeAvailableCapacityForImportantUsage
  }
}

/// Generates controlled synthetic multi-track `.afstudio` projects (screen chart + sync flashes,
/// distinct synthetic camera track, and 1kHz sync beep mic audio) for automated M3–M7 verification.
public enum SyntheticTakeGenerator {
  public static func createTake(
    in rootURL: URL,
    title: String = "Synthetic One-Take",
    orientation: Orientation = .vertical,
    screenFraction: CGFloat = 0.60,
    cameraEnabled: Bool = true,
    durationSeconds: Double = 2.0,
    fps: Int = 30,
    flashTimes: [Double] = [0.2, 1.0, 1.7]
  ) async throws -> (ProjectPackage, ProjectManifest) {
    let package = ProjectPackage(rootURL: rootURL)
    try package.ensureDirectories()

    let canvasSize = orientation == .vertical ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
    let layout = try FrameLayout(canvas: canvasSize, orientation: orientation, screenFraction: screenFraction, cameraEnabled: cameraEnabled)
    let display = DisplayDescriptor(
      id: 1,
      name: "Synthetic Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )
    let geom = try GuideOverlayGeometry.compute(layout: layout, display: display)

    let screenURL = package.mediaDirectoryURL.appendingPathComponent("screen.mov")
    do {
      try await writeSyntheticVideo(
        to: screenURL,
        width: Int(layout.screen.width),
        height: Int(layout.screen.height),
        durationSeconds: durationSeconds,
        fps: fps
      ) { ctx, w, h, frame, totalFrames in
        let t = Double(frame) / Double(fps)
        let flash = flashTimes.contains { abs($0 - t) <= (0.6 / Double(fps)) }
        TestChartRenderer.draw(
          in: ctx,
          rect: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)),
          subtitle: "\(w) × \(h)",
          motionPhase: CGFloat(frame) / CGFloat(max(1, totalFrames)),
          flashActive: flash
        )
      }
    } catch {
      throw ExportEngineError.writerFailed("screen.mov failed: \(error)")
    }

    // 2. Write distinct synthetic camera track (deep slate-blue with centered marker circle).
    var camRelPath: String? = nil
    if cameraEnabled {
      let camURL = package.mediaDirectoryURL.appendingPathComponent("camera.mov")
      do {
        try await writeSyntheticVideo(to: camURL, width: 640, height: 480, durationSeconds: durationSeconds, fps: fps) { ctx, w, h, frame, totalFrames in
          let cs = CGColorSpaceCreateDeviceRGB()
          ctx.setFillColor(CGColor(colorSpace: cs, components: [0.10, 0.24, 0.36, 1.0])!)
          ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
          // A synchronized camera marker lets tests compare decoded video PTS with AAC onsets.
          if flashTimes.contains(where: { abs($0 * Double(fps) - Double(frame)) < 0.5 }) {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            return
          }
          let angle = CGFloat(frame) / CGFloat(max(1, totalFrames)) * 2 * .pi
          let cx = CGFloat(w) / 2
          let cy = CGFloat(h) / 2
          ctx.setFillColor(CGColor(colorSpace: cs, components: [0.784, 0.914, 0.290, 1.0])!)
          ctx.fillEllipse(in: CGRect(x: cx - 50, y: cy - 50, width: 100, height: 100))
          let mx = cx + cos(angle) * 90
          let my = cy + sin(angle) * 90
          ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
          ctx.fillEllipse(in: CGRect(x: mx - 12, y: my - 12, width: 24, height: 24))
        }
      } catch {
        throw ExportEngineError.writerFailed("camera.mov failed: \(error)")
      }
      camRelPath = "media/camera.mov"
    }

    // 3. Write real 48kHz AAC microphone audio with 1kHz sync tone bursts at flashTimes.
    let micURL = package.mediaDirectoryURL.appendingPathComponent("mic.m4a")
    do {
      try await writeSyntheticAudio(to: micURL, durationSeconds: durationSeconds, toneTimes: flashTimes, toneFrequency: 1000.0)
    } catch {
      throw ExportEngineError.writerFailed("mic.m4a failed: \(error)")
    }

    let snapshot = CaptureSnapshot(
      canvas: canvasSize,
      orientation: orientation,
      screenFraction: screenFraction,
      cameraEnabled: cameraEnabled,
      display: display,
      guide: geom.guide,
      sourceRect: geom.sourceRect,
      captureScale: display.scale,
      fps: fps,
      durationSeconds: durationSeconds
    )
    let tracks = ProjectTracks(
      screenRelativePath: "media/screen.mov",
      cameraRelativePath: camRelPath,
      microphoneRelativePath: "media/mic.m4a",
      systemAudioRelativePath: nil
    )
    let manifest = ProjectManifest(title: title, capture: snapshot, tracks: tracks)
    try package.saveManifest(manifest)
    return (package, manifest)
  }

  private static func writeSyntheticVideo(
    to url: URL,
    width: Int,
    height: Int,
    durationSeconds: Double,
    fps: Int,
    draw: @Sendable (CGContext, Int, Int, Int, Int) -> Void
  ) async throws {
    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    let w = max(2, (width / 2) * 2)
    let h = max(2, (height / 2) * 2)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    writer.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: w,
        AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: max(4_000_000, w * h * 6),
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ],
      ]
    )
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w,
        kCVPixelBufferHeightKey as String: h,
      ]
    )
    writer.add(input)
    guard writer.startWriting() else {
      throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "Video writer start failed")
    }
    writer.startSession(atSourceTime: .zero)
    guard let pool = adaptor.pixelBufferPool else {
      throw ExportEngineError.writerFailed("Missing pixel buffer pool")
    }

    let totalFrames = max(1, Int((durationSeconds * Double(fps)).rounded()))
    let cs = CGColorSpaceCreateDeviceRGB()

    for frame in 0..<totalFrames {
      while !input.isReadyForMoreMediaData {
        try? await Task.sleep(nanoseconds: 1_000_000)
      }
      var buf: CVPixelBuffer?
      guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buf) == kCVReturnSuccess, let buffer = buf else {
        throw ExportEngineError.writerFailed("Buffer allocation failed")
      }
      CVPixelBufferLockBaseAddress(buffer, [])
      if let base = CVPixelBufferGetBaseAddress(buffer),
        let ctx = CGContext(
          data: base,
          width: w,
          height: h,
          bitsPerComponent: 8,
          bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
          space: cs,
          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
      {
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx, w, h, frame, totalFrames)
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
    }

    input.markAsFinished()
    await writer.finishWriting()
    if writer.status == .failed {
      throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "Video writer finish failed")
    }
  }

  private static func writeSyntheticAudio(
    to url: URL,
    durationSeconds: Double,
    toneTimes: [Double],
    toneFrequency: Double
  ) async throws {
    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    let sampleRate: Double = 48_000
    let channels: UInt32 = 2
    let totalSamples = Int((durationSeconds * sampleRate).rounded())

    let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
    let input = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: Int(channels),
        AVEncoderBitRateKey: 192_000,
      ]
    )
    input.expectsMediaDataInRealTime = false
    writer.add(input)
    guard writer.startWriting() else {
      throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "Audio writer start failed")
    }
    writer.startSession(atSourceTime: .zero)

    var asbd = AudioStreamBasicDescription(
      mSampleRate: sampleRate,
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
      mBytesPerPacket: channels * 2,
      mFramesPerPacket: 1,
      mBytesPerFrame: channels * 2,
      mChannelsPerFrame: channels,
      mBitsPerChannel: 16,
      mReserved: 0
    )
    var formatDesc: CMAudioFormatDescription?
    let fmtStatus = CMAudioFormatDescriptionCreate(
      allocator: kCFAllocatorDefault,
      asbd: &asbd,
      layoutSize: 0,
      layout: nil,
      magicCookieSize: 0,
      magicCookie: nil,
      extensions: nil,
      formatDescriptionOut: &formatDesc
    )
    guard fmtStatus == noErr, let desc = formatDesc else {
      throw ExportEngineError.writerFailed("Audio format description failed: \(fmtStatus)")
    }

    let chunkSize = 1024
    var sampleOffset = 0
    while sampleOffset < totalSamples {
      while !input.isReadyForMoreMediaData {
        try? await Task.sleep(nanoseconds: 1_000_000)
      }
      let count = min(chunkSize, totalSamples - sampleOffset)
      let byteCount = count * Int(channels) * MemoryLayout<Int16>.size
      var pcm = [Int16](repeating: 0, count: count * Int(channels))
      for i in 0..<count {
        let t = Double(sampleOffset + i) / sampleRate
        let isTone = toneTimes.contains { t >= $0 && t < $0 + 0.04 }
        let amplitude: Double = isTone ? 0.65 : 0.0
        let val = Int16(max(-32767, min(32767, sin(2.0 * .pi * toneFrequency * t) * amplitude * 32767.0)))
        pcm[i * 2] = val
        pcm[i * 2 + 1] = val
      }

      var blockBuffer: CMBlockBuffer?
      let bStatus = CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault,
        memoryBlock: nil,
        blockLength: byteCount,
        blockAllocator: kCFAllocatorDefault,
        customBlockSource: nil,
        offsetToData: 0,
        dataLength: byteCount,
        flags: kCMBlockBufferAssureMemoryNowFlag,
        blockBufferOut: &blockBuffer
      )
      guard bStatus == noErr, let block = blockBuffer else {
        throw ExportEngineError.writerFailed("BlockBuffer failed: \(bStatus)")
      }
      pcm.withUnsafeBytes { raw in
        _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
      }

      var sampleBuffer: CMSampleBuffer?
      let sStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: kCFAllocatorDefault,
        dataBuffer: block,
        formatDescription: desc,
        sampleCount: count,
        presentationTimeStamp: CMTime(value: CMTimeValue(sampleOffset), timescale: CMTimeScale(sampleRate)),
        packetDescriptions: nil,
        sampleBufferOut: &sampleBuffer
      )
      guard sStatus == noErr, let sb = sampleBuffer else {
        throw ExportEngineError.writerFailed("CMAudioSampleBuffer failed: \(sStatus)")
      }
      input.append(sb)
      sampleOffset += count
    }

    input.markAsFinished()
    await writer.finishWriting()
    if writer.status == .failed {
      throw ExportEngineError.writerFailed(writer.error?.localizedDescription ?? "Audio writer finish failed")
    }
  }
}
