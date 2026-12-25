import CoreGraphics
import Foundation

public struct PauseRange: Codable, Equatable, Sendable {
  public let startSeconds: Double
  public let endSeconds: Double

  public init(startSeconds: Double, endSeconds: Double) {
    self.startSeconds = startSeconds
    self.endSeconds = max(startSeconds, endSeconds)
  }

  public var duration: Double { max(0, endSeconds - startSeconds) }
}

/// Position within the available travel, so resizing keeps a corner anchored.
public struct CameraBubble: Codable, Equatable, Sendable {
  public var size: CGFloat
  public var x: CGFloat
  public var y: CGFloat

  public init(size: CGFloat = 0.28, x: CGFloat = 0.95, y: CGFloat = 0.96) {
    self.size = size
    self.x = x
    self.y = y
  }

  public func frame(in canvas: CGSize) -> CGRect {
    let diameter = min(canvas.width, canvas.height) * min(0.55, max(0.15, size))
    return CGRect(x: (canvas.width - diameter) * min(1, max(0, x)),
                  y: (canvas.height - diameter) * min(1, max(0, y)),
                  width: diameter, height: diameter)
  }

  public func moved(by delta: CGSize, in canvas: CGSize) -> Self {
    let rect = frame(in: canvas)
    return Self(size: size,
      x: min(1, max(0, (rect.minX + delta.width) / max(1, canvas.width - rect.width))),
      y: min(1, max(0, (rect.minY + delta.height) / max(1, canvas.height - rect.height))))
  }
}

public struct CameraTransform: Codable, Equatable, Sendable {
  public var bubble: CameraBubble?
  public var restingLayout: CameraRestingLayout?
  public var savedFloatingBubble: CameraBubble?
  public var mirrored: Bool
  /// Scale multiplier >= 1.0 (1.0 = cover-fill camera pane).
  public var scale: CGFloat
  /// Normalized pan offset in [-0.5, 0.5].
  public var panX: CGFloat
  public var panY: CGFloat
  public var overlayStyle: CameraOverlayStyle
  public var sourceCrop: CameraSourceCrop
  public var zoomCoordination: CameraZoomCoordination

  public init(
    mirrored: Bool = true,
    scale: CGFloat = 1.0,
    panX: CGFloat = 0,
    panY: CGFloat = 0,
    bubble: CameraBubble? = nil,
    overlayStyle: CameraOverlayStyle = .defaultCircle,
    sourceCrop: CameraSourceCrop = .full,
    zoomCoordination: CameraZoomCoordination = .fixed,
    restingLayout: CameraRestingLayout? = nil,
    savedFloatingBubble: CameraBubble? = nil
  ) {
    self.mirrored = mirrored
    self.scale = max(1.0, min(3.0, scale))
    self.panX = max(-0.5, min(0.5, panX))
    self.panY = max(-0.5, min(0.5, panY))
    self.bubble = bubble
    self.restingLayout = restingLayout
    self.savedFloatingBubble = savedFloatingBubble
    self.overlayStyle = overlayStyle
    self.sourceCrop = sourceCrop
    self.zoomCoordination = zoomCoordination
  }

  public var resolvedRestingLayout: CameraRestingLayout {
    restingLayout ?? (bubble != nil ? .floating : .splitScreenFirst)
  }

  private enum CodingKeys: String, CodingKey {
    case bubble, restingLayout, savedFloatingBubble, mirrored, scale, panX, panY, overlayStyle, sourceCrop, zoomCoordination
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let mirrored = try container.decodeIfPresent(Bool.self, forKey: .mirrored) ?? true
    let scale = try container.decodeIfPresent(CGFloat.self, forKey: .scale) ?? 1.0
    let panX = try container.decodeIfPresent(CGFloat.self, forKey: .panX) ?? 0
    let panY = try container.decodeIfPresent(CGFloat.self, forKey: .panY) ?? 0
    let bubble = try container.decodeIfPresent(CameraBubble.self, forKey: .bubble)
    let restingLayout = try container.decodeIfPresent(CameraRestingLayout.self, forKey: .restingLayout)
    let savedFloatingBubble = try container.decodeIfPresent(CameraBubble.self, forKey: .savedFloatingBubble)
    let overlayStyle = try container.decodeIfPresent(CameraOverlayStyle.self, forKey: .overlayStyle) ?? .defaultCircle
    let sourceCrop = try container.decodeIfPresent(CameraSourceCrop.self, forKey: .sourceCrop) ?? .full
    let zoomCoordination = try container.decodeIfPresent(CameraZoomCoordination.self, forKey: .zoomCoordination) ?? .fixed
    self.init(
      mirrored: mirrored,
      scale: scale,
      panX: panX,
      panY: panY,
      bubble: bubble,
      overlayStyle: overlayStyle,
      sourceCrop: sourceCrop,
      zoomCoordination: zoomCoordination,
      restingLayout: restingLayout,
      savedFloatingBubble: savedFloatingBubble
    )
  }
}

