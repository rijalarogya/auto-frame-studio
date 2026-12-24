@preconcurrency import AVFoundation
import AppKit
import CoreImage
import FrameCore
import FrameEngine
import Metal
@preconcurrency import ScreenCaptureKit
import SwiftUI

// Keep only the newest immutable frame. Conversion never runs on the writer queue.
private struct PreviewBuffer: @unchecked Sendable {
  let pixels: CVPixelBuffer
}

private final class PreviewFeed: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
  let frames: AsyncStream<PreviewBuffer>
  let sink: AsyncStream<PreviewBuffer>.Continuation

  override init() {
    (frames, sink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
    guard let pixels = sample.imageBuffer,
      let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let status = info.first?[.status] as? Int, SCFrameStatus(rawValue: status) == .complete else { return }
    sink.yield(PreviewBuffer(pixels: pixels))
  }

  func stream(_ stream: SCStream, didStopWithError error: any Error) {
    sink.finish()
  }

  // Check a sparse grid on the preview worker only. A privacy shutter can
  // deliver valid but black BGRA frames even when the camera is authorized.
  private func isBlack(_ buffer: CVPixelBuffer) -> Bool {
    guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return false }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    for y in 1...12 {
      let offset = y * CVPixelBufferGetHeight(buffer) / 13 * stride
      for x in 1...16 {
        let i = offset + x * CVPixelBufferGetWidth(buffer) / 17 * 4
        if max(base[i], base[i+1], base[i+2]) > 18 { return false }
      }
    }
    return true
  }

  func render(into pane: PreviewPane, camera: Bool = false, thumbnail: Bool = false, onFrame: (@MainActor () -> Void)? = nil) async {
    var darkSince: ContinuousClock.Instant?
    var lastCheck: ContinuousClock.Instant?
    var lastPublish: ContinuousClock.Instant?
    var dark = false
    let options: [CIContextOption: Any] = [.cacheIntermediates: false]
    let context = MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    for await frame in frames {
      guard !Task.isCancelled else { return }
      // Throttle UI preview delivery to ~15 fps so idle setup stays cool and low-CPU.
      if let lastPublish, lastPublish.duration(to: .now) < .milliseconds(66) {
        continue
      }
      lastPublish = .now

      if camera && (lastCheck?.duration(to: .now) ?? .seconds(1)) >= .milliseconds(400) {
        lastCheck = .now
        if isBlack(frame.pixels) {
          darkSince = darkSince ?? .now
        } else {
          darkSince = nil
        }
        dark = (darkSince?.duration(to: .now) ?? .zero) > .seconds(2)
      }
      let showDarkWarning = dark
      var image = CIImage(cvPixelBuffer: frame.pixels)
      let maxEdge = max(image.extent.width, image.extent.height)
      let limit: CGFloat = thumbnail ? 720 : 1440
      if camera && maxEdge > limit {
        let scale = limit / maxEdge
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      }
      if let result = context.createCGImage(image, from: image.extent) {
        await MainActor.run {
          guard !Task.isCancelled else { return }
          pane.image = result
          if pane.isDark != showDarkWarning { pane.isDark = showDarkWarning }
          if pane.error != nil { pane.error = nil }
          onFrame?()
        }
      }
    }
  }
}

@MainActor @Observable
final class PreviewPane {
  var isDark = false
  var ready = false
  var image: CGImage? {
    didSet { if (image != nil) != ready { ready = image != nil } }
  }
  var error: String?
  var denied = false
}

struct PreviewRegion: Equatable {
  let display: DisplayDescriptor
  let source: CaptureSource?
  let pointer: Bool
  let clicks: Bool
}

@MainActor @Observable
final class LivePreview {
  var windows: [WindowChoice] = []
  var shared: SharedCapture?
  private var preparedDisplay: SharedCapture?
  var displayStandby = false
  private(set) var needsSource = false
  private var access = ScreenAccessState()
  var canRetryDirectAccess: Bool { needsSource && shared == nil && access.granted }
  private let preflight: () -> Bool

  init(preflight: @escaping () -> Bool = CGPreflightScreenCaptureAccess) {
    self.preflight = preflight
  }

