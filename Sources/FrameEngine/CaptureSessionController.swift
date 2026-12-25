@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import FrameCore
@preconcurrency import ScreenCaptureKit

public struct CaptureSessionConfig: Sendable {
  public let projectPackage: ProjectPackage
  public let title: String
  public let layout: FrameLayout
  public let canvasSize: CGSize
  public let orientation: Orientation
  public let screenFraction: CGFloat
  public let display: DisplayDescriptor
  public let guide: CGRect
  public let source: CaptureSource
  public let showsPointer: Bool
  public let showsClicks: Bool
  public let fps: Int
  public let cameraEnabled: Bool
  public let cameraTransform: CameraTransform
  public let cameraDeviceID: String?
  public let microphoneEnabled: Bool
  public let microphoneDeviceID: String?
  public let systemAudioEnabled: Bool
  public let chartWindowID: CGWindowID?
  public let excludedWindowIDs: [CGWindowID]

  public init(
    projectPackage: ProjectPackage,
    title: String,
    layout: FrameLayout,
    canvasSize: CGSize,
    orientation: Orientation,
    screenFraction: CGFloat,
    display: DisplayDescriptor,
    guide: CGRect,
    source: CaptureSource? = nil,
    showsPointer: Bool = true,
    showsClicks: Bool = false,
    fps: Int = 30,
    cameraEnabled: Bool = true,
    cameraTransform: CameraTransform = CameraTransform(),
    cameraDeviceID: String? = nil,
    microphoneEnabled: Bool = true,
    microphoneDeviceID: String? = nil,
    systemAudioEnabled: Bool = false,
    chartWindowID: CGWindowID? = nil,
    excludedWindowIDs: [CGWindowID] = []
  ) {
    self.projectPackage = projectPackage
    self.title = title
    self.layout = layout
    self.canvasSize = canvasSize
    self.orientation = orientation
    self.screenFraction = screenFraction
    self.display = display
    self.guide = guide
    self.source = source ?? .autoFrame(guide)
    self.showsPointer = showsPointer
    self.showsClicks = showsClicks
    self.fps = fps
    self.cameraEnabled = cameraEnabled
    self.cameraTransform = cameraTransform
    self.cameraDeviceID = cameraDeviceID
    self.microphoneEnabled = microphoneEnabled
    self.microphoneDeviceID = microphoneDeviceID
    self.systemAudioEnabled = systemAudioEnabled
    self.chartWindowID = chartWindowID
    self.excludedWindowIDs = excludedWindowIDs
  }
}

public struct CaptureSessionResult: Sendable {
  public let manifest: ProjectManifest
  public let health: CaptureHealthReport
}

/// Coordinates synchronized multi-track capture (ScreenCaptureKit display region + optional
/// system audio + microphone + AVFoundation camera) onto a shared clock with fragmented
/// QuickTime writers for crash recovery and synchronized pause/resume.
public final class CaptureSessionController: NSObject, @unchecked Sendable {
  private let queue = DispatchQueue(label: "com.autoframestudio.capturesession", qos: .userInitiated)
  private var config: CaptureSessionConfig?
  private var scStream: SCStream?
  private weak var sharedPreview: SCStream?
  private var previewFrame: (@Sendable (CVPixelBuffer?) -> Void)?
  private var expectedSize: (Int, Int)?
  private var unexpectedFrameSize: (Int, Int)?
  private var cachedPreviewStreamID: ObjectIdentifier?
  private var cachedPreviewBuffer: CVPixelBuffer?

