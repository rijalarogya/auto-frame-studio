@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import FrameCore
import FrameEngine
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite("Camera Overlay, Overrides & Composition End-to-End Export")
struct CameraAndCompositionExportTests {

  @Test("Floating camera style, crop, zoom coordination, clip override, and 1:1 gradient composition persist across reopen, preview, and 720x720 MP4 export without mutating source media")
  func fullCameraAndCompositionEndToEndExport() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-CamCompExport-\(UUID().uuidString)", isDirectory: true)
    let pkgURL = tempDir.appendingPathComponent("StyledTake.afstudio", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let (package, initialManifest) = try await SyntheticTakeGenerator.createTake(
      in: pkgURL,
      title: "StyledTake",
      orientation: .horizontal,
      screenFraction: 0.65,
      cameraEnabled: true,
      durationSeconds: 2.4,
      fps: 30,
      flashTimes: []
    )

    // Snapshot original source media bytes to verify strict immutability.
    let screenOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("screen.mov"))
    let cameraOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("camera.mov"))
    let micOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("mic.m4a"))

    var manifest = initialManifest

    // Split timeline at 1.2s into two 1.2s clips.
    var timeline = manifest.loadTimeline()
    try #require(timeline.split(atOutputTime: 1.2) == true)
    let cameraClips = timeline.layers.clips(.camera, in: timeline)
    try #require(cameraClips.count == 2)
    manifest.saveTimeline(timeline)

    // Configure floating camera with rounded rectangle, #C8E94A border (width 8), drop shadow,
    // non-full source crop, and customZoomed coordination to opposite corner.
    let restingBubble = CameraBubble(size: 0.34, x: 0.94, y: 0.94)
    let overlayStyle = CameraOverlayStyle(
      shape: .roundedRectangle,
      cornerRadius: 0.22,
      border: CameraBorderStyle(width: 8, colorHex: "#C8E94A", opacity: 1.0),
      shadow: CameraShadowStyle(radius: 20, opacity: 0.55, offsetY: 8)
    )
    let sourceCrop = CameraSourceCrop(x: 0.20, y: 0.10, width: 0.60, height: 0.80, aspect: .square1x1)
    let zoomCoordination = CameraZoomCoordination(
      mode: .customZoomed,
      zoomedSize: 0.18,
      zoomedX: 0.06,
      zoomedY: 0.94,
      zoomedOpacity: 1.0
    )
    let globalCamera = CameraTransform(
      mirrored: true,
      scale: 1.0,
      panX: 0,
      panY: 0,
      bubble: restingBubble,
      overlayStyle: overlayStyle,
      sourceCrop: sourceCrop,
      zoomCoordination: zoomCoordination
    )
    manifest.cameraTransform = globalCamera

    // Per-segment override on clip 2 [1.2, 2.4] moves camera to top-left corner.
    let clip2Bubble = CameraBubble(size: 0.34, x: 0.06, y: 0.06)
    var clip2Transform = globalCamera
    clip2Transform.bubble = clip2Bubble
    var overrides = CameraOverrideTrack(transitionDuration: 0.18)
    overrides.setOverride(clip2Transform, for: cameraClips[1])
    manifest.saveCameraOverrides(overrides)

    // Click zoom segment on clip 1 around [0.3, 1.0] (peak zoom throughout [0.45, 0.85]).
    let zoomSegment = ZoomSegment(
      startTime: 0.3,
      endTime: 1.0,
      strength: 1.8,
      focusX: 0.70,
      focusY: 0.30,
      easeDuration: 0.15
    )
    manifest.saveZoomSegments([zoomSegment])

    // 1:1 (1080x1080) Composition with bright gradient backdrop, padding, corner radius, and drop shadow.
    let compositionSettings = CompositionSettings(
      aspectPreset: .square1x1,
      background: .gradient(CompositionGradient(startHex: "#E06D3B", endHex: "#2F80ED", angleDegrees: 135)),
      padding: 0.08,
      cornerRadius: 24,
      shadowRadius: 28,
      shadowOpacity: 0.5
    )
    manifest.saveComposition(compositionSettings)
    try package.saveManifest(manifest)

    // Drop in-memory state by reopening fresh ProjectPackage from disk and verifying persisted settings.
    let reopenedPackage = ProjectPackage(rootURL: pkgURL)
    let reopenedManifest = try reopenedPackage.loadManifest()
    #expect(reopenedManifest.cameraTransform == globalCamera)
    #expect(reopenedManifest.loadCameraOverrides() == overrides)
    #expect(reopenedManifest.loadComposition() == compositionSettings)

    let reopenedTimeline = reopenedManifest.loadTimeline()
    let mappedZooms = reopenedTimeline.mappedZoomSegments(from: reopenedManifest.loadZoomSegments())
    let callbacks = FrameEvaluationCallbacks(
      screenZoomAtOutputTime: { t in
        ScreenZoomCrop(normalizedRect: ZoomEvaluator.normalizedViewport(at: t, segments: mappedZooms))
      }
    )

    let engine = ExportEngine()

    // Build preview player item on @MainActor and verify 1080x1080 square renderSize.
    let previewSize = try await previewRenderSize(
      engine: engine,
      package: reopenedPackage,
      manifest: reopenedManifest,
      callbacks: callbacks
    )
    #expect(previewSize == CGSize(width: 1080, height: 1080))

    // Export at 720p -> fittedSize for 1080x1080 must produce 720x720 MP4.
    let exported = try await engine.export(
      package: reopenedPackage,
      manifest: reopenedManifest,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30),
      callbacks: callbacks
    )
    #expect(FileManager.default.fileExists(atPath: exported.outputURL.path))
    #expect(exported.fileSizeBytes > 5_000)

    let asset = AVURLAsset(url: exported.outputURL)
    let videoTrack = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let naturalSize = try await videoTrack.load(.naturalSize)
    #expect(abs(naturalSize.width - 720) < 1)
    #expect(abs(naturalSize.height - 720) < 1)

    // Extract frames: resting clip 1 (0.05s), zoomed clip 1 (0.65s), and clip 2 override (1.80s).
    let restingFrame = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 0.05)
    let zoomedFrame = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 0.65)
    let clip2Frame = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 1.80)

    for frame in [restingFrame, zoomedFrame, clip2Frame] {
      #expect(frame.width == 720 && frame.height == 720)
      // Top-right gradient margin (700, 18) is unobstructed across all 3 frames and clearly non-dark.
      let margin = try pixel(in: frame, x: 700, y: 18)
      let maxChannel = max(margin[0], max(margin[1], margin[2]))
      #expect(maxChannel > 90)
    }

    // Compute exact expected camera overlay regions on the 720x720 exported canvas.
    let exportCanvas = CGSize(width: 720, height: 720)
    let camSrcSize = CGSize(width: 640, height: 480)
    let restingRect = CameraPlacementGeometry.overlayFrame(
      for: restingBubble,
      style: overlayStyle,
      sourceCrop: sourceCrop,
      cameraSourceSize: camSrcSize,
      in: exportCanvas
    )
    let zoomedBubble = CameraBubble(size: 0.18, x: 0.06, y: 0.94)
    let zoomedRect = CameraPlacementGeometry.overlayFrame(
      for: zoomedBubble,
      style: overlayStyle,
      sourceCrop: sourceCrop,
      cameraSourceSize: camSrcSize,
      in: exportCanvas
    )
    let clip2Rect = CameraPlacementGeometry.overlayFrame(
      for: clip2Bubble,
      style: overlayStyle,
      sourceCrop: sourceCrop,
      cameraSourceSize: camSrcSize,
      in: exportCanvas
    )

    // During zoom (0.65s), bottom-right resting camera vacates and bottom-left customZoomed camera appears.
    #expect(try meanAbsRGBDiff(restingFrame, zoomedFrame, in: restingRect) > 15.0)
    #expect(try meanAbsRGBDiff(restingFrame, zoomedFrame, in: zoomedRect) > 15.0)

    // On clip 2 (1.80s), override relocates camera from bottom-right to top-left.
    #expect(try meanAbsRGBDiff(restingFrame, clip2Frame, in: restingRect) > 15.0)
    #expect(try meanAbsRGBDiff(restingFrame, clip2Frame, in: clip2Rect) > 15.0)

    // Verify original media files are byte-for-byte immutable.
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("screen.mov")) == screenOriginal)
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("camera.mov")) == cameraOriginal)
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("mic.m4a")) == micOriginal)
  }

  @Test("CompositionRenderer.importBackgroundImage copies wallpaper into media/background.png and exports cleanly into MP4")
  func localImageBackgroundImportAndExport() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-BgImportExport-\(UUID().uuidString)", isDirectory: true)
    let pkgURL = tempDir.appendingPathComponent("WallpaperTake.afstudio", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let sourceWallpaperURL = tempDir.appendingPathComponent("custom-bg.png")
    try writeSolidPNG(r: 0.92, g: 0.16, b: 0.80, size: 128, to: sourceWallpaperURL) // vivid magenta

    let (package, initialManifest) = try await SyntheticTakeGenerator.createTake(
      in: pkgURL,
      title: "WallpaperTake",
      orientation: .horizontal,
      screenFraction: 0.65,
      cameraEnabled: false,
      durationSeconds: 1.0,
      fps: 30,
      flashTimes: []
    )

    let imported = try CompositionRenderer.importBackgroundImage(from: sourceWallpaperURL, into: package)
    #expect(imported.relativePath == "media/background.png")
    #expect(imported.absolutePath == nil)

    let copiedFile = package.mediaDirectoryURL.appendingPathComponent("background.png")
    #expect(FileManager.default.fileExists(atPath: copiedFile.path))
    #expect(CompositionRenderer.resolveImageURL(for: imported, packageRootURL: package.rootURL) == copiedFile.standardizedFileURL)

    // Remove external source file to prove export reads from package-internal media/background.png.
    try FileManager.default.removeItem(at: sourceWallpaperURL)

    // Invalid non-image files fail cleanly with unreadableImage error.
    let bogusFile = tempDir.appendingPathComponent("not-an-image.png")
    try Data("not png data".utf8).write(to: bogusFile)
    #expect(throws: CompositionRendererError.unreadableImage("not-an-image.png")) {
      _ = try CompositionRenderer.importBackgroundImage(from: bogusFile, into: package)
    }

    var manifest = initialManifest
    let compSettings = CompositionSettings(
      aspectPreset: .square1x1,
      background: .localImage(imported),
      padding: 0.12,
      cornerRadius: 20,
      shadowRadius: 16,
      shadowOpacity: 0.40
    )
    manifest.saveComposition(compSettings)
    try package.saveManifest(manifest)

    let reopenedPackage = ProjectPackage(rootURL: pkgURL)
    let reopenedManifest = try reopenedPackage.loadManifest()
    #expect(reopenedManifest.loadComposition() == compSettings)

    let engine = ExportEngine()
    let exported = try await engine.export(
      package: reopenedPackage,
      manifest: reopenedManifest,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30)
    )
    #expect(FileManager.default.fileExists(atPath: exported.outputURL.path))

    let frame = try await SyntheticScreenRecorder.extractFrame(from: exported.outputURL, at: 0.5)
    #expect(frame.width == 720 && frame.height == 720)

    // Top-left padded margin (20, 20) displays the imported magenta media/background.png wallpaper.
    let margin = try pixel(in: frame, x: 20, y: 20)
    #expect(margin[0] > 180 && margin[1] < 100 && margin[2] > 150)
  }

  // MARK: - Helpers

  @MainActor
  private func previewRenderSize(
    engine: ExportEngine,
    package: ProjectPackage,
    manifest: ProjectManifest,
    callbacks: FrameEvaluationCallbacks
  ) async throws -> CGSize? {
    let item = try await engine.makePreviewPlayerItem(
      package: package,
      manifest: manifest,
      callbacks: callbacks
    )
    return item.videoComposition?.renderSize
  }

  private func pixel(in image: CGImage, x: Int, y: Int) throws -> [UInt8] {
    let crop = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
    return pixelBytes(of: crop)
  }

  private func pixelBytes(of image: CGImage) -> [UInt8] {
    let w = image.width
    let h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(
      data: &data,
      width: w,
      height: h,
      bitsPerComponent: 8,
      bytesPerRow: w * 4,
      space: cs,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return data
  }

  private func meanAbsRGBDiff(_ a: CGImage, _ b: CGImage, in rect: CGRect) throws -> Double {
    let integral = rect.integral.intersection(CGRect(x: 0, y: 0, width: a.width, height: a.height))
    let cropA = try #require(a.cropping(to: integral))
    let cropB = try #require(b.cropping(to: integral))
    let bytesA = pixelBytes(of: cropA)
    let bytesB = pixelBytes(of: cropB)
    try #require(bytesA.count == bytesB.count && !bytesA.isEmpty)

    var sum: Double = 0
    var channelCount = 0
    for i in stride(from: 0, to: bytesA.count, by: 4) {
      sum += abs(Double(bytesA[i]) - Double(bytesB[i]))
      sum += abs(Double(bytesA[i + 1]) - Double(bytesB[i + 1]))
      sum += abs(Double(bytesA[i + 2]) - Double(bytesB[i + 2]))
      channelCount += 3
    }
    return sum / Double(max(1, channelCount))
  }

  private func writeSolidPNG(r: CGFloat, g: CGFloat, b: CGFloat, size: Int, to url: URL) throws {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = try #require(
      CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    )
    let fill = try #require(CGColor(colorSpace: cs, components: [r, g, b, 1.0]))
    ctx.setFillColor(fill)
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    let cgImage = try #require(ctx.makeImage())
    let dest = try #require(
      CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    )
    CGImageDestinationAddImage(dest, cgImage, nil)
    try #require(CGImageDestinationFinalize(dest))
  }
}