  func releaseSelection() {
    preparedDisplay?.close()
    preparedDisplay = nil
    shared?.close()
    shared = nil
    displayStandby = false
  }

  func takeSelection() -> SharedCapture? {
    defer { shared = nil; preparedDisplay = nil; displayStandby = false }
    return shared ?? preparedDisplay
  }

  /// Restores an unclosed picked selection when countdown is cancelled or pre-transfer
  /// validation fails, avoiding repeated system picker prompts.
  func restoreSelection(_ selection: SharedCapture, picked: Bool) {
    guard !selection.isClosed else { return }
    if picked {
      shared = selection
    } else {
      selection.close()
    }
  }

  func retryScreenAccess() { access.retry() }

  func accessChanged() -> Bool {
    let gained = access.refresh(granted: preflight())
    return gained && needsSource && shared == nil
  }

  private func offerPicker() {
    needsSource = true
    screen.image = nil
    activeRegion = nil
    screen.error = "Select what to share"
    windows = []
  }
  var activeRegion: PreviewRegion?
  let camera = PreviewPane()
  let screen = PreviewPane()
  let recorder = CaptureSessionController()
  private let cameraQueue = DispatchQueue(label: "studio.camera.lifecycle", qos: .userInitiated)

  // The main window is ordered out during a take. Keep the monitor alive
  // independently of SwiftUI's setup task, using the writer's existing feed.
  private var monitorTask: Task<Void, Never>?

  func startMonitor() {
    stopMonitor()
    let feed = PreviewFeed()
    recorder.setCameraPreview { pixels in feed.sink.yield(PreviewBuffer(pixels: pixels)) }
    monitorTask = Task { [camera] in await feed.render(into: camera, camera: true, thumbnail: true) }
  }

  func stopMonitor() {
    recorder.setCameraPreview(nil)
    monitorTask?.cancel()
    monitorTask = nil
  }