public struct AudioMixSettings: Codable, Equatable, Sendable {
  public var micVolume: Float
  public var micMuted: Bool
  public var micNoiseReduction: Bool
  public var micLevelVoice: Bool
  public var systemVolume: Float
  public var systemMuted: Bool
  public var duckSystemDuringSpeech: Bool

  public init(
    micVolume: Float = 1.0,
    micMuted: Bool = false,
    micNoiseReduction: Bool = false,
    micLevelVoice: Bool = false,
    systemVolume: Float = 0.8,
    systemMuted: Bool = false,
    duckSystemDuringSpeech: Bool = false
  ) {
    self.micVolume = max(0, min(2.0, micVolume))
    self.micMuted = micMuted
    self.micNoiseReduction = micNoiseReduction
    self.micLevelVoice = micLevelVoice
    self.systemVolume = max(0, min(2.0, systemVolume))
    self.systemMuted = systemMuted
    self.duckSystemDuringSpeech = duckSystemDuringSpeech
  }
}

public enum AspectOverridePolicy: String, Codable, Equatable, Sendable, CaseIterable {
  case preserveOriginal
  case containWithBackground
  case crop
}

/// Frozen capture configuration recorded at capture start.
/// Changing split or orientation afterward cannot invent uncaptured pixels.
public struct CaptureSnapshot: Codable, Equatable, Sendable {
  public let canvasWidth: CGFloat
  public let canvasHeight: CGFloat
  public let orientation: Orientation
  public let screenFraction: CGFloat
  public let cameraEnabled: Bool
  public let display: DisplayDescriptor
  public let guide: CGRect
  public let sourceRect: CGRect
  public let captureScale: CGFloat
  public let fps: Int
  public let durationSeconds: Double
  public let pauses: [PauseRange]
  public let captureMode: CaptureMode?

  public init(
    canvas: CGSize,
    orientation: Orientation,
    screenFraction: CGFloat,
    cameraEnabled: Bool,
    display: DisplayDescriptor,
    guide: CGRect,
    sourceRect: CGRect,
    captureScale: CGFloat,
    fps: Int = 30,
    durationSeconds: Double,
    pauses: [PauseRange] = [],
    captureMode: CaptureMode? = nil
  ) {
    self.canvasWidth = canvas.width
    self.canvasHeight = canvas.height
    self.orientation = orientation
    self.screenFraction = screenFraction
    self.cameraEnabled = cameraEnabled
    self.display = display
    self.guide = guide
    self.sourceRect = sourceRect
    self.captureScale = captureScale
    self.fps = fps
    self.durationSeconds = durationSeconds
    self.pauses = pauses
    self.captureMode = captureMode
  }

  public var resolvedCaptureMode: CaptureMode {
    if let captureMode { return captureMode }
    if abs(sourceRect.minX) > 1.0 || abs(sourceRect.minY) > 1.0 {
      return .autoFrame
    }
    if abs(guide.minX - display.bounds.minX) <= 1.0
      && abs(guide.minY - display.bounds.minY) <= 1.0
      && abs(guide.width - display.bounds.width) <= 1.0
      && abs(guide.height - display.bounds.height) <= 1.0
    {
      return .entireScreen
    }
    return .window
  }

  public var formatLabel: String {
    if canvasWidth * 9 == canvasHeight * 16 { return "16:9 Landscape" }
    if canvasWidth * 16 == canvasHeight * 9 { return "9:16 Portrait" }
    return "\(Int(canvasWidth)) × \(Int(canvasHeight))"
  }

  public var canvasSize: CGSize { CGSize(width: canvasWidth, height: canvasHeight) }

  public func makeLayout() throws -> FrameLayout {
    try FrameLayout(
      canvas: canvasSize,
      orientation: orientation,
      screenFraction: screenFraction,
      cameraEnabled: cameraEnabled
    )
  }
}

