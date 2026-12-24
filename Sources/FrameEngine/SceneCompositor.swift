@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation
import FrameCore
import Metal

enum SDRVideo {
  static let properties = [
    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
    AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
  ]
}

/// Normalized focus crop inside the screen pane (all values in 0...1, top-left origin).
public struct ScreenZoomCrop: Equatable, Sendable {
  public let normalizedRect: CGRect

  public static let full = ScreenZoomCrop(normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1))

  public let highlight: CGPoint?
  public let intensity: Double

  public init(normalizedRect: CGRect, highlight: CGPoint? = nil, intensity: Double = 0) {
    self.highlight = highlight
    self.intensity = min(1, max(0, intensity))
    let w = max(0.1, min(1.0, normalizedRect.width))
    let h = max(0.1, min(1.0, normalizedRect.height))
    let x = max(0.0, min(1.0 - w, normalizedRect.minX))
    let y = max(0.0, min(1.0 - h, normalizedRect.minY))
    self.normalizedRect = CGRect(x: x, y: y, width: w, height: h)
  }
}

/// Caption overlay styling & active text evaluated at a single frame time.
public struct SubtitleOverlayFrame: Equatable, Sendable {
  public let text: String
  public let highlightedWord: String?
  public let fontName: String
  public let fontSize: CGFloat
  public let textColorHex: String
  public let highlightColorHex: String
  public let backgroundColorHex: String
  public let backgroundOpacity: Double
  public let textOpacity: Double
  public let showBackground: Bool
  /// Vertical placement as fraction of canvas height from top (e.g., 0.82 = lower third).
  public let verticalPosition: CGFloat

  public init(
    text: String,
    highlightedWord: String? = nil,
    fontName: String = "HelveticaNeue-Bold",
    fontSize: CGFloat = 44,
    textColorHex: String = "#FFFFFF",
    highlightColorHex: String = "#C8E94A",
    backgroundColorHex: String = "#0D0E11",
    backgroundOpacity: Double = 0.78,
    textOpacity: Double = 1,
    showBackground: Bool = true,
    verticalPosition: CGFloat = 0.80
  ) {
    self.text = text
    self.highlightedWord = highlightedWord
    self.fontName = fontName
    self.fontSize = fontSize
    self.textColorHex = textColorHex
    self.highlightColorHex = highlightColorHex
    self.backgroundColorHex = backgroundColorHex
    self.backgroundOpacity = min(1, max(0, backgroundOpacity))
    self.textOpacity = min(1, max(0, textOpacity))
    self.showBackground = showBackground
    self.verticalPosition = max(0.10, min(0.92, verticalPosition))
  }
}

public struct SceneRenderSpec: Equatable, Sendable {
  public let canvasSize: CGSize
  public let soloLayer: MediaLayer?
  public let layout: FrameLayout
  public let cameraTransform: CameraTransform
  public let screenZoom: ScreenZoomCrop
  public let aspectPolicy: AspectOverridePolicy
  public let subtitle: SubtitleOverlayFrame?

  public init(
    canvasSize: CGSize,
    layout: FrameLayout,
    soloLayer: MediaLayer? = nil,
    cameraTransform: CameraTransform = CameraTransform(),
    screenZoom: ScreenZoomCrop = .full,
    aspectPolicy: AspectOverridePolicy = .preserveOriginal,
    subtitle: SubtitleOverlayFrame? = nil
  ) {
    self.canvasSize = canvasSize
    self.soloLayer = soloLayer
    self.layout = layout
    self.cameraTransform = cameraTransform
    self.screenZoom = screenZoom
    self.aspectPolicy = aspectPolicy
    self.subtitle = subtitle
  }

  /// Reuse the timed screen, zoom and layer visibility while moving the camera.
  public func reframed(_ transform: CameraTransform) -> Self {
    let panes = transform.bubble.map { layout.movingBubble($0, in: canvasSize) } ?? layout
    return Self(canvasSize: canvasSize, layout: panes, soloLayer: soloLayer,
                cameraTransform: transform, screenZoom: screenZoom,
                aspectPolicy: aspectPolicy, subtitle: subtitle)
  }
}