  func setSharedPreview(_ stream: SCStream, output: @escaping @Sendable (CVPixelBuffer?) -> Void, initial: Bool) throws {
    if initial { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) }
    queue.sync {
      let id = ObjectIdentifier(stream)
      if cachedPreviewStreamID != id {
        cachedPreviewStreamID = id
        cachedPreviewBuffer = nil
      }
      sharedPreview = stream
      previewFrame = output
    }
  }

  func clearSharedPreview(_ stream: SCStream, dropCachedFrame: Bool = true) {
    queue.sync {
      if sharedPreview === stream {
        sharedPreview = nil
        previewFrame = nil
      }
      if dropCachedFrame && cachedPreviewStreamID == ObjectIdentifier(stream) {
        cachedPreviewStreamID = nil
        cachedPreviewBuffer = nil
      }
    }
  }

  func cachedSharedPreviewImage(for stream: SCStream, matchingWidth width: Int, height: Int) -> CGImage? {
    let buffer: CVPixelBuffer? = queue.sync {
      guard cachedPreviewStreamID == ObjectIdentifier(stream),
            let cached = cachedPreviewBuffer,
            CVPixelBufferGetWidth(cached) == width,
            CVPixelBufferGetHeight(cached) == height else { return nil }
      return cached
    }
    guard let buffer else { return nil }
    let ciImage = CIImage(cvPixelBuffer: buffer)
    let context = CIContext(options: [.cacheIntermediates: false])
    return context.createCGImage(ciImage, from: ciImage.extent)
  }

  /// Stores a synthetic or live preview buffer for unit testing and static-source startup recovery.
  func cachePreviewBuffer(_ buffer: CVPixelBuffer, streamID: ObjectIdentifier) {
    queue.sync {
      cachedPreviewStreamID = streamID
      cachedPreviewBuffer = buffer
    }
  }

  /// Seeds a single screen frame from an exact-size cached preview buffer when a running stream
  /// stays idle (static window or static display) right after configuration handoff.
  @discardableResult
  func seedInitialScreenFrameIfNeeded(streamID: ObjectIdentifier, expectedSize: (Int, Int)) -> Bool {
    queue.sync {
      guard isRecording, screenWritten == 0, interruption == nil,
            cachedPreviewStreamID == streamID,
            let buffer = cachedPreviewBuffer,
            CVPixelBufferGetWidth(buffer) == expectedSize.0,
            CVPixelBufferGetHeight(buffer) == expectedSize.1 else { return false }
      var format: CMVideoFormatDescription?
      guard CMVideoFormatDescriptionCreateForImageBuffer(
        allocator: kCFAllocatorDefault,
        imageBuffer: buffer,
        formatDescriptionOut: &format
      ) == noErr, let format else { return false }
      var sample: CMSampleBuffer?
      let now = CMClockGetTime(CMClockGetHostTimeClock())
      var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: now, decodeTimeStamp: .invalid)
      guard CMSampleBufferCreateReadyWithImageBuffer(
        allocator: kCFAllocatorDefault,
        imageBuffer: buffer,
        formatDescription: format,
        sampleTiming: &timing,
        sampleBufferOut: &sample
      ) == noErr, let sample else { return false }
      onScreenPreview?(buffer)
      acceptScreen(sample)
      return screenWritten > 0
    }
  }

  /// Stops any active capture stream and cancels all writers, removing the partial package if requested.
  public func cancelRecording(removePackageDirectory: Bool = true) async {
    let (activeStream, activePackage): (SCStream?, ProjectPackage?) = queue.sync {
      let s = self.scStream
      let pkg = self.config?.projectPackage
      self.isRecording = false
      self.scStream = nil
      return (s, pkg)
    }
    if let activeStream {
      try? await activeStream.stopCapture()
    }
    if let activePackage {
      abortWritingAndCleanup(package: activePackage, removePackageDirectory: removePackageDirectory)
    } else {
      let camera: AVCaptureSession? = queue.sync {
        self.config = nil
        expectedSize = nil
        unexpectedFrameSize = nil
        cachedPreviewStreamID = nil
        cachedPreviewBuffer = nil
        for writer in takeWriters() where writer.status == .writing { writer.cancelWriting() }
        defer { cameraSession = nil }
        return cameraSession
      }
      camera?.stopRunning()
    }
  }

  /// Cancels an active or failed writing setup cleanly, removing the partial package if requested.
  func abortWritingAndCleanup(package: ProjectPackage, removePackageDirectory: Bool) {
    let camera: AVCaptureSession? = queue.sync {
      isRecording = false
      scStream = nil
      self.config = nil
      expectedSize = nil
      unexpectedFrameSize = nil
      cachedPreviewStreamID = nil
      cachedPreviewBuffer = nil
      for writer in takeWriters() where writer.status == .writing { writer.cancelWriting() }
      defer { cameraSession = nil }
      return cameraSession
    }
    camera?.stopRunning()
    package.clearRecordingInProgress()
    if removePackageDirectory {
      try? FileManager.default.removeItem(at: package.rootURL)
    }
  }

  private var cameraSession: AVCaptureSession?
  private var clock = SessionClock()

  private var screenWriter: AVAssetWriter?
  private var screenInput: AVAssetWriterInput?
  private var cameraWriter: AVAssetWriter?
  private var cameraInput: AVAssetWriterInput?
  private var micWriter: AVAssetWriter?
  private var micInput: AVAssetWriterInput?
  private var sysWriter: AVAssetWriter?
  private var sysInput: AVAssetWriterInput?

  private var isRecording = false
  private var screenWritten = 0
  private var screenDropped = 0
  private var lastScreenPTS: Double = 0
  private var lastAppendedPTS: [ObjectIdentifier: CMTime] = [:]
  private var writerSampleCount: [ObjectIdentifier: Int] = [:]
  private var interruption: String?
  private var hostTime: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

  public var interruptionMessage: String? {
    queue.sync {
      if let interruption { return interruption }
      // Detect a disconnected or stalled input even when the static screen is healthy.
      if isRecording, !clock.isPaused {
        let now = clock.elapsed(at: hostTime)
        for (writer, name) in [(cameraWriter, "Camera"), (micWriter, "Microphone")] {
          guard let writer else { continue }
          let last = lastAppendedPTS[ObjectIdentifier(writer)]?.seconds ?? 0
          if now - last > 4 { return name + " stopped delivering samples. Check the selected device." }
        }
      }
      for writer in [screenWriter, cameraWriter, micWriter, sysWriter].compactMap({ $0 }) where writer.status == .failed {
        return writer.error?.localizedDescription ?? "Failed to write " + writer.outputURL.lastPathComponent
      }
      return nil
    }
  }
  public var elapsedSeconds: Double {
    queue.sync { clock.elapsed(at: hostTime) }
  }

  /// Optional live preview callbacks (never block capture queue).
  private var onCameraPreview: (@Sendable (CVPixelBuffer) -> Void)?
  public var onScreenPreview: (@Sendable (CVPixelBuffer) -> Void)?

  public func setCameraPreview(_ callback: (@Sendable (CVPixelBuffer) -> Void)?) {
    queue.sync { onCameraPreview = callback }
  }

  public func stopCameraPreview() {
    let session: AVCaptureSession? = queue.sync {
      onCameraPreview = nil
      guard !isRecording else { return nil }
      defer { cameraSession = nil }
      return cameraSession
    }
    session?.stopRunning()
  }

  /// Warms up the camera session before countdown so first frames arrive immediately on Record.
  public func warmUpCamera(deviceID: String? = nil) throws {
    if let existing = queue.sync(execute: { cameraSession }) {
      let current = (existing.inputs.first as? AVCaptureDeviceInput)?.device.uniqueID
      if existing.isRunning && (deviceID == nil || deviceID == current) { return }
      queue.sync { cameraSession = nil }
      existing.stopRunning()
    }
    let session = AVCaptureSession()
    session.beginConfiguration()
    if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

    let device: AVCaptureDevice?
    if let deviceID {
      device = AVCaptureDevice(uniqueID: deviceID)
    } else {
      device = AVCaptureDevice.default(for: .video)
    }
    guard let videoDevice = device else {
      throw ScreenCaptureError.writerCreationFailed("No camera device available")
    }
    let input = try AVCaptureDeviceInput(device: videoDevice)
    guard session.canAddInput(input) else { throw ScreenCaptureError.writerCreationFailed("Camera input unavailable") }
    session.addInput(input)

    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: queue)
    guard session.canAddOutput(output) else { throw ScreenCaptureError.writerCreationFailed("Camera output unavailable") }
    session.addOutput(output)

    if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = false
    }
    session.commitConfiguration()
    session.startRunning()
    guard session.isRunning else { throw ScreenCaptureError.writerCreationFailed("Camera could not start") }
    queue.sync { self.cameraSession = session }
  }

  private func attachMicrophone(deviceID: String?) throws {
    guard let session = queue.sync(execute: { cameraSession }),
          let device = deviceID.map({ AVCaptureDevice(uniqueID: $0) }) ?? AVCaptureDevice.default(for: .audio)
    else { throw ScreenCaptureError.writerCreationFailed("Selected microphone unavailable") }
    let input = try AVCaptureDeviceInput(device: device)
    let output = AVCaptureAudioDataOutput()
    output.setSampleBufferDelegate(self, queue: queue)
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    guard session.canAddInput(input) else { throw ScreenCaptureError.writerCreationFailed("Microphone input unavailable") }
    session.addInput(input)
    guard session.canAddOutput(output) else { throw ScreenCaptureError.writerCreationFailed("Microphone output unavailable") }
    session.addOutput(output)
  }

  private func ensureMediaAccess(for type: AVMediaType) async -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: type) {
    case .authorized: return true
    case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
    case .denied, .restricted: return false
    @unknown default: return false
    }
  }

  public func start(config: CaptureSessionConfig, availableDisplays: [DisplayDescriptor],
                    shared: SharedCapture? = nil) async throws {
    try await startCapture(config: config, availableDisplays: availableDisplays, shared: shared)
  }

  private func startCapture(config: CaptureSessionConfig, availableDisplays: [DisplayDescriptor],
                            shared: SharedCapture?) async throws {
    guard !queue.sync(execute: { isRecording }) else {
      throw ScreenCaptureError.captureAlreadyRunning
    }
    try DisplayChangeValidator.verifyUnchanged(expected: config.display, availableDisplays: availableDisplays)
    guard !FileManager.default.fileExists(atPath: config.projectPackage.rootURL.path) else {
      throw ScreenCaptureError.writerCreationFailed("A take already exists at this location.")
    }

    let scConfig = SCStreamConfiguration()
    let filter: SCContentFilter?
    if let shared {
      try await shared.configure(scConfig, source: config.source, display: config.display, preview: false,
        pointer: config.showsPointer, clicks: config.showsClicks)
      filter = nil
    } else {
      guard CGPreflightScreenCaptureAccess() else {
        throw ScreenCaptureError.writerCreationFailed("Choose a screen or window to share.")
      }
      let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
      filter = try config.source.configure(scConfig, content: content, display: config.display,
        chartID: config.chartWindowID, preview: false, pointer: config.showsPointer, clicks: config.showsClicks)
    }
    let outW = scConfig.width
    let outH = scConfig.height
    scConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, config.fps)))
    scConfig.queueDepth = 4
    scConfig.capturesAudio = config.systemAudioEnabled
    // Keep voice and picture on the same AVCaptureSession timebase for every device pair.
    scConfig.captureMicrophone = config.microphoneEnabled && !config.cameraEnabled
    if scConfig.captureMicrophone { scConfig.microphoneCaptureDeviceID = config.microphoneDeviceID }
    scConfig.sampleRate = 48_000
    scConfig.channelCount = 2

    if config.microphoneEnabled, !(await ensureMediaAccess(for: .audio)) {
      throw ScreenCaptureError.writerCreationFailed("Allow microphone access or turn off the microphone.")
    }
    if config.cameraEnabled, !(await ensureMediaAccess(for: .video)) {
      throw ScreenCaptureError.writerCreationFailed("Allow camera access or turn off the camera.")
    }
    try Task.checkCancellation()

    // Transfer happens only after non-destructive validation succeeds, so pre-start failures
    // or cancellation do not destroy a valid picker selection.
    let stream: SCStream
    let running: Bool
    if let shared {
      (stream, running) = try await shared.transfer(configuration: scConfig)
    } else if let filter {
      stream = SCStream(filter: filter, configuration: scConfig, delegate: self)
      running = false
    } else { throw ScreenCaptureError.displayNotFound(config.display.id) }
    var createdPackage = false
    do {
      if !running { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) }
      if config.systemAudioEnabled {
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
      }
      if scConfig.captureMicrophone {
        try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
      }
      if config.cameraEnabled { try warmUpCamera(deviceID: config.cameraDeviceID) }
      if config.cameraEnabled && config.microphoneEnabled {
        try attachMicrophone(deviceID: config.microphoneDeviceID)
      }
      try config.projectPackage.markRecordingInProgress()
      createdPackage = true
      try beginWriting(config: config, screenSize: (outW, outH), stream: stream)
      if running {
        try await stream.updateConfiguration(scConfig)
        queue.sync { self.unexpectedFrameSize = nil }
      } else {
        try await stream.startCapture()
      }
      // A successful startCapture / updateConfiguration does not guarantee an immediate frame
      // if the captured source is visually static.
      let streamID = ObjectIdentifier(stream)
      for tick in 0..<60 {
        try Task.checkCancellation()
        if let error = interruptionMessage { throw ScreenCaptureError.writerCreationFailed(error) }
        if queue.sync(execute: { screenWritten > 0 }) {
          queue.sync {
            if cachedPreviewStreamID == streamID {
              cachedPreviewStreamID = nil
              cachedPreviewBuffer = nil
            }
          }
          return
        }
        // If a reused stream kept the exact same output dimensions (e.g., a static window <= 960pt),
        // ScreenCaptureKit may stay idle without emitting a redundant complete frame.
        if running && tick == 10 && seedInitialScreenFrameIfNeeded(streamID: streamID, expectedSize: (outW, outH)) {
          queue.sync {
            cachedPreviewStreamID = nil
            cachedPreviewBuffer = nil
          }
          return
        }
        try await Task.sleep(for: .milliseconds(80))
      }
      if let actual = queue.sync(execute: { unexpectedFrameSize }) {
        throw ScreenCaptureError.writerCreationFailed(
          "Screen frames arrived at \(actual.0)×\(actual.1) instead of \(outW)×\(outH). Choose the display or window again."
        )
      }
      throw ScreenCaptureError.writerCreationFailed("No screen frames arrived. Choose the display or window again.")
    } catch {
      try? await stream.stopCapture()
      abortWritingAndCleanup(package: config.projectPackage, removePackageDirectory: createdPackage)
      throw error
    }
  }

  // Also exercised by synthetic sample-buffer tests, without hardware access.
  func beginWriting(config: CaptureSessionConfig, screenSize: (Int, Int), stream: SCStream? = nil) throws {
    try queue.sync {
      try prepareWriters(config: config, screenSize: screenSize)
      self.config = config
      scStream = stream
      expectedSize = screenSize
      unexpectedFrameSize = nil
      clock = SessionClock()
      lastAppendedPTS.removeAll()
      writerSampleCount.removeAll()
      interruption = nil
      isRecording = true
      screenWritten = 0
      screenDropped = 0
      lastScreenPTS = 0
    }
  }

  private func takeWriters() -> [AVAssetWriter] {
    let all = [screenWriter, cameraWriter, micWriter, sysWriter].compactMap { $0 }
    screenWriter = nil
    cameraWriter = nil
    micWriter = nil
    sysWriter = nil
    screenInput = nil
    cameraInput = nil
    micInput = nil
    sysInput = nil
    return all
  }

  public func pause() {
    queue.async {
      guard self.isRecording else { return }
      self.clock.pause(at: self.hostTime)
    }
  }

  public func resume() {
    queue.async {
      guard self.isRecording else { return }
      self.clock.resume(at: self.hostTime)
    }
  }

  public func stop() async throws -> CaptureSessionResult {
    let (activeStream, activeCamera, activeConfig): (SCStream?, AVCaptureSession?, CaptureSessionConfig?) = queue.sync {
      self.isRecording = false
      let s = self.scStream
      let c = self.cameraSession
      let cfg = self.config
      self.config = nil
      if let cfg, screenWritten > 0 {
        let end = max(lastScreenPTS + 1 / Double(cfg.fps), clock.elapsed(at: hostTime))
        lastScreenPTS = end
        if screenWriter?.status == .writing {
          screenWriter?.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 60000))
        }
      }
      self.scStream = nil
      self.cameraSession = nil
      self.expectedSize = nil
      self.unexpectedFrameSize = nil
      self.cachedPreviewStreamID = nil
      self.cachedPreviewBuffer = nil
      return (s, c, cfg)
    }

    if let activeStream {
      try? await activeStream.stopCapture()
    }
    activeCamera?.stopRunning()

    let (activeWriters, emptyOptionalWriters, finalClock, written, dropped, duration): ([AVAssetWriter], [AVAssetWriter], SessionClock, Int, Int, Double) = queue.sync {
      let screenID = screenWriter.map(ObjectIdentifier.init)
      screenInput?.markAsFinished()
      cameraInput?.markAsFinished()
      micInput?.markAsFinished()
      sysInput?.markAsFinished()
      let all = takeWriters()
      var active: [AVAssetWriter] = []
      var emptyOptional: [AVAssetWriter] = []
      for writer in all {
        let id = ObjectIdentifier(writer)
        let count = writerSampleCount[id] ?? 0
        if id == screenID || count > 0 {
          active.append(writer)
        } else {
          emptyOptional.append(writer)
        }
      }
      return (active, emptyOptional, self.clock, self.screenWritten, self.screenDropped, self.lastScreenPTS)
    }

    for writer in emptyOptionalWriters {
      if writer.status == .writing { writer.cancelWriting() }
      try? FileManager.default.removeItem(at: writer.outputURL)
    }
    for writer in activeWriters where writer.status == .writing {
      await writer.finishWriting()
    }

    guard let cfg = activeConfig else {
      throw ScreenCaptureError.notRecording
    }

    guard written > 0 else { throw ScreenCaptureError.writerCreationFailed("No screen frames were recorded.") }
    for writer in activeWriters where writer.status != .completed {
      throw ScreenCaptureError.writerCreationFailed(writer.error?.localizedDescription ?? "Could not finish " + writer.outputURL.lastPathComponent)
    }

    let sourceRect = try cfg.source.localRect(on: cfg.display)
    let snapshot = CaptureSnapshot(
      canvas: cfg.canvasSize,
      orientation: cfg.orientation,
      screenFraction: cfg.screenFraction,
      cameraEnabled: cfg.cameraEnabled && FileManager.default.fileExists(atPath: cfg.projectPackage.mediaDirectoryURL.appendingPathComponent("camera.mov").path),
      display: cfg.display,
      guide: cfg.guide,
      sourceRect: sourceRect,
      captureScale: cfg.display.scale,
      fps: cfg.fps,
      durationSeconds: max(0.033, duration),
      pauses: finalClock.completedPauses,
      captureMode: cfg.source.captureMode
    )

    let fm = FileManager.default
    let tracks = ProjectTracks(
      screenRelativePath: fm.fileExists(atPath: cfg.projectPackage.mediaDirectoryURL.appendingPathComponent("screen.mov").path) ? "media/screen.mov" : nil,
      cameraRelativePath: (cfg.cameraEnabled && fm.fileExists(atPath: cfg.projectPackage.mediaDirectoryURL.appendingPathComponent("camera.mov").path)) ? "media/camera.mov" : nil,
      microphoneRelativePath: (cfg.microphoneEnabled && fm.fileExists(atPath: cfg.projectPackage.mediaDirectoryURL.appendingPathComponent("mic.m4a").path)) ? "media/mic.m4a" : nil,
      systemAudioRelativePath: (cfg.systemAudioEnabled && fm.fileExists(atPath: cfg.projectPackage.mediaDirectoryURL.appendingPathComponent("system.m4a").path)) ? "media/system.m4a" : nil
    )

    var manifest = ProjectManifest(title: cfg.title, capture: snapshot, tracks: tracks, cameraTransform: cfg.cameraTransform)
    if cfg.source.captureMode != .autoFrame {
      manifest.aspectPolicy = .containWithBackground
      let splitShare = CompositionSettings.clampSplitCameraShare(1.0 - cfg.screenFraction)
      if snapshot.cameraEnabled && cfg.cameraTransform.bubble == nil {
        manifest.cameraTransform.restingLayout = .splitScreenFirst
        manifest.compositionJSON = try? JSONEncoder().encode(
          CompositionSettings.balancedSplitDefault(splitCameraShare: splitShare)
        )
      } else {
        if snapshot.cameraEnabled, let bubble = cfg.cameraTransform.bubble {
          manifest.cameraTransform.restingLayout = .floating
          manifest.cameraTransform.savedFloatingBubble = bubble
        }
        manifest.compositionJSON = try? JSONEncoder().encode(
          CompositionSettings(
            aspectPreset: .original,
            background: .hidden,
            padding: 0,
            cornerRadius: 0,
            shadowRadius: 0,
            shadowOpacity: 0,
            layoutVersion: 2,
            splitCameraShare: splitShare
          )
        )
      }
    }
    try cfg.projectPackage.saveManifest(manifest)
    cfg.projectPackage.clearRecordingInProgress()

    return CaptureSessionResult(
      manifest: manifest,
      health: CaptureHealthReport(capturedFrames: written, droppedFrames: dropped)
    )
  }

  private func prepareWriters(config: CaptureSessionConfig, screenSize: (Int, Int)) throws {
    let mediaDir = config.projectPackage.mediaDirectoryURL
    let (sw, si) = try makeVideoWriter(url: mediaDir.appendingPathComponent("screen.mov"), width: screenSize.0, height: screenSize.1, fps: config.fps)
    self.screenWriter = sw
    self.screenInput = si

    if config.cameraEnabled {
      let (cw, ci) = try makeVideoWriter(url: mediaDir.appendingPathComponent("camera.mov"), width: 1280, height: 720, fps: config.fps)
      self.cameraWriter = cw
      self.cameraInput = ci
    }
    if config.microphoneEnabled {
      let (mw, mi) = try makeAudioWriter(url: mediaDir.appendingPathComponent("mic.m4a"))
      self.micWriter = mw
      self.micInput = mi
    }
    if config.systemAudioEnabled {
      let (aw, ai) = try makeAudioWriter(url: mediaDir.appendingPathComponent("system.m4a"))
      self.sysWriter = aw
      self.sysInput = ai
    }
  }

  private func makeVideoWriter(url: URL, width: Int, height: Int, fps: Int) throws -> (AVAssetWriter, AVAssetWriterInput) {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoColorPropertiesKey: SDRVideo.properties,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: max(4_000_000, width * height * 6),
          AVVideoExpectedSourceFrameRateKey: fps,
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ],
      ]
    )
    input.expectsMediaDataInRealTime = true
    writer.add(input)
    guard writer.startWriting() else {
      throw ScreenCaptureError.writerCreationFailed(writer.error?.localizedDescription ?? "Video writer failed")
    }
    writer.startSession(atSourceTime: .zero)
    return (writer, input)
  }

  private func makeAudioWriter(url: URL) throws -> (AVAssetWriter, AVAssetWriterInput) {
    let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
    let input = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 192_000,
      ]
    )
    input.expectsMediaDataInRealTime = true
    writer.add(input)
    guard writer.startWriting() else {
      throw ScreenCaptureError.writerCreationFailed(writer.error?.localizedDescription ?? "Audio writer failed")
    }
    writer.startSession(atSourceTime: .zero)
    return (writer, input)
  }

  private func appendSample(
    _ sampleBuffer: CMSampleBuffer,
    to writer: AVAssetWriter?,
    input: AVAssetWriterInput?,
    sourceClock: CMClock? = nil
  ) -> Bool {
    guard let writer, let input else { return false }
    let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    guard rawPTS.isValid else { return false }
    let hostPTS: CMTime
    if let sourceClock {
      hostPTS = CMSyncConvertTime(rawPTS, from: sourceClock, to: CMClockGetHostTimeClock())
    } else {
      hostPTS = rawPTS
    }
    let rawSec = CMTimeGetSeconds(hostPTS)
    guard rawSec.isFinite, writer.status == .writing else { return false }
    if clock.sessionStart == nil {
      guard writer === screenWriter else { return false }
      clock.begin(at: rawSec)
    }
    guard let recSec = clock.recordingTime(for: rawSec), input.isReadyForMoreMediaData else { return false }
    // Audio packets contain many PCM samples. Keep the per-sample duration.
    var timing = CMSampleTimingInfo()
    guard CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &timing) == noErr else { return false }
    timing.presentationTimeStamp = CMTime(seconds: recSec, preferredTimescale: max(60000, hostPTS.timescale))
    timing.decodeTimeStamp = .invalid

    // Guard against duplicate or non-monotonic timestamps so AVAssetWriter never fails mid-take.
    let writerID = ObjectIdentifier(writer)
    if let prev = lastAppendedPTS[writerID], timing.presentationTimeStamp <= prev {
      return false
    }

    var retimed: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(
      allocator: kCFAllocatorDefault,
      sampleBuffer: sampleBuffer,
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleBufferOut: &retimed
    ) == noErr, let out = retimed else { return false }

    guard input.append(out) else { return false }
    lastAppendedPTS[writerID] = timing.presentationTimeStamp
    writerSampleCount[writerID, default: 0] += 1
    return true
  }

  func acceptScreen(_ sampleBuffer: CMSampleBuffer) {
    guard isRecording, CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }
    if appendSample(sampleBuffer, to: screenWriter, input: screenInput) {
      screenWritten += 1
      lastScreenPTS = max(lastScreenPTS, clock.recordingTime(for: sampleBuffer.presentationTimeStamp.seconds) ?? 0)
    } else if !clock.isPaused { screenDropped += 1 }
  }
}