public struct ProjectTracks: Codable, Equatable, Sendable {
  public var screenRelativePath: String?
  public var cameraRelativePath: String?
  public var microphoneRelativePath: String?
  public var systemAudioRelativePath: String?
  public var screenStartOffset: Double
  public var cameraStartOffset: Double
  public var microphoneStartOffset: Double
  public var systemAudioStartOffset: Double

  public init(
    screenRelativePath: String? = "media/screen.mov",
    cameraRelativePath: String? = nil,
    microphoneRelativePath: String? = nil,
    systemAudioRelativePath: String? = nil,
    screenStartOffset: Double = 0,
    cameraStartOffset: Double = 0,
    microphoneStartOffset: Double = 0,
    systemAudioStartOffset: Double = 0
  ) {
    self.screenRelativePath = screenRelativePath
    self.cameraRelativePath = cameraRelativePath
    self.microphoneRelativePath = microphoneRelativePath
    self.systemAudioRelativePath = systemAudioRelativePath
    self.screenStartOffset = screenStartOffset
    self.cameraStartOffset = cameraStartOffset
    self.microphoneStartOffset = microphoneStartOffset
    self.systemAudioStartOffset = systemAudioStartOffset
  }
}

public struct ExportRecord: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public let revision: Int
  public let relativePath: String
  public let presetName: String
  public let createdAt: Date
  public let fileSizeBytes: Int64

  public init(
    id: UUID = UUID(),
    revision: Int,
    relativePath: String,
    presetName: String,
    createdAt: Date = Date(),
    fileSizeBytes: Int64
  ) {
    self.id = id
    self.revision = revision
    self.relativePath = relativePath
    self.presetName = presetName
    self.createdAt = createdAt
    self.fileSizeBytes = fileSizeBytes
  }
}

/// Versioned JSON manifest stored inside an `.afstudio` project package.
public struct ProjectManifest: Codable, Equatable, Sendable, Identifiable {
  public static let currentSchemaVersion = 1

  public let schemaVersion: Int
  public let id: UUID
  public var title: String
  public let createdAt: Date
  public var updatedAt: Date
  public var capture: CaptureSnapshot
  public var tracks: ProjectTracks
  public var cameraTransform: CameraTransform
  public var audioMix: AudioMixSettings
  public var aspectPolicy: AspectOverridePolicy
  public var revision: Int
  public var exports: [ExportRecord]
  /// Optional JSON-encoded extensions populated by M4 (zooms), M5 (timeline), M6 (subtitles)
  /// so manifests remain forward/backward compatible across milestones.
  public var clicksJSON: Data?
  public var highlightClicks: Bool?
  public var pointerPath: [ClickEvent]?
  public var zoomsJSON: Data?
  public var zoomsEnabled: Bool?
  public var timelineJSON: Data?
  public var subtitlesJSON: Data?
  public var compositionJSON: Data?
  public var cameraOverridesJSON: Data?
  public var cursorCaptureJSON: Data?

  public var resolvedZoomsEnabled: Bool { zoomsEnabled ?? true }

  public init(
    id: UUID = UUID(),
    title: String,
    createdAt: Date = Date(),
    updatedAt: Date = Date(),
    capture: CaptureSnapshot,
    tracks: ProjectTracks,
    cameraTransform: CameraTransform = CameraTransform(),
    audioMix: AudioMixSettings = AudioMixSettings(),
    aspectPolicy: AspectOverridePolicy = .preserveOriginal,
    revision: Int = 1,
    exports: [ExportRecord] = [],
    zoomsEnabled: Bool? = nil
  ) {
    self.schemaVersion = Self.currentSchemaVersion
    self.id = id
    self.title = title
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.capture = capture
    self.tracks = tracks
    self.cameraTransform = cameraTransform
    self.audioMix = audioMix
    self.aspectPolicy = aspectPolicy
    self.revision = revision
    self.exports = exports
    self.zoomsEnabled = zoomsEnabled
  }

  public mutating func bumpRevision() {
    revision += 1
    updatedAt = Date()
  }
}

public enum ProjectPackageError: Error, Equatable, Sendable {
  case manifestMissing
  case unsupportedSchemaVersion(Int)
  case fileAlreadyExists(String)
}

/// Manages a local `.afstudio` project bundle with atomic JSON writes, relative asset paths,
/// separate export files, and interrupted-recording recovery detection.
public struct ProjectPackage: Sendable {
  public static let fileExtension = "afstudio"
  public static let manifestFilename = "project.json"
  public static let recordingSentinelFilename = ".recording-in-progress"

