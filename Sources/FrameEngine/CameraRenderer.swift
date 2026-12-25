import CoreGraphics
import CoreImage
import Foundation
import FrameCore

/// Core Image camera rendering shared by split-screen and floating overlay compositing.
public enum CameraRenderer {
  private static let automaticBackdropShadow = CameraShadowStyle(radius: 22, opacity: 0.32, offsetY: 8)

  /// Renders `cameraImage` into `targetRect` (Core Image bottom-left coordinates) following
  /// the canonical order:
  /// 1. Raw normalized source crop (`transform.sourceCrop`)
  /// 2. Horizontal mirror (`transform.mirrored`)
  /// 3. Cover-fit + `scale` + `panX`/`panY` into `targetRect`
  public static func renderSplitCamera(
    _ cameraImage: CIImage,
    into targetRect: CGRect,
    transform: CameraTransform
  ) -> CIImage {
    let srcExt = cameraImage.extent
    guard srcExt.width > 0, srcExt.height > 0,
      srcExt.width.isFinite, srcExt.height.isFinite,
      targetRect.width > 0, targetRect.height > 0,
      targetRect.width.isFinite, targetRect.height.isFinite
    else {
      return CIImage.empty()
    }

    var working = cameraImage
    let crop = transform.sourceCrop
    if !crop.isFull {
      let norm = crop.normalizedRect
      let cropW = max(1, srcExt.width * norm.width)
      let cropH = max(1, srcExt.height * norm.height)
      let cropX = srcExt.minX + srcExt.width * norm.minX
      // Convert top-left normalized Y to Core Image bottom-left Y.
      let cropY = srcExt.minY + srcExt.height * (1.0 - norm.minY - norm.height)
      let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH).intersection(srcExt)
      if cropRect.width > 0.5, cropRect.height > 0.5 {
        working = working.cropped(to: cropRect)
      }
    }

    let ext = working.extent
    guard ext.width > 0, ext.height > 0 else {
      return CIImage.empty()
    }

    working = working.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
    if transform.mirrored {
      working = working.transformed(
        by: CGAffineTransform(scaleX: -1, y: 1)
          .concatenating(CGAffineTransform(translationX: ext.width, y: 0))
      )
    }

    let frame = transform.frame(source: ext.size, pane: targetRect.size)
    let coverScale = frame.width / ext.width
    let offsetX = targetRect.minX + frame.minX
    let offsetY = targetRect.maxY - frame.maxY