extension CaptureSessionController: SCStreamOutput, SCStreamDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
  public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard CMSampleBufferIsValid(sampleBuffer) else { return }
    if stream === sharedPreview {
      if type == .screen, let image = sampleBuffer.imageBuffer,
        let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
        let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete {
        cachedPreviewStreamID = ObjectIdentifier(stream)
        cachedPreviewBuffer = image
        previewFrame?(image)
      }
      return
    }
    guard stream === scStream, isRecording else { return }
    switch type {
    case .screen:
      guard let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
        let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
        let buffer = sampleBuffer.imageBuffer else { return }
      if let (width, height) = expectedSize,
        CVPixelBufferGetWidth(buffer) != width || CVPixelBufferGetHeight(buffer) != height {
        unexpectedFrameSize = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
        return
      }
      onScreenPreview?(buffer)
      acceptScreen(sampleBuffer)
    case .audio:
      _ = appendSample(sampleBuffer, to: sysWriter, input: sysInput)
    case .microphone:
      _ = appendSample(sampleBuffer, to: micWriter, input: micInput)
    @unknown default:
      break
    }
  }

  public func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    if output is AVCaptureAudioDataOutput {
      guard isRecording, let session = cameraSession, session.outputs.contains(where: { $0 === output }) else { return }
      _ = appendSample(sampleBuffer, to: micWriter, input: micInput, sourceClock: session.synchronizationClock)
      return
    }
    if let preview = onCameraPreview, let buf = CMSampleBufferGetImageBuffer(sampleBuffer) {
      preview(buf)
    }
    guard isRecording else { return }
    _ = appendSample(sampleBuffer, to: cameraWriter, input: cameraInput, sourceClock: cameraSession?.synchronizationClock)
  }

  public func stream(_ stream: SCStream, didStopWithError error: any Error) {
    queue.async {
      if self.sharedPreview === stream {
        self.previewFrame?(nil)
        self.sharedPreview = nil
        self.previewFrame = nil
        if self.cachedPreviewStreamID == ObjectIdentifier(stream) {
          self.cachedPreviewStreamID = nil
          self.cachedPreviewBuffer = nil
        }
        return
      }
      guard self.scStream === stream else { return }
      self.interruption = error.localizedDescription
      self.isRecording = false
    }
  }
}