  public let rootURL: URL

  public init(rootURL: URL) {
    self.rootURL = rootURL
  }

  public var manifestURL: URL { rootURL.appendingPathComponent(Self.manifestFilename) }
  public var mediaDirectoryURL: URL { rootURL.appendingPathComponent("media", isDirectory: true) }
  public var exportsDirectoryURL: URL { rootURL.appendingPathComponent("exports", isDirectory: true) }
  public var sentinelURL: URL { rootURL.appendingPathComponent(Self.recordingSentinelFilename) }

  public func ensureDirectories() throws {
    let fm = FileManager.default
    try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
    try fm.createDirectory(at: mediaDirectoryURL, withIntermediateDirectories: true)
    try fm.createDirectory(at: exportsDirectoryURL, withIntermediateDirectories: true)
  }

  public func resolveRelative(_ relativePath: String?) -> URL? {
    guard let relativePath, !relativePath.isEmpty else { return nil }
    return rootURL.appendingPathComponent(relativePath)
  }

  public func saveManifest(_ manifest: ProjectManifest) throws {
    try ensureDirectories()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(manifest)
    try data.write(to: manifestURL, options: .atomic)
  }

  public func loadManifest() throws -> ProjectManifest {
    guard FileManager.default.fileExists(atPath: manifestURL.path) else {
      throw ProjectPackageError.manifestMissing
    }
    let data = try Data(contentsOf: manifestURL)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let manifest = try decoder.decode(ProjectManifest.self, from: data)
    guard manifest.schemaVersion <= ProjectManifest.currentSchemaVersion else {
      throw ProjectPackageError.unsupportedSchemaVersion(manifest.schemaVersion)
    }
    return manifest
  }

  public func markRecordingInProgress() throws {
    try ensureDirectories()
    try Data("active".utf8).write(to: sentinelURL, options: .atomic)
  }

  public func clearRecordingInProgress() {
    try? FileManager.default.removeItem(at: sentinelURL)
  }

  public var isInterruptedRecording: Bool {
    FileManager.default.fileExists(atPath: sentinelURL.path)
  }

  /// Generates a non-colliding export file path so existing exports are never silently overwritten.
  public func uniqueExportURL(baseName: String, fileExtension ext: String = "mp4") throws -> URL {
    try ensureDirectories()
    let sanitized = baseName
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: "-")
      .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    let stem = sanitized.isEmpty ? "Export" : sanitized
    let fm = FileManager.default
    var candidate = exportsDirectoryURL.appendingPathComponent("\(stem).\(ext)")
    var suffix = 2
    while fm.fileExists(atPath: candidate.path) {
      candidate = exportsDirectoryURL.appendingPathComponent("\(stem) (\(suffix)).\(ext)")
      suffix += 1
    }
    return candidate
  }

  /// Lists all `.afstudio` project packages in a library directory, newest first.
  public static func listProjects(in libraryURL: URL) -> [ProjectPackage] {
    guard let items = try? FileManager.default.contentsOfDirectory(
      at: libraryURL,
      includingPropertiesForKeys: [.contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else { return [] }
    return items
      .filter { $0.pathExtension == fileExtension }
      .sorted { lhs, rhs in
        let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return d1 > d2
      }
      .map(ProjectPackage.init(rootURL:))
  }
}

extension CameraTransform {
  /// Top-left placement shared by the capture preview, monitor and final compositor.
  public func frame(source: CGSize, pane: CGSize) -> CGRect {
    guard source.width > 0, source.height > 0 else { return .zero }
    let ratio = max(pane.width / source.width, pane.height / source.height) * max(1, scale)
    let w = source.width * ratio, h = source.height * ratio
    return CGRect(x: (pane.width - w) * (0.5 - min(0.5, max(-0.5, panX))),
                  y: (pane.height - h) * (0.5 - min(0.5, max(-0.5, panY))), width: w, height: h)
  }

  public func panned(by movement: CGSize, overflow: CGSize) -> Self {
    Self(
      mirrored: mirrored,
      scale: scale,
      panX: overflow.width > 0.01 ? panX + movement.width / overflow.width : 0,
      panY: overflow.height > 0.01 ? panY + movement.height / overflow.height : 0,
      bubble: bubble,
      overlayStyle: overlayStyle,
      sourceCrop: sourceCrop,
      zoomCoordination: zoomCoordination,
      restingLayout: restingLayout,
      savedFloatingBubble: savedFloatingBubble
    )
  }
}
