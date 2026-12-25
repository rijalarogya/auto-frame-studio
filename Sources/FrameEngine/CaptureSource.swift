import Foundation
import FrameCore
@preconcurrency import ScreenCaptureKit

public struct WindowChoice: Equatable, Identifiable, Sendable {
  public let id: CGWindowID
  public let pid: pid_t
  public let name: String
  public let frame: CGRect

  public init(id: CGWindowID, pid: pid_t, name: String, frame: CGRect) {
    self.id = id
    self.pid = pid
    self.name = name
    self.frame = frame
  }

  public static func choices(in content: SCShareableContent) -> [Self] {
    content.windows.compactMap { window -> Self? in
      guard let app = window.owningApplication, app.processID != ProcessInfo.processInfo.processIdentifier,
        window.windowLayer == 0, window.isOnScreen, window.frame.width >= 64, window.frame.height >= 48 else { return nil }
      let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let label = title.isEmpty || title == app.applicationName ? app.applicationName : app.applicationName + " — " + title
      return Self(id: window.windowID, pid: app.processID, name: label, frame: window.frame)
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
}

/// The preview and the writer must resolve the same source. Never substitute a display
/// for a window that has closed, or interpret a missing crop as a full screen.
public enum CaptureSource: Equatable, Sendable {
  case autoFrame(CGRect)
  case entireScreen
  case window(WindowChoice)

  public var isWindow: Bool {
    if case .window = self { return true }
    return false
  }

  public var captureMode: CaptureMode {
    switch self {
    case .autoFrame: .autoFrame
    case .entireScreen: .entireScreen
    case .window: .window
    }
  }

  public func bounds(on display: DisplayDescriptor) throws -> CGRect {
    switch self {
    case .autoFrame(let rect):
      _ = try Coordinates.pixels(rect, display: display.bounds, scale: display.scale)
      return rect
    case .entireScreen: return display.bounds
    case .window(let choice):
      guard !choice.frame.isEmpty else { throw FrameError.invalidArea }
      return choice.frame
    }
  }

  public func localRect(on display: DisplayDescriptor) throws -> CGRect {
    let rect = try bounds(on: display)
    if case .window = self { return CGRect(origin: .zero, size: rect.size) }
    return try AppKitCoordinateBridge.displayLocalSourceRect(rect, in: display)
  }

  public func configure(_ config: SCStreamConfiguration, content: SCShareableContent,
                        display: DisplayDescriptor, chartID: CGWindowID? = nil,
                        preview: Bool, pointer: Bool, clicks: Bool) throws -> SCContentFilter {
    let filter: SCContentFilter
    let size: CGSize
    if case .window(let choice) = self {
      guard let window = content.windows.first(where: {
        $0.windowID == choice.id && $0.owningApplication?.processID == choice.pid && $0.isOnScreen
      }) else {
        throw ScreenCaptureError.writerCreationFailed("This window is no longer available. Choose another window.")
      }
      filter = SCContentFilter(desktopIndependentWindow: window)
      config.ignoreShadowsSingleWindow = true
      config.scalesToFit = true
      config.preservesAspectRatio = true
      size = window.frame.size
    } else {
      guard let monitor = content.displays.first(where: { $0.displayID == display.id }) else {
        throw ScreenCaptureError.displayNotFound(display.id)
      }
      let pid = ProcessInfo.processInfo.processIdentifier
      let studio = content.applications.filter { $0.processID == pid }
      guard !studio.isEmpty else { throw ScreenCaptureError.writerCreationFailed("Could not exclude the recorder windows.") }
      let chart = content.windows.filter { $0.windowID == chartID && $0.owningApplication?.processID == pid }
      filter = SCContentFilter(display: monitor, excludingApplications: studio, exceptingWindows: chart)
      filter.includeMenuBar = self == .entireScreen
      if self != .entireScreen { config.sourceRect = try localRect(on: display) }
      size = try bounds(on: display).size
    }
    let pixelScale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : display.scale
    try Self.configureOutput(config, size: size, scale: pixelScale,
      preview: preview, pointer: pointer, clicks: clicks)
    return filter
  }

  static func configureOutput(_ config: SCStreamConfiguration, size: CGSize, scale pixelScale: CGFloat,
                              preview: Bool, pointer: Bool, clicks: Bool) throws {
    guard size.width > 0, size.height > 0, pixelScale > 0 else { throw FrameError.invalidArea }
    let longest = max(size.width, size.height)
    // Bound the encoder load on 5K/6K displays, preserving the whole source.
    let scale = preview ? min(1440 / longest, pixelScale) : min(pixelScale, 4096 / longest)
    config.width = max(2, Int((size.width * scale / 2).rounded()) * 2)
    config.height = max(2, Int((size.height * scale / 2).rounded()) * 2)
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.scalesToFit = true
    config.preservesAspectRatio = true
    config.showsCursor = pointer
    config.colorSpaceName = CGColorSpace.sRGB
    // The editor renders the timed highlight before cropping so it follows the content.
    config.showMouseClicks = false
  }
}