  func showCamera(enabled: Bool, recording: Bool, deviceID: String?) async {
    guard !recording else { return }
    camera.isDark = false
    camera.image = nil
    camera.error = nil
    camera.denied = false
    guard enabled else { stopCamera(); return }
    let status = AVCaptureDevice.authorizationStatus(for: .video)
    guard status == .authorized else {
      stopCamera()
      camera.denied = true
      camera.error = status == .restricted ? "Camera access is restricted on this Mac" :
        (status == .notDetermined ? "Allow camera access" : "Camera access is off")
      return
    }
    let feed = PreviewFeed()
    do {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        cameraQueue.async { [recorder] in
          do {
            try recorder.warmUpCamera(deviceID: deviceID)
            recorder.setCameraPreview { pixels in feed.sink.yield(PreviewBuffer(pixels: pixels)) }
            continuation.resume()
          } catch { continuation.resume(throwing: error) }
        }
      }
      guard !Task.isCancelled else { return }
      let timeout = Task {
        try await Task.sleep(for: .seconds(6))
        if !camera.ready { camera.error = "No camera frames received" }
      }
      defer { timeout.cancel() }
      await feed.render(into: camera, camera: true)
    } catch {
      if !Task.isCancelled { camera.error = error.localizedDescription }
    }
  }

  func stopCamera() {
    cameraQueue.async { [recorder] in recorder.stopCameraPreview() }
    camera.image = nil
  }

  func showScreen(_ region: PreviewRegion?) async {
    let isResizingSameAutoFrame: Bool = {
      guard let region, let prev = activeRegion,
            prev.display.id == region.display.id,
            case .autoFrame = prev.source,
            case .autoFrame = region.source,
            screen.image != nil else { return false }
      return true
    }()
    if isResizingSameAutoFrame {
      // Debounce rapid crop changes before touching the active stream or blanking the preview image.
      do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
    }
    preparedDisplay?.close()
    preparedDisplay = nil
    if !isResizingSameAutoFrame || shared == nil || activeRegion?.source != region?.source {
      screen.image = nil
    }
    screen.error = nil
    needsSource = false
    activeRegion = nil
    displayStandby = false
    guard let region else { windows = []; return }
    let granted = preflight()
    access.refresh(granted: granted)
    let route = ScreenAccess.route(granted: granted, declined: access.declined, selection: shared?.target,
      source: region.source, displayID: region.display.id)
    switch route {
    case .choose, .mismatch:
      releaseSelection()
      offerPicker()
      return
    case .picked, .direct: break
    }

    do {
      if !isResizingSameAutoFrame {
        try await Task.sleep(for: .milliseconds(130))
      }
      let config = SCStreamConfiguration()
      let filter: SCContentFilter?
      if let shared, let source = region.source {
        try shared.configure(config, source: source, display: region.display, preview: true,
          pointer: region.pointer, clicks: region.clicks)
        filter = nil
      } else {
        guard route == .direct, preflight() else { offerPicker(); return }
        let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        if region.source == nil || region.source?.isWindow == true { windows = WindowChoice.choices(in: available) }
        guard let source = region.source else {
          screen.error = windows.isEmpty ? "No available windows" : "Choose a window"
          return
        }
        filter = try source.configure(config, content: available, display: region.display,
          preview: true, pointer: region.pointer, clicks: region.clicks)
      }
      config.minimumFrameInterval = CMTime(value: 1, timescale: 15)
      config.queueDepth = 3
      let feed = PreviewFeed()
      let stream: SCStream?
      // Keep the validated filter and stream for the entire display, including
      // the exclusion of Studio before the setup window goes away.
      if let filter, region.source == .entireScreen {
        preparedDisplay = SharedCapture(target: .display(region.display.id), filter: filter, recorder: recorder)
      }
      let activeShared = shared ?? preparedDisplay
      if let filter, preparedDisplay == nil {
        let direct = SCStream(filter: filter, configuration: config, delegate: feed)
        try direct.addStreamOutput(feed, type: .screen, sampleHandlerQueue: DispatchQueue(label: "studio.screen.preview"))
        try Task.checkCancellation()
        try await direct.startCapture()
        stream = direct
      } else if let activeShared {
        stream = nil
        let width = config.width, height = config.height
        try await activeShared.preview(configuration: config) { buffer in
          guard let buffer else { feed.sink.finish(); return }
          guard CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height else { return }
          feed.sink.yield(PreviewBuffer(pixels: buffer))
        }
      } else { offerPicker(); return }
      guard !Task.isCancelled else { try? await stream?.stopCapture(); return }
      activeRegion = region
      let timeout = Task {
        try await Task.sleep(for: .seconds(6))
        if !screen.ready && !displayStandby { screen.error = "No frames received. Check the selected source." }
      }
      defer { timeout.cancel() }
      if shared != nil && region.source == .entireScreen {
        // Confirm delivery, without displaying a recursive image of setup.
        if shared?.hasDeliveredFrame == true {
          screen.error = nil
          displayStandby = true
        }
        for await _ in feed.frames {
          guard !Task.isCancelled else { return }
          shared?.markFrameDelivered()
          if !displayStandby { screen.error = nil; displayStandby = true }
        }
      } else {
        if let activeShared, let cached = activeShared.cachedPreviewImage(matchingWidth: config.width, height: config.height) {
          screen.image = cached
          screen.error = nil
        }
        await feed.render(into: screen) {
          activeShared?.markFrameDelivered()
        }
      }
      try? await stream?.stopCapture()
      if !Task.isCancelled {
        screen.image = nil
        if shared != nil { releaseSelection(); offerPicker() }
        else {
          preparedDisplay?.close()
          preparedDisplay = nil
          screen.error = "Screen preview stopped"
        }
      }
    } catch {
      guard !Task.isCancelled else { return }
      let failure = error as NSError
      let declined = failure.domain == SCStreamErrorDomain && failure.code == SCStreamError.Code.userDeclined.rawValue
      if declined || shared != nil {
        if declined && shared == nil { access.directCaptureDeclined(granted: preflight()) }
        releaseSelection()
        offerPicker()
      } else {
        preparedDisplay?.close()
        preparedDisplay = nil
        screen.error = failure.localizedDescription
      }
    }
  }
}
