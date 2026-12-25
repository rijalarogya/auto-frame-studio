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
  public let composition: CompositionSettings
  public let cameraOpacity: Double
  public let packageRootURL: URL?
  public let zoomState: ZoomFrameState
  public let zoomsEnabled: Bool
  public let previewZoomTarget: Bool

  public init(
    canvasSize: CGSize,
    layout: FrameLayout,
    soloLayer: MediaLayer? = nil,
    cameraTransform: CameraTransform = CameraTransform(),
    screenZoom: ScreenZoomCrop = .full,
    aspectPolicy: AspectOverridePolicy = .preserveOriginal,
    subtitle: SubtitleOverlayFrame? = nil,
    composition: CompositionSettings = .default,
    cameraOpacity: Double = 1.0,
    packageRootURL: URL? = nil,
    zoomState: ZoomFrameState = .resting,
    zoomsEnabled: Bool = true,
    previewZoomTarget: Bool = false
  ) {
    self.canvasSize = canvasSize
    self.soloLayer = soloLayer
    self.layout = layout
    self.cameraTransform = cameraTransform
    self.screenZoom = screenZoom
    self.aspectPolicy = aspectPolicy
    self.subtitle = subtitle
    self.composition = composition
    self.cameraOpacity = min(1.0, max(0.0, cameraOpacity.isFinite ? cameraOpacity : 1.0))
    self.packageRootURL = packageRootURL
    self.zoomState = zoomState
    self.zoomsEnabled = zoomsEnabled
    self.previewZoomTarget = previewZoomTarget
  }

  /// Reuse the timed screen, zoom and layer visibility while moving the camera.
  public func reframed(_ transform: CameraTransform) -> Self {
    let panes = transform.bubble.map { layout.movingBubble($0, in: canvasSize) } ?? layout
    return Self(
      canvasSize: canvasSize,
      layout: panes,
      soloLayer: soloLayer,
      cameraTransform: transform,
      screenZoom: screenZoom,
      aspectPolicy: aspectPolicy,
      subtitle: subtitle,
      composition: composition,
      cameraOpacity: cameraOpacity,
      packageRootURL: packageRootURL,
      zoomState: zoomState,
      zoomsEnabled: zoomsEnabled,
      previewZoomTarget: previewZoomTarget
    )
  }

  /// Updates visual layout, camera, composition, opacity, zoom state, and asset root without rebuilding timed source ranges.
  public func updatingVisuals(
    layout: FrameLayout,
    cameraTransform: CameraTransform,
    composition: CompositionSettings,
    aspectPolicy: AspectOverridePolicy? = nil,
    cameraOpacity: Double = 1.0,
    packageRootURL: URL? = nil,
    zoomState: ZoomFrameState? = nil,
    zoomsEnabled: Bool? = nil,
    previewZoomTarget: Bool? = nil
  ) -> Self {
    Self(
      canvasSize: canvasSize,
      layout: layout,
      soloLayer: soloLayer,
      cameraTransform: cameraTransform,
      screenZoom: screenZoom,
      aspectPolicy: aspectPolicy ?? self.aspectPolicy,
      subtitle: subtitle,
      composition: composition,
      cameraOpacity: cameraOpacity,
      packageRootURL: packageRootURL ?? self.packageRootURL,
      zoomState: zoomState ?? self.zoomState,
      zoomsEnabled: zoomsEnabled ?? self.zoomsEnabled,
      previewZoomTarget: previewZoomTarget ?? self.previewZoomTarget
    )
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
    var canvas = CompositionRenderer.renderBackground(
      settings: spec.composition,
      canvasSize: spec.canvasSize,
      packageRootURL: spec.packageRootURL
    )

    let hasScreen = spec.soloLayer != .camera
      && (screenImage?.extent.width ?? 0) > 0
      && (screenImage?.extent.height ?? 0) > 0
    let hasCameraImage = (cameraImage?.extent.width ?? 0) > 0
      && (cameraImage?.extent.height ?? 0) > 0
    let hasCamera = spec.soloLayer != .screen
      && spec.layout.camera != nil
      && hasCameraImage
    let hasCameraV2 = spec.soloLayer != .screen
      && hasCameraImage
      && (spec.layout.camera != nil || spec.soloLayer == .camera)
    let isSplit = spec.cameraTransform.bubble == nil && spec.layout.camera != nil && spec.soloLayer == nil

    let effectiveZoomRect = spec.zoomsEnabled
      ? spec.screenZoom.normalizedRect
      : CGRect(x: 0, y: 0, width: 1, height: 1)
    let effectiveZoomState: ZoomFrameState = spec.zoomsEnabled ? spec.zoomState : .resting

    func prepareZoomedScreen(_ screen: CIImage) -> CIImage {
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
      return applyNormalizedZoom(effectiveZoomRect, to: source)
    }

    if spec.composition.isBalancedV2 {
      let stageTopLeft = spec.composition.stageRect(in: spec.canvasSize)
      let zoomedScreen = hasScreen ? screenImage.map(prepareZoomedScreen) : nil
      let screenSourceSize: CGSize
      if let s = zoomedScreen, s.extent.width > 0, s.extent.height > 0 {
        screenSourceSize = s.extent.size
      } else if let s = screenImage, s.extent.width > 0, s.extent.height > 0 {
        screenSourceSize = s.extent.size
      } else {
        screenSourceSize = spec.canvasSize
      }
      let cameraSourceSize: CGSize
      if let c = cameraImage, c.extent.width > 0, c.extent.height > 0 {
        cameraSourceSize = c.extent.size
      } else {
        cameraSourceSize = CGSize(width: 1280, height: 720)
      }

      let stage = StageLayoutSolver.solve(
        canvasSize: spec.canvasSize,
        stageRect: stageTopLeft,
        screenSourceSize: screenSourceSize,
        cameraSourceSize: cameraSourceSize,
        camera: spec.cameraTransform,
        cameraEnabled: hasCameraV2,
        screenHidden: spec.soloLayer == .camera,
        composition: spec.composition,
        zoomState: effectiveZoomState,
        zoomsEnabled: spec.zoomsEnabled,
        previewZoomTarget: spec.previewZoomTarget
      )

      let shadowRadiusRef: CGFloat = spec.composition.background.isHidden ? 0 : spec.composition.shadowRadius
      let shadowOpacity: Double = spec.composition.background.isHidden ? 0 : spec.composition.shadowOpacity
      let screenFitMode: FitMode = spec.aspectPolicy == .crop ? .cover : .fillExact

      if !stage.cameraIsFloating {
        var items: [CompositionRenderer.FramedLayerItem] = []
        var splitCameraBorder: (rectCI: CGRect, shape: CameraShape, cornerRadiusPx: CGFloat, opacity: Double)?

        if hasScreen, let zoomed = zoomedScreen, stage.screenOpacity > 0.001 {
          let screenCI = ciRect(fromTopLeft: stage.screenRect, canvasHeight: spec.canvasSize.height)
          let placedScreen = placeImage(zoomed, into: screenCI, mode: screenFitMode)
          let screenShape: CameraShape = stage.screenCornerRadius > 0.01 ? .roundedRectangle : .rectangle
          items.append(
            CompositionRenderer.FramedLayerItem(
              image: placedScreen,
              frameRectCI: screenCI,
              cornerRadiusPx: stage.screenCornerRadius,
              shape: screenShape,
              opacity: stage.screenOpacity
            )
          )
        }

        let effectiveCameraOpacity = stage.cameraOpacity * spec.cameraOpacity
        if hasCameraV2, let camRectTopLeft = stage.cameraRect, let camera = cameraImage, effectiveCameraOpacity > 0.001 {
          let rawCamCI = ciRect(fromTopLeft: camRectTopLeft, canvasHeight: spec.canvasSize.height)
          let minCamDim = min(rawCamCI.width, rawCamCI.height)
          let effectiveCamShape: CameraShape =
            (stage.cameraShape == .circle && stage.cameraCornerRadius < minCamDim * 0.5 - 1.0)
            ? .roundedRectangle
            : stage.cameraShape
          let camCI: CGRect
          if effectiveCamShape == .circle {
            camCI = CGRect(
              x: rawCamCI.midX - minCamDim * 0.5,
              y: rawCamCI.midY - minCamDim * 0.5,
              width: minCamDim,
              height: minCamDim
            )
          } else {
            camCI = rawCamCI
          }
          let framedCamera = CameraRenderer.renderSplitCamera(camera, into: camCI, transform: spec.cameraTransform)
          items.append(
            CompositionRenderer.FramedLayerItem(
              image: framedCamera,
              frameRectCI: camCI,
              cornerRadiusPx: stage.cameraCornerRadius,
              shape: effectiveCamShape,
              opacity: effectiveCameraOpacity
            )
          )
          splitCameraBorder = (camCI, effectiveCamShape, stage.cameraCornerRadius, effectiveCameraOpacity)
        }

        canvas = CompositionRenderer.compositeFramedLayers(
          items,
          over: canvas,
          canvasExtent: canvasExtent,
          shadowRadiusRefPx: shadowRadiusRef,
          shadowOpacity: shadowOpacity
        )

        if let borderInfo = splitCameraBorder, spec.cameraTransform.overlayStyle.border.isVisible {
          let unit = min(spec.canvasSize.width, spec.canvasSize.height) / 1080.0
          if let borderCI = CameraRenderer.renderBorderStroke(
            for: borderInfo.rectCI,
            shape: borderInfo.shape,
            cornerRadiusPx: borderInfo.cornerRadiusPx,
            border: spec.cameraTransform.overlayStyle.border,
            unit: unit,
            opacityScale: borderInfo.opacity
          ) {
            canvas = borderCI.cropped(to: canvasExtent).composited(over: canvas)
          }
        }
      } else {
        if hasScreen, let zoomed = zoomedScreen, stage.screenOpacity > 0.001 {
          let screenCI = ciRect(fromTopLeft: stage.screenRect, canvasHeight: spec.canvasSize.height)
          let placedScreen = placeImage(zoomed, into: screenCI, mode: screenFitMode)
          let screenShape: CameraShape = stage.screenCornerRadius > 0.01 ? .roundedRectangle : .rectangle
          canvas = CompositionRenderer.compositeFramedLayers(
            [
              CompositionRenderer.FramedLayerItem(
                image: placedScreen,
                frameRectCI: screenCI,
                cornerRadiusPx: stage.screenCornerRadius,
                shape: screenShape,
                opacity: stage.screenOpacity
              )
            ],
            over: canvas,
            canvasExtent: canvasExtent,
            shadowRadiusRefPx: shadowRadiusRef,
            shadowOpacity: shadowOpacity
          )
        }

        let effectiveCameraOpacity = stage.cameraOpacity * spec.cameraOpacity
        if hasCameraV2, let camRectTopLeft = stage.cameraRect, let camera = cameraImage, effectiveCameraOpacity > 0.001 {
          let rawCamCI = ciRect(fromTopLeft: camRectTopLeft, canvasHeight: spec.canvasSize.height)
          let minCamDim = min(rawCamCI.width, rawCamCI.height)
          let effectiveCamShape: CameraShape =
            (stage.cameraShape == .circle && stage.cameraCornerRadius < minCamDim * 0.5 - 1.0)
            ? .roundedRectangle
            : stage.cameraShape
          let camCI: CGRect
          if effectiveCamShape == .circle {
            camCI = CGRect(
              x: rawCamCI.midX - minCamDim * 0.5,
              y: rawCamCI.midY - minCamDim * 0.5,
              width: minCamDim,
              height: minCamDim
            )
          } else {
            camCI = rawCamCI
          }
          canvas = CameraRenderer.renderFloatingCamera(
            camera,
            over: canvas,
            targetRectCI: camCI,
            canvasExtent: canvasExtent,
            transform: spec.cameraTransform,
            opacity: effectiveCameraOpacity,
            automaticShadowOverBackdrop: !spec.composition.background.isHidden,
            overrideShape: effectiveCamShape,
            overrideCornerRadiusPx: stage.cameraCornerRadius
          )
        }
      }
    } else if isSplit {
      let hasStageChrome = spec.composition.padding > 0.0001
        || spec.composition.cornerRadius > 0.01
        || (spec.composition.shadowRadius > 0.01 && spec.composition.shadowOpacity > 0.001)

      if !hasStageChrome {
        // Legacy pixel-identical split path.
        if hasScreen, let screen = screenImage {
          let targetRect = ciRect(fromTopLeft: spec.layout.screen, canvasHeight: spec.canvasSize.height)
          let zoomed = prepareZoomedScreen(screen)
          let mode: FitMode = spec.aspectPolicy == .containWithBackground ? .contain : (spec.aspectPolicy == .crop ? .cover : .fillExact)
          let fitted = placeImage(zoomed, into: targetRect, mode: mode)
          canvas = fitted.composited(over: canvas)
        }
        if hasCamera, let camPane = spec.layout.camera, let camera = cameraImage {
          let targetRect = ciRect(fromTopLeft: camPane, canvasHeight: spec.canvasSize.height)
          let framed = CameraRenderer.renderSplitCamera(camera, into: targetRect, transform: spec.cameraTransform)
          canvas = framed.composited(over: canvas)
        }
      } else {
        let stageTopLeft = spec.composition.stageRect(in: spec.canvasSize)
        let isHorizontal = abs(spec.layout.screen.height - spec.canvasSize.height) < 1.5
          && spec.layout.screen.width < spec.canvasSize.width - 1
        let fraction = isHorizontal
          ? (spec.layout.screen.width / max(1, spec.canvasSize.width))
          : (spec.layout.screen.height / max(1, spec.canvasSize.height))
        let panes = FrameLayout.splitPanes(
          in: stageTopLeft,
          orientation: isHorizontal ? .horizontal : .vertical,
          screenFraction: fraction
        )
        let stageCI = ciRect(fromTopLeft: stageTopLeft, canvasHeight: spec.canvasSize.height)
        var stageLayer = CIImage(color: CIColor(red: 0.067, green: 0.071, blue: 0.082, alpha: 1.0))
          .cropped(to: stageCI)

        if hasScreen, let screen = screenImage {
          let screenRectCI = ciRect(fromTopLeft: panes.screen, canvasHeight: spec.canvasSize.height)
          let zoomed = prepareZoomedScreen(screen)
          let mode: FitMode = spec.aspectPolicy == .containWithBackground ? .contain : (spec.aspectPolicy == .crop ? .cover : .fillExact)
          let fitted = placeImage(zoomed, into: screenRectCI, mode: mode)
          stageLayer = fitted.composited(over: stageLayer).cropped(to: stageCI)
        }
        if hasCamera, let camera = cameraImage {
          let camRectCI = ciRect(fromTopLeft: panes.camera, canvasHeight: spec.canvasSize.height)
          let framed = CameraRenderer.renderSplitCamera(camera, into: camRectCI, transform: spec.cameraTransform)
          stageLayer = framed.composited(over: stageLayer).cropped(to: stageCI)
        }

        canvas = CompositionRenderer.compositeFramedLayer(
          stageLayer,
          over: canvas,
          frameRectCI: stageCI,
          canvasExtent: canvasExtent,
          cornerRadiusRefPx: spec.composition.cornerRadius,
          shadowRadiusRefPx: spec.composition.shadowRadius,
          shadowOpacity: spec.composition.shadowOpacity
        )
      }
    } else {
      // 1. Floating / Solo / Camera-Off Screen Rendering.
      if hasScreen, let screen = screenImage {
        let zoomed = prepareZoomedScreen(screen)
        if spec.composition.isIdentity && spec.soloLayer != .screen {
          let targetRect = ciRect(fromTopLeft: spec.layout.screen, canvasHeight: spec.canvasSize.height)
          let mode: FitMode = spec.aspectPolicy == .containWithBackground ? .contain : (spec.aspectPolicy == .crop ? .cover : .fillExact)
          let fitted = placeImage(zoomed, into: targetRect, mode: mode)
          canvas = fitted.composited(over: canvas)
        } else {
          let stageTopLeft = spec.composition.stageRect(in: spec.canvasSize)
          let fillStage = spec.aspectPolicy == .crop
          let cardTopLeft = spec.composition.fittedContentRect(sourceSize: zoomed.extent.size, in: stageTopLeft, fill: fillStage)
          let cardCI = ciRect(fromTopLeft: cardTopLeft, canvasHeight: spec.canvasSize.height)
          let placed = placeImage(zoomed, into: cardCI, mode: fillStage ? .cover : .fillExact)
          canvas = CompositionRenderer.compositeFramedLayer(
            placed,
            over: canvas,
            frameRectCI: cardCI,
            canvasExtent: canvasExtent,
            cornerRadiusRefPx: spec.composition.cornerRadius,
            shadowRadiusRefPx: spec.composition.shadowRadius,
            shadowOpacity: spec.composition.shadowOpacity
          )
        }
      }

      // 2. Floating or Solo Camera Rendering (never affected by screen zoom).
      if spec.soloLayer != .screen, let camera = cameraImage, camera.extent.width > 0, camera.extent.height > 0 {
        if spec.soloLayer == .camera {
          let stageTopLeft = spec.composition.isIdentity
            ? CGRect(origin: .zero, size: spec.canvasSize)
            : spec.composition.stageRect(in: spec.canvasSize)
          let stageCI = ciRect(fromTopLeft: stageTopLeft, canvasHeight: spec.canvasSize.height)
          let framed = CameraRenderer.renderSplitCamera(camera, into: stageCI, transform: spec.cameraTransform)
          canvas = CompositionRenderer.compositeFramedLayer(
            framed,
            over: canvas,
            frameRectCI: stageCI,
            canvasExtent: canvasExtent,
            cornerRadiusRefPx: spec.composition.cornerRadius,
            shadowRadiusRefPx: spec.composition.shadowRadius,
            shadowOpacity: spec.composition.shadowOpacity
          )
        } else if let bubble = spec.cameraTransform.bubble, spec.layout.camera != nil {
          let overlayTopLeft = CameraPlacementGeometry.overlayFrame(
            for: bubble,
            style: spec.cameraTransform.overlayStyle,
            sourceCrop: spec.cameraTransform.sourceCrop,
            cameraSourceSize: camera.extent.size,
            in: spec.canvasSize
          )
          let targetRectCI = ciRect(fromTopLeft: overlayTopLeft, canvasHeight: spec.canvasSize.height)
          canvas = CameraRenderer.renderFloatingCamera(
            camera,
            over: canvas,
            targetRectCI: targetRectCI,
            canvasExtent: canvasExtent,
            transform: spec.cameraTransform,
            opacity: spec.cameraOpacity
          )
        }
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
    guard ext.width > 0, ext.height > 0, target.width > 0, target.height > 0 else {
      return CIImage.empty()
    }
    let translated = image.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
    let sx: CGFloat
    let sy: CGFloat
    switch mode {
    case .fillExact:
      let srcAspect = ext.width / max(1e-6, ext.height)
      let dstAspect = target.width / max(1e-6, target.height)
      if abs(srcAspect / max(1e-6, dstAspect) - 1.0) <= 0.005 {
        // Permit non-uniform scaling strictly for even-encoder rounding (~2px on 1080p).
        sx = target.width / ext.width
        sy = target.height / ext.height
      } else {
        // Prevent anamorphic distortion by falling back to uniform cover.
        let s = max(target.width / ext.width, target.height / ext.height)
        sx = s
        sy = s
      }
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