/// Shared Metal-backed Core Image compositor used across live preview, review playback, and export.
/// Reuses one `CIContext` and renders into pooled `CVPixelBuffer`s without CPU copies.
public final class SceneCompositor: @unchecked Sendable {
  public let ciContext: CIContext
  private let colorSpace: CGColorSpace

  public init(metalDevice: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    self.colorSpace = cs
    let options: [CIContextOption: Any] = [
      .workingColorSpace: cs,
      .outputColorSpace: cs,
      .cacheIntermediates: false,
    ]
    if let device = metalDevice {
      self.ciContext = CIContext(mtlDevice: device, options: options)
    } else {
      self.ciContext = CIContext(options: options)
    }
  }

  /// Composes screen (with bounded zoom), camera (independently framed/mirrored), and optional captions.
  /// Output `CIImage` has extent `(0, 0, canvasSize.width, canvasSize.height)` in Core Image bottom-left coords.
  public func compose(
    screenBuffer: CVPixelBuffer?,
    cameraBuffer: CVPixelBuffer?,
    spec: SceneRenderSpec
  ) -> CIImage {
    let screenImage = screenBuffer.map { CIImage(cvPixelBuffer: $0) }
    let cameraImage = cameraBuffer.map { CIImage(cvPixelBuffer: $0) }
    return compose(screenImage: screenImage, cameraImage: cameraImage, spec: spec)
  }

  public func compose(
    screenImage: CIImage?,
    cameraImage: CIImage?,
    spec: SceneRenderSpec
  ) -> CIImage {
    let canvasExtent = CGRect(origin: .zero, size: spec.canvasSize)
    var canvas = CIImage(color: CIColor(red: 0.067, green: 0.071, blue: 0.082, alpha: 1.0))
      .cropped(to: canvasExtent)

    // 1. Render screen inside layout.screen (converted from top-left FrameLayout to CoreImage bottom-left).
    if spec.soloLayer != .camera, let screen = screenImage, screen.extent.width > 0, screen.extent.height > 0 {
      let targetRect = spec.soloLayer == .screen ? canvasExtent : ciRect(fromTopLeft: spec.layout.screen, canvasHeight: spec.canvasSize.height)
      var source = screen
      if let hit = spec.screenZoom.highlight, spec.screenZoom.intensity > 0 {
        let bounds = screen.extent
        let center = CIVector(x: bounds.minX + hit.x * bounds.width, y: bounds.maxY - hit.y * bounds.height)
        let radius = max(10, min(bounds.width, bounds.height) * 0.036)
        if let glow = CIFilter(name: "CIRadialGradient", parameters: [
          "inputCenter": center, "inputRadius0": radius * 0.28, "inputRadius1": radius,
          "inputColor0": CIColor(red: 0.78, green: 0.92, blue: 0.25, alpha: 0.46 * spec.screenZoom.intensity),
          "inputColor1": CIColor.clear
        ])?.outputImage {
          source = glow.cropped(to: bounds).composited(over: screen)
        }
      }
      let zoomed = applyNormalizedZoom(spec.screenZoom.normalizedRect, to: source)
      let fitted = placeImage(zoomed, into: targetRect, mode: spec.soloLayer == .screen || spec.aspectPolicy == .containWithBackground ? .contain : (spec.aspectPolicy == .crop ? .cover : .fillExact))
      canvas = fitted.composited(over: canvas)
    }

    // 2. Render camera independently inside layout.camera (never affected by screen zoom).
    if spec.soloLayer != .screen, let camPane = spec.layout.camera,
      let camera = cameraImage,
      camera.extent.width > 0,
      camera.extent.height > 0
    {
      let targetRect = spec.soloLayer == .camera ? canvasExtent : ciRect(fromTopLeft: camPane, canvasHeight: spec.canvasSize.height)
      let framed = placeCameraImage(camera, into: targetRect, transform: spec.cameraTransform)
      if spec.cameraTransform.bubble != nil && spec.soloLayer == nil {
        let radius = targetRect.width / 2
        let mask = CIFilter(name: "CIRadialGradient", parameters: [
          "inputCenter": CIVector(x: targetRect.midX, y: targetRect.midY),
          "inputRadius0": max(0, radius - 1), "inputRadius1": radius,
          "inputColor0": CIColor.white, "inputColor1": CIColor.black
        ])!.outputImage!.cropped(to: canvasExtent)
        canvas = framed.applyingFilter("CIBlendWithMask", parameters: [
          kCIInputBackgroundImageKey: canvas, kCIInputMaskImageKey: mask
        ]).cropped(to: canvasExtent)
      } else {
        canvas = framed.composited(over: canvas)
      }
    }

    // 3. Burn in captions on top of composed frame if active.
    if let subtitle = spec.subtitle, !subtitle.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      if let captionCG = Self.renderSubtitleOverlay(subtitle, canvasSize: spec.canvasSize) {
        let captionCI = CIImage(cgImage: captionCG)
        canvas = captionCI.composited(over: canvas)
      }
    }