    let xform = CGAffineTransform(scaleX: coverScale, y: coverScale)
      .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
    return working.transformed(by: xform).cropped(to: targetRect)
  }

  /// Renders a floating camera overlay (circle, rounded rectangle, or rectangle) with optional
  /// drop shadow, automatic backdrop separation shadow, opacity, shape/corner overrides, and crisp border
  /// over `canvas` in Core Image bottom-left coordinates.
  public static func renderFloatingCamera(
    _ cameraImage: CIImage,
    over canvas: CIImage,
    targetRectCI: CGRect,
    canvasExtent: CGRect,
    transform: CameraTransform,
    opacity: Double = 1.0,
    automaticShadowOverBackdrop: Bool = false,
    overrideShape: CameraShape? = nil,
    overrideCornerRadiusPx: CGFloat? = nil
  ) -> CIImage {
    guard canvasExtent.width > 0, canvasExtent.height > 0,
      canvasExtent.width.isFinite, canvasExtent.height.isFinite
    else {
      return canvas
    }

    let srcExt = cameraImage.extent
    guard srcExt.width > 0, srcExt.height > 0,
      srcExt.width.isFinite, srcExt.height.isFinite,
      targetRectCI.width > 0.5, targetRectCI.height > 0.5,
      targetRectCI.width.isFinite, targetRectCI.height.isFinite
    else {
      return canvas.cropped(to: canvasExtent)
    }

    let clampedOpacity = min(1.0, max(0.0, opacity.isFinite ? opacity : 1.0))
    guard clampedOpacity > 0.001 else {
      return canvas.cropped(to: canvasExtent)
    }

    let style = transform.overlayStyle
    let effectiveShape = overrideShape ?? style.shape
    let effectiveShadow: CameraShadowStyle
    if style.shadow.isVisible {
      effectiveShadow = style.shadow
    } else if automaticShadowOverBackdrop {
      effectiveShadow = automaticBackdropShadow
    } else {
      effectiveShadow = .none
    }

    let framed = renderSplitCamera(cameraImage, into: targetRectCI, transform: transform)
    guard framed.extent.width > 0, framed.extent.height > 0 else {
      return canvas.cropped(to: canvasExtent)
    }

    // Preserve radial gradient circle mask for the plain circle fast path while padding
    // `framed` by 2px so fractional-pixel circle bounds never show 1px dark edge leaks.
    if effectiveShape == .circle,
      !style.border.isVisible,
      !effectiveShadow.isVisible,
      transform.sourceCrop.isFull,
      clampedOpacity >= 0.999,
      let radialMask = makeRadialCircleMask(for: targetRectCI, canvasExtent: canvasExtent)
    {
      let paddedFramed = framed
        .clampedToExtent()
        .cropped(to: targetRectCI.insetBy(dx: -2, dy: -2))
      return paddedFramed
        .applyingFilter("CIBlendWithMask", parameters: [
          kCIInputBackgroundImageKey: canvas,
          kCIInputMaskImageKey: radialMask,
        ])
        .cropped(to: canvasExtent)
    }

    let unit = min(canvasExtent.width, canvasExtent.height) / 1080.0
    var composed = canvas

    guard let shapeMaskCI = renderShapeMask(
      for: targetRectCI,
      style: style,
      effectiveShape: effectiveShape,
      overrideCornerRadiusPx: overrideCornerRadiusPx
    ) else {
      return canvas.cropped(to: canvasExtent)
    }

    // 1. Optional Gaussian-blurred drop shadow behind the masked camera.
    if effectiveShadow.isVisible {
      let shadowAlpha = min(1.0, max(0.0, effectiveShadow.opacity)) * clampedOpacity
      let blurRadius = max(0.01, min(64.0, max(0.0, effectiveShadow.radius)) * unit)
      let offsetY = -min(32.0, max(-32.0, effectiveShadow.offsetY)) * unit

      let blackShadow = shapeMaskCI.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(shadowAlpha)),
        "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
      ])
      let blurred = blackShadow
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
        .transformed(by: CGAffineTransform(translationX: 0, y: offsetY))
        .cropped(to: canvasExtent)
      composed = blurred.composited(over: composed)
    }

    // 2. Masked camera content composited over canvas (extending edge pixels by 2px prevents
    // fractional-boundary alpha fringing along anti-aliased shape edges).
    let paddedFramed = framed
      .clampedToExtent()
      .cropped(to: targetRectCI.insetBy(dx: -2, dy: -2))
    let effectiveMask: CIImage
    if clampedOpacity < 0.999 {
      effectiveMask = shapeMaskCI.applyingFilter("CIColorMatrix", parameters: [
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(clampedOpacity)),
      ])
    } else {
      effectiveMask = shapeMaskCI
    }
    composed = paddedFramed
      .applyingFilter("CIBlendWithAlphaMask", parameters: [
        kCIInputBackgroundImageKey: composed,
        kCIInputMaskImageKey: effectiveMask,
      ])
      .cropped(to: canvasExtent)

    // 3. Optional crisp stroked border matching exact overlay shape.
    if style.border.isVisible,
      let borderCI = renderBorderStroke(
        for: targetRectCI,
        style: style,
        effectiveShape: effectiveShape,
        overrideCornerRadiusPx: overrideCornerRadiusPx,
        unit: unit,
        opacityScale: clampedOpacity
      )
    {
      composed = borderCI.cropped(to: canvasExtent).composited(over: composed)
    }

    return composed.cropped(to: canvasExtent)
  }

  /// Renders a crisp stroked border matching an explicit shape and corner radius in Core Image
  /// bottom-left coordinates (shared by floating and split camera cards).
  public static func renderBorderStroke(
    for targetRectCI: CGRect,
    shape: CameraShape,
    cornerRadiusPx: CGFloat,
    border: CameraBorderStyle,
    unit: CGFloat,
    opacityScale: Double = 1.0
  ) -> CIImage? {
    guard border.isVisible else { return nil }
    let syntheticStyle = CameraOverlayStyle(
      shape: shape,
      cornerRadius: 0,
      border: border,
      shadow: .none
    )
    return renderBorderStroke(
      for: targetRectCI,
      style: syntheticStyle,
      effectiveShape: shape,
      overrideCornerRadiusPx: cornerRadiusPx,
      unit: unit,
      opacityScale: opacityScale
    )
  }

  // MARK: - Private Shape & Color Helpers

  private static func makeRadialCircleMask(for targetRectCI: CGRect, canvasExtent: CGRect) -> CIImage? {
    let radius = min(targetRectCI.width, targetRectCI.height) * 0.5
    return CIFilter(name: "CIRadialGradient", parameters: [
      "inputCenter": CIVector(x: targetRectCI.midX, y: targetRectCI.midY),
      "inputRadius0": max(0, radius - 1),
      "inputRadius1": radius,
      "inputColor0": CIColor.white,
      "inputColor1": CIColor.black,
    ])?.outputImage?.cropped(to: canvasExtent)
  }

  private static func renderShapeMask(
    for targetRectCI: CGRect,
    style: CameraOverlayStyle,
    effectiveShape: CameraShape,
    overrideCornerRadiusPx: CGFloat?
  ) -> CIImage? {
    let pad: CGFloat = 2
    let minX = floor(targetRectCI.minX - pad)
    let minY = floor(targetRectCI.minY - pad)
    let maxX = ceil(targetRectCI.maxX + pad)
    let maxY = ceil(targetRectCI.maxY + pad)
    let width = max(1, Int(maxX - minX))
    let height = max(1, Int(maxY - minY))

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.translateBy(x: -minX, y: -minY)

    let path = makeShapePath(
      in: targetRectCI,
      style: style,
      effectiveShape: effectiveShape,
      overrideCornerRadiusPx: overrideCornerRadiusPx,
      cornerInset: 0
    )
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
    ctx.addPath(path)
    ctx.fillPath()

    guard let cgImage = ctx.makeImage() else { return nil }
    return CIImage(cgImage: cgImage)
      .transformed(by: CGAffineTransform(translationX: minX, y: minY))
  }

  private static func renderBorderStroke(
    for targetRectCI: CGRect,
    style: CameraOverlayStyle,
    effectiveShape: CameraShape,
    overrideCornerRadiusPx: CGFloat?,
    unit: CGFloat,
    opacityScale: Double
  ) -> CIImage? {
    let strokeWidth = max(0.5, min(16.0, max(0.0, style.border.width)) * unit)
    let strokeAlpha = min(1.0, max(0.0, style.border.opacity)) * opacityScale
    guard strokeAlpha > 0.001 else { return nil }

    let baseRect: CGRect
    if effectiveShape == .circle {
      let d = min(targetRectCI.width, targetRectCI.height)
      baseRect = CGRect(x: targetRectCI.midX - d * 0.5, y: targetRectCI.midY - d * 0.5, width: d, height: d)
    } else {
      baseRect = targetRectCI
    }

    let maxInset = min(baseRect.width, baseRect.height) * 0.5 - 0.5
    let inset = min(strokeWidth * 0.5, max(0, maxInset))
    let strokeRect = baseRect.insetBy(dx: inset, dy: inset)
    guard strokeRect.width > 0.5, strokeRect.height > 0.5 else { return nil }

    let pad = ceil(strokeWidth) + 2
    let minX = floor(baseRect.minX - pad)
    let minY = floor(baseRect.minY - pad)
    let maxX = ceil(baseRect.maxX + pad)
    let maxY = ceil(baseRect.maxY + pad)
    let width = max(1, Int(maxX - minX))
    let height = max(1, Int(maxY - minY))

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.translateBy(x: -minX, y: -minY)

    let baseColor = parseHexColor(style.border.colorHex, colorSpace: colorSpace)
      ?? CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!
    let strokeColor = baseColor.copy(alpha: strokeAlpha) ?? baseColor

    let path = makeShapePath(
      in: strokeRect,
      style: style,
      effectiveShape: effectiveShape,
      overrideCornerRadiusPx: overrideCornerRadiusPx,
      cornerInset: inset,
      referenceSize: baseRect.size
    )
    ctx.setStrokeColor(strokeColor)
    ctx.setLineWidth(strokeWidth)
    ctx.addPath(path)
    ctx.strokePath()

    guard let cgImage = ctx.makeImage() else { return nil }
    return CIImage(cgImage: cgImage)
      .transformed(by: CGAffineTransform(translationX: minX, y: minY))
  }

  private static func makeShapePath(
    in rect: CGRect,
    style: CameraOverlayStyle,
    effectiveShape: CameraShape,
    overrideCornerRadiusPx: CGFloat?,
    cornerInset: CGFloat,
    referenceSize: CGSize? = nil
  ) -> CGPath {
    switch effectiveShape {
    case .circle:
      let d = min(rect.width, rect.height)
      let circleRect = CGRect(x: rect.midX - d * 0.5, y: rect.midY - d * 0.5, width: d, height: d)
      return CGPath(ellipseIn: circleRect, transform: nil)

    case .rectangle:
      return CGPath(rect: rect, transform: nil)

    case .roundedRectangle:
      let rawRadius: CGFloat
      if let overridePx = overrideCornerRadiusPx, overridePx.isFinite {
        rawRadius = max(0, overridePx - cornerInset)
      } else {
        let ref = referenceSize ?? rect.size
        let refMin = min(ref.width, ref.height)
        let clampedFrac = min(0.5, max(0, style.cornerRadius.isFinite ? style.cornerRadius : 0.18))
        rawRadius = max(0, refMin * clampedFrac - cornerInset)
      }
      let maxCorner = max(0, min(rect.width, rect.height) * 0.5 - 0.001)
      let radius = min(maxCorner, rawRadius)
      if radius < 0.5 {
        return CGPath(rect: rect, transform: nil)
      }
      return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
  }

  private static func parseHexColor(_ hex: String, colorSpace: CGColorSpace) -> CGColor? {
    var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if digits.first == "#" { digits.removeFirst() }
    guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    if digits.count == 3 {
      digits = digits.map { "\($0)\($0)" }.joined()
    }
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
    let r = CGFloat((value >> 16) & 0xFF) / 255.0
    let g = CGFloat((value >> 8) & 0xFF) / 255.0
    let b = CGFloat(value & 0xFF) / 255.0
    return CGColor(colorSpace: colorSpace, components: [r, g, b, 1.0])
  }
}
