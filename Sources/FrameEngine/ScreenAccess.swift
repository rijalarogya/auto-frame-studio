import AVFoundation
import Foundation
import FrameCore
@preconcurrency import ScreenCaptureKit

/// Never enumerate other apps when macOS hasn't granted general screen access.
/// A picker selection is limited to the display or window explicitly shared.
public enum ScreenAccess: Equatable, Sendable {
  case choose, direct, picked, mismatch

  public static func route(granted: Bool, declined: Bool, selection: SharedTarget?,
                           source: CaptureSource?, displayID: CGDirectDisplayID) -> Self {
    if let selection {
      switch (selection, source) {
      case (.display(let id), .autoFrame), (.display(let id), .entireScreen):
        return id == displayID ? .picked : .mismatch
      case (.window(let id, let pid), .window(let window)):
        return id == window.id && pid == window.pid ? .picked : .mismatch
      default: return .mismatch
      }
    }
    return granted && !declined ? .direct : .choose
  }
}

public enum SharedTarget: Equatable, Sendable {
  case display(CGDirectDisplayID)
  case window(CGWindowID, pid_t)
}

/// A single user-authorized stream is retained from the picker through preview,
/// divider changes, countdown and recording. The picker grant never gets replaced
/// with an application-wide SCShareableContent lookup.
@MainActor
public final class SharedCapture {
  public let target: SharedTarget
  private let filter: SCContentFilter
  private let recorder: CaptureSessionController
  private var stream: SCStream?
  private var pending: Task<Void, Error>?
  private var previewCrop: CGRect?
  private var closed = false

  public var isClosed: Bool { closed }
  public private(set) var hasDeliveredFrame = false

  public init(target: SharedTarget, filter: SCContentFilter, recorder: CaptureSessionController) {
    self.target = target
    self.filter = filter
    self.recorder = recorder
  }

  public func markFrameDelivered() {
    hasDeliveredFrame = true
  }

  public func cachedPreviewImage(matchingWidth width: Int, height: Int) -> CGImage? {
    guard let stream else { return nil }
    return recorder.cachedSharedPreviewImage(for: stream, matchingWidth: width, height: height)
  }

  public func configure(_ config: SCStreamConfiguration, source: CaptureSource,
                        display: DisplayDescriptor, preview: Bool, pointer: Bool, clicks: Bool) throws {
    guard !closed, ScreenAccess.route(granted: false, declined: false, selection: target,
      source: source, displayID: display.id) == .picked else {
      throw ScreenCaptureError.writerCreationFailed("Select the source again.")
    }
    if source.isWindow {
      config.ignoreShadowsSingleWindow = true
    } else {
      if source != .entireScreen { config.sourceRect = try source.localRect(on: display) }
    }
    let pixelScale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : display.scale
    try CaptureSource.configureOutput(config, size: source.bounds(on: display).size,
      scale: pixelScale, preview: preview, pointer: pointer, clicks: clicks)
  }

  public func preview(configuration: SCStreamConfiguration, output: @escaping @Sendable (CVPixelBuffer?) -> Void) async throws {
    let previous = pending
    let task = Task { @MainActor in
      _ = await previous?.result
      try Task.checkCancellation()
      guard !self.closed else { throw CancellationError() }
      // Moving a guide keeps the same buffer dimensions. Do not reuse pixels
      // from the previous position for preview or static-source startup.
      if let stream = self.stream, self.previewCrop != configuration.sourceRect {
        self.recorder.clearSharedPreview(stream, dropCachedFrame: true)
        self.hasDeliveredFrame = false
      }
      self.previewCrop = configuration.sourceRect
      if let stream = self.stream {
        try self.recorder.setSharedPreview(stream, output: output, initial: false)
        try await stream.updateConfiguration(configuration)
      } else {
        let stream = SCStream(filter: self.filter, configuration: configuration, delegate: self.recorder)
        try self.recorder.setSharedPreview(stream, output: output, initial: true)
        self.stream = stream
        do { try await stream.startCapture() }
        catch { self.recorder.clearSharedPreview(stream, dropCachedFrame: true); self.stream = nil; throw error }
      }
    }
    pending = task
    do {
      try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    }
  }

  func transfer(configuration: SCStreamConfiguration) async throws -> (SCStream, Bool) {
    _ = await pending?.result
    try Task.checkCancellation()
    guard !closed else { throw CancellationError() }
    closed = true
    if let stream {
      recorder.clearSharedPreview(stream, dropCachedFrame: false)
      self.stream = nil
      return (stream, true)
    }
    return (SCStream(filter: filter, configuration: configuration, delegate: recorder), false)
  }

  public func close() {
    guard !closed else { return }
    closed = true
    Task {
      _ = await pending?.result
      if let stream { recorder.clearSharedPreview(stream, dropCachedFrame: true); try? await stream.stopCapture() }
      stream = nil
    }
  }
}

/// Ask one question at a time, skipping disabled inputs and previous decisions.
public enum CapturePermissions {
  public static func next(camera: Bool, microphone: Bool,
                          video: AVAuthorizationStatus, audio: AVAuthorizationStatus) -> AVMediaType? {
    if camera && video == .notDetermined { return .video }
    if microphone && audio == .notDetermined { return .audio }
    return nil
  }
}

/// A cancelled sharing request can coexist with an ongoing macOS grant.
/// Retry automatically only after a new grant, never on every app activation.
public struct ScreenAccessState {
  public private(set) var granted = false
  public private(set) var declined = false

  public init() {}

  @discardableResult
  public mutating func refresh(granted current: Bool) -> Bool {
    let gained = current && !granted
    granted = current
    if !current { declined = false }
    return gained
  }

  public mutating func directCaptureDeclined(granted: Bool) {
    refresh(granted: granted)
    declined = granted
  }

  public mutating func retry() { declined = false }
}