    return canvas.cropped(to: canvasExtent)
  }

  /// Renders the composed scene directly into a destination `CVPixelBuffer` on the GPU.
  public func render(
    screenBuffer: CVPixelBuffer?,
    cameraBuffer: CVPixelBuffer?,
    spec: SceneRenderSpec,
    into destination: CVPixelBuffer
  ) {
    let composed = compose(screenBuffer: screenBuffer, cameraBuffer: cameraBuffer, spec: spec)
    ciContext.render(
      composed,
      to: destination,
      bounds: CGRect(origin: .zero, size: spec.canvasSize),
      colorSpace: colorSpace
    )
  }

  /// Renders a `CGImage` for inspection, thumbnails, or preview snapshots.
  public func renderCGImage(
    screenImage: CIImage?,
    cameraImage: CIImage?,
    spec: SceneRenderSpec
  ) -> CGImage? {
    let composed = compose(screenImage: screenImage, cameraImage: cameraImage, spec: spec)
    return ciContext.createCGImage(composed, from: CGRect(origin: .zero, size: spec.canvasSize))
  }

  // MARK: - Private Geometry Helpers

  private func ciRect(fromTopLeft topLeft: CGRect, canvasHeight: CGFloat) -> CGRect {
    CGRect(
      x: topLeft.origin.x,
      y: canvasHeight - (topLeft.origin.y + topLeft.size.height),
      width: topLeft.size.width,
      height: topLeft.size.height
    )
  }

  /// Crops `image` using a top-left normalized rect `(x, y, w, h)` in `0...1`.
  private func applyNormalizedZoom(_ norm: CGRect, to image: CIImage) -> CIImage {
    let ext = image.extent
    guard norm.width < 0.9999 || norm.height < 0.9999 || norm.minX > 0.0001 || norm.minY > 0.0001 else {
      return image
    }
    let cropW = ext.width * norm.width
    let cropH = ext.height * norm.height
    let cropX = ext.minX + ext.width * norm.minX
    // Convert top-left norm.minY to CoreImage bottom-left Y.
    let cropY = ext.minY + ext.height * (1.0 - norm.minY - norm.height)
    let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
    return image.cropped(to: cropRect)
  }

  private enum FitMode { case fillExact, contain, cover }

  private func placeImage(_ image: CIImage, into target: CGRect, mode: FitMode) -> CIImage {
    let ext = image.extent
    let translated = image.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
    let sx: CGFloat
    let sy: CGFloat
    switch mode {
    case .fillExact:
      // Uniform cover or exact fit — for Auto Frame, source aspect == target aspect so sx ≈ sy.
      sx = target.width / ext.width
      sy = target.height / ext.height
    case .contain, .cover:
      let s = mode == .cover ? max(target.width / ext.width, target.height / ext.height) : min(target.width / ext.width, target.height / ext.height)
      sx = s
      sy = s
    }
    let scaledW = ext.width * sx
    let scaledH = ext.height * sy
    let offsetX = target.minX + (target.width - scaledW) / 2
    let offsetY = target.minY + (target.height - scaledH) / 2
    let transform = CGAffineTransform(scaleX: sx, y: sy)
      .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
    return translated.transformed(by: transform).cropped(to: target)
  }

  private func placeCameraImage(_ image: CIImage, into target: CGRect, transform cam: CameraTransform) -> CIImage {
    let ext = image.extent
    var working = image.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
    if cam.mirrored {
      working = working.transformed(
        by: CGAffineTransform(scaleX: -1, y: 1).concatenating(CGAffineTransform(translationX: ext.width, y: 0))
      )
    }
    let frame = cam.frame(source: ext.size, pane: target.size)
    let coverScale = frame.width / ext.width
    let offsetX = target.minX + frame.minX
    let offsetY = target.maxY - frame.maxY

    let xform = CGAffineTransform(scaleX: coverScale, y: coverScale)
      .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
    return working.transformed(by: xform).cropped(to: target)
  }

  /// Render the same Core Text artwork as export, centered in a small transparent strip.
  /// The editor positions the strip independently of the video and text rasterization.
  public static func captionStrip(_ subtitle: SubtitleOverlayFrame, canvasSize: CGSize) -> CGImage? {
    renderSubtitleOverlay(subtitle, canvasSize: canvasSize, strip: true)
  }

  private static func renderSubtitleOverlay(_ subtitle: SubtitleOverlayFrame, canvasSize: CGSize,
                                            strip: Bool = false) -> CGImage? {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let unit = min(canvasSize.width, canvasSize.height) / 1080
    let w = max(1, Int(canvasSize.width.rounded()))
    let height = strip ? min(canvasSize.height, ceil((subtitle.fontSize * 3 + 64) * unit)) : canvasSize.height
    let h = max(1, Int(height.rounded()))
    guard let ctx = CGContext(
      data: nil,
      width: w,
      height: h,
      bitsPerComponent: 8,
      bytesPerRow: w * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))

    let font = CTFontCreateWithName(subtitle.fontName as CFString, subtitle.fontSize * unit, nil)
    let baseColor = parseHexColor(subtitle.textColorHex) ?? CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!
    let hiColor = parseHexColor(subtitle.highlightColorHex) ?? CGColor(colorSpace: colorSpace, components: [0.784, 0.914, 0.290, 1])!

    let attr = NSMutableAttributedString(
      string: subtitle.text,
      attributes: [
        kCTFontAttributeName as NSAttributedString.Key: font,
        kCTForegroundColorAttributeName as NSAttributedString.Key: baseColor,
      ]
    )
    if let hi = subtitle.highlightedWord, !hi.isEmpty,
      let range = subtitle.text.range(of: hi, options: .caseInsensitive)
    {
      let nsRange = NSRange(range, in: subtitle.text)
      attr.addAttribute(kCTForegroundColorAttributeName as NSAttributedString.Key, value: hiColor, range: nsRange)
    }

    var line = CTLineCreateWithAttributedString(attr)
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    let safe = CGFloat(w) * 0.90 - 48 * unit
    if width > safe {
      let smaller = CTFontCreateCopyWithAttributes(font, max(1, subtitle.fontSize * unit * safe / width), nil, nil)
      attr.addAttribute(kCTFontAttributeName as NSAttributedString.Key, value: smaller, range: NSRange(location: 0, length: attr.length))
      line = CTLineCreateWithAttributedString(attr)
    }
    let lineBounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    let padX: CGFloat = 24 * unit
    let padY: CGFloat = 14 * unit
    let pillW = min(CGFloat(w) * 0.92, lineBounds.width + padX * 2)
    let pillH = lineBounds.height + padY * 2
    let pillX = (CGFloat(w) - pillW) / 2
    // CoreGraphics bitmap context has bottom-left origin; verticalPosition is fraction from top.
    let pillCenterY = CGFloat(h) * (strip ? 0.5 : 1.0 - subtitle.verticalPosition)
    let pillRect = CGRect(x: pillX, y: pillCenterY - pillH / 2, width: pillW, height: pillH)

    if subtitle.showBackground {
      ctx.setFillColor((parseHexColor(subtitle.backgroundColorHex) ?? CGColor(gray: 0, alpha: 1)).copy(alpha: subtitle.backgroundOpacity)!)
      let path = CGPath(roundedRect: pillRect, cornerWidth: 14 * unit, cornerHeight: 14 * unit, transform: nil)
      ctx.addPath(path)
      ctx.fillPath()
    }

    ctx.textMatrix = .identity
    let textX = pillRect.midX - lineBounds.width / 2 - lineBounds.origin.x
    let textY = pillRect.midY - lineBounds.height / 2 - lineBounds.origin.y
    ctx.textPosition = CGPoint(x: textX, y: textY)
    ctx.setAlpha(subtitle.textOpacity)
    CTLineDraw(line, ctx)

    return ctx.makeImage()
  }

  private static func parseHexColor(_ hex: String) -> CGColor? {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
    let r = CGFloat((value >> 16) & 0xFF) / 255.0
    let g = CGFloat((value >> 8) & 0xFF) / 255.0
    let b = CGFloat(value & 0xFF) / 255.0
    return CGColor(colorSpace: colorSpace, components: [r, g, b, 1.0])
  }
}

/// Custom `AVVideoCompositionInstruction` carrying the frame evaluation closure into `AVVideoCompositing`
/// so `AVPlayer` review playback and `AVAssetExportSession` share the exact same `SceneCompositor`.
public final class AutoFrameCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
  public let timeRange: CMTimeRange
  public let enablePostProcessing: Bool = false
  public let containsTweening: Bool = true
  public let requiredSourceTrackIDs: [NSValue]?
  public let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

  public let screenTrackID: CMPersistentTrackID?
  public let cameraTrackID: CMPersistentTrackID?
  public let specProvider: @Sendable (Double) -> SceneRenderSpec

  public init(
    timeRange: CMTimeRange,
    screenTrackID: CMPersistentTrackID?,
    cameraTrackID: CMPersistentTrackID?,
    specProvider: @escaping @Sendable (Double) -> SceneRenderSpec
  ) {
    self.timeRange = timeRange
    self.screenTrackID = screenTrackID
    self.cameraTrackID = cameraTrackID
    self.specProvider = specProvider
    var ids: [NSValue] = []
    if let s = screenTrackID { ids.append(NSNumber(value: s)) }
    if let c = cameraTrackID { ids.append(NSNumber(value: c)) }
    self.requiredSourceTrackIDs = ids
  }
}

/// `AVVideoCompositing` implementation backed by `SceneCompositor` for real-time review playback & export.
public final class AutoFrameVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
  private let renderQueue = DispatchQueue(label: "com.autoframestudio.videocompositor", qos: .userInteractive)
  private let compositor = SceneCompositor()

  public var sourcePixelBufferAttributes: [String: any Sendable]? {
    [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
  }

  public var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
  }

  public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

  public func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
    renderQueue.async { [compositor] in
      guard let instruction = asyncVideoCompositionRequest.videoCompositionInstruction as? AutoFrameCompositionInstruction,
        let outputBuffer = asyncVideoCompositionRequest.renderContext.newPixelBuffer()
      else {
        asyncVideoCompositionRequest.finish(with: NSError(domain: "AutoFrameVideoCompositor", code: -1))
        return
      }
      let timeSeconds = CMTimeGetSeconds(asyncVideoCompositionRequest.compositionTime)
      let screenBuf = instruction.screenTrackID.flatMap { asyncVideoCompositionRequest.sourceFrame(byTrackID: $0) }
      let cameraBuf = instruction.cameraTrackID.flatMap { asyncVideoCompositionRequest.sourceFrame(byTrackID: $0) }
      let spec = instruction.specProvider(timeSeconds)
      compositor.render(screenBuffer: screenBuf, cameraBuffer: cameraBuf, spec: spec, into: outputBuffer)
      asyncVideoCompositionRequest.finish(withComposedVideoFrame: outputBuffer)
    }
  }
}
