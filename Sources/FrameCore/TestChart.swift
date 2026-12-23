import CoreGraphics
import CoreText
import Foundation

/// RGB byte tuple used for edge verification.
public struct ChartRGB: Equatable, Sendable {
  public let r: UInt8
  public let g: UInt8
  public let b: UInt8

  public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
    self.r = r
    self.g = g
    self.b = b
  }

  public func distance(to other: ChartRGB) -> Double {
    let dr = Double(Int(r) - Int(other.r))
    let dg = Double(Int(g) - Int(other.g))
    let db = Double(Int(b) - Int(other.b))
    return (dr * dr + dg * dg + db * db).squareRoot()
  }
}

/// Pure CoreGraphics diagnostic test chart matching `docs/Auto-Frame.md`:
/// four distinct colored edges, four corner labels (TL, TR, BL, BR), grid, and circular center.
public enum TestChartRenderer {
  public static let backgroundColor = ChartRGB(28, 28, 30)
  public static let topEdgeColor = ChartRGB(255, 149, 0)     // Orange
  public static let rightEdgeColor = ChartRGB(48, 176, 199)  // Teal
  public static let bottomEdgeColor = ChartRGB(255, 45, 85)  // Pink
  public static let leftEdgeColor = ChartRGB(0, 122, 255)    // Blue
  public static let outlineLeakColor = ChartRGB(200, 233, 74) // Signal Chartreuse guide outline

  /// Draws the diagnostic chart into a top-left flipped `CGContext` within `rect`.
  /// Optional `motionPhase` (0...1) animates a small dot orbiting the center circle for video sync tests.
  /// Optional `flashActive` renders a high-contrast sync flash square near the top-center for A/V sync checks.
  public static func draw(
    in ctx: CGContext,
    rect: CGRect,
    subtitle: String? = nil,
    motionPhase: CGFloat? = nil,
    flashActive: Bool = false
  ) {
    let cs = CGColorSpaceCreateDeviceRGB()

    func cgColor(_ rgb: ChartRGB, alpha: CGFloat = 1.0) -> CGColor {
      CGColor(
        colorSpace: cs,
        components: [CGFloat(rgb.r) / 255, CGFloat(rgb.g) / 255, CGFloat(rgb.b) / 255, alpha]
      )!
    }

    ctx.saveGState()
    ctx.clip(to: rect)

    // Background fill.
    ctx.setFillColor(cgColor(backgroundColor))
    ctx.fill(rect)

    // Subtle reference grid.
    let gridStep = max(32, (min(rect.width, rect.height) / 14).rounded())
    ctx.setFillColor(cgColor(ChartRGB(54, 54, 58)))
    var gx = rect.minX + gridStep
    while gx < rect.maxX {
      ctx.fill(CGRect(x: gx, y: rect.minY, width: 1, height: rect.height))
      gx += gridStep
    }
    var gy = rect.minY + gridStep
    while gy < rect.maxY {
      ctx.fill(CGRect(x: rect.minX, y: gy, width: rect.width, height: 1))
      gy += gridStep
    }

    // Four distinct colored edges flush to the boundary.
    let edgeThickness = max(10, (min(rect.width, rect.height) * 0.015).rounded())
    // Top (Orange)
    ctx.setFillColor(cgColor(topEdgeColor))
    ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: edgeThickness))
    // Bottom (Pink)
    ctx.setFillColor(cgColor(bottomEdgeColor))
    ctx.fill(CGRect(x: rect.minX, y: rect.maxY - edgeThickness, width: rect.width, height: edgeThickness))
    // Left (Blue)
    ctx.setFillColor(cgColor(leftEdgeColor))
    ctx.fill(CGRect(x: rect.minX, y: rect.minY + edgeThickness, width: edgeThickness, height: max(0, rect.height - edgeThickness * 2)))
    // Right (Teal)
    ctx.setFillColor(cgColor(rightEdgeColor))
    ctx.fill(CGRect(x: rect.maxX - edgeThickness, y: rect.minY + edgeThickness, width: edgeThickness, height: max(0, rect.height - edgeThickness * 2)))

    // Center circle (strictly circular in output pixel space).
    let radius = min(rect.width, rect.height) * 0.22
    let circleRect = CGRect(
      x: rect.midX - radius,
      y: rect.midY - radius,
      width: radius * 2,
      height: radius * 2
    )
    ctx.setStrokeColor(cgColor(ChartRGB(245, 245, 247)))
    ctx.setLineWidth(max(3, min(rect.width, rect.height) * 0.005))
    ctx.strokeEllipse(in: circleRect)

    // Center crosshair ticks.
    ctx.setStrokeColor(cgColor(ChartRGB(140, 140, 148), alpha: 0.7))
    ctx.setLineWidth(1.5)
    ctx.move(to: CGPoint(x: rect.midX - 18, y: rect.midY))
    ctx.addLine(to: CGPoint(x: rect.midX + 18, y: rect.midY))
    ctx.move(to: CGPoint(x: rect.midX, y: rect.midY - 18))
    ctx.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 18))
    ctx.strokePath()

    // Optional animated motion marker on the circle circumference.
    if let phase = motionPhase {
      let angle = phase * 2 * .pi
      let dotR = max(6, radius * 0.08)
      let dotX = rect.midX + cos(angle) * radius
      let dotY = rect.midY + sin(angle) * radius
      ctx.setFillColor(cgColor(ChartRGB(255, 214, 10)))
      ctx.fillEllipse(in: CGRect(x: dotX - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
    }

    // Optional A/V sync flash indicator.
    if flashActive {
      let flashSize = max(28, min(rect.width, rect.height) * 0.08)
      ctx.setFillColor(cgColor(ChartRGB(255, 255, 255)))
      ctx.fill(CGRect(x: rect.midX - flashSize / 2, y: rect.minY + edgeThickness + 16, width: flashSize, height: flashSize))
    }

    // Corner labels TL, TR, BL, BR + center dimensions label via CoreText.
    let cornerFontSize = max(18, (min(rect.width, rect.height) * 0.036).rounded())
    let cornerInset = edgeThickness + cornerFontSize * 1.15
    drawCenteredLabel("TL", at: CGPoint(x: rect.minX + cornerInset, y: rect.minY + cornerInset), fontSize: cornerFontSize, in: ctx)
    drawCenteredLabel("TR", at: CGPoint(x: rect.maxX - cornerInset, y: rect.minY + cornerInset), fontSize: cornerFontSize, in: ctx)
    drawCenteredLabel("BL", at: CGPoint(x: rect.minX + cornerInset, y: rect.maxY - cornerInset), fontSize: cornerFontSize, in: ctx)
    drawCenteredLabel("BR", at: CGPoint(x: rect.maxX - cornerInset, y: rect.maxY - cornerInset), fontSize: cornerFontSize, in: ctx)

    let centerFontSize = max(16, (min(rect.width, rect.height) * 0.032).rounded())
    let titleText = subtitle ?? "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
    drawCenteredLabel("AUTO FRAME", at: CGPoint(x: rect.midX, y: rect.midY - centerFontSize * 0.8), fontSize: centerFontSize, in: ctx)
    drawCenteredLabel(titleText, at: CGPoint(x: rect.midX, y: rect.midY + centerFontSize * 0.8), fontSize: centerFontSize * 0.85, in: ctx)

    ctx.restoreGState()
  }

  /// Renders the diagnostic chart into a standalone `CGImage` (top-left coordinates).
  public static func renderImage(
    size: CGSize,
    subtitle: String? = nil,
    motionPhase: CGFloat? = nil,
    flashActive: Bool = false
  ) -> CGImage? {
    let width = max(1, Int(size.width.rounded()))
    let height = max(1, Int(size.height.rounded()))
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: cs,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    // Flip to top-left origin so drawing matches FrameCore top-left coordinates.
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)

    draw(
      in: ctx,
      rect: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
      subtitle: subtitle,
      motionPhase: motionPhase,
      flashActive: flashActive
    )
    return ctx.makeImage()
  }

  private static func drawCenteredLabel(
    _ string: String,
    at center: CGPoint,
    fontSize: CGFloat,
    in ctx: CGContext
  ) {
    let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
    let cs = CGColorSpaceCreateDeviceRGB()
    let white = CGColor(colorSpace: cs, components: [1, 1, 1, 1])!
    let attributes: [CFString: Any] = [
      kCTFontAttributeName: font,
      kCTForegroundColorAttributeName: white,
    ]
    let attrString = CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary)!
    let line = CTLineCreateWithAttributedString(attrString)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

    ctx.saveGState()
    // Undo the top-left flip locally for CoreText upright glyph rendering.
    ctx.translateBy(x: center.x - bounds.width / 2 - bounds.origin.x, y: center.y + bounds.height / 2)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textMatrix = .identity
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
  }
}

/// Automated pixel-level verification of a rendered or decoded diagnostic chart image.
public struct ChartVerificationReport: Equatable, Sendable {
  public let width: Int
  public let height: Int
  public let topEdgeMatched: Bool
  public let rightEdgeMatched: Bool
  public let bottomEdgeMatched: Bool
  public let leftEdgeMatched: Bool
  public let cornersIntact: Bool
  public let circleHorizontalDiameter: Int
  public let circleVerticalDiameter: Int
  public let circleRoundnessError: Int
  public let noBandsDetected: Bool

  public var passed: Bool {
    topEdgeMatched && rightEdgeMatched && bottomEdgeMatched && leftEdgeMatched
      && cornersIntact && circleRoundnessError <= 4 && noBandsDetected
  }
}

public enum ChartVerifier {
  /// Inspects a `CGImage` (either directly rendered or decoded from a recorded movie)
  /// to prove four colored edges, four intact corner labels, a circular center, and no bands.
  public static func verify(image: CGImage, colorTolerance: Double = 60.0) -> ChartVerificationReport? {
    let width = image.width
    let height = image.height
    guard width >= 64, height >= 64 else { return nil }

    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: &pixels,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: cs,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    // Draw upright into top-left row order buffer (row 0 = top of image).
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

    func sample(_ x: Int, _ y: Int) -> ChartRGB {
      let cx = min(max(0, x), width - 1)
      let cy = min(max(0, y), height - 1)
      let idx = cy * bytesPerRow + cx * 4
      return ChartRGB(pixels[idx], pixels[idx + 1], pixels[idx + 2])
    }

    // 1. Sample 3px inward from each edge midpoint to verify intact edges & zero letterbox/pillarbox bands.
    let edgeOffset = 3
    let topSample = sample(width / 2, edgeOffset)
    let bottomSample = sample(width / 2, height - 1 - edgeOffset)
    let leftSample = sample(edgeOffset, height / 2)
    let rightSample = sample(width - 1 - edgeOffset, height / 2)

    let topOK = topSample.distance(to: TestChartRenderer.topEdgeColor) <= colorTolerance
    let rightOK = rightSample.distance(to: TestChartRenderer.rightEdgeColor) <= colorTolerance
    let bottomOK = bottomSample.distance(to: TestChartRenderer.bottomEdgeColor) <= colorTolerance
    let leftOK = leftSample.distance(to: TestChartRenderer.leftEdgeColor) <= colorTolerance

    // Also verify row 1 and row height-2 match the edge colors (proves no black letterbox band).
    let noTopBand = sample(width / 2, 1).distance(to: TestChartRenderer.topEdgeColor) <= colorTolerance + 25
    let noBottomBand = sample(width / 2, height - 2).distance(to: TestChartRenderer.bottomEdgeColor) <= colorTolerance + 25
    let noLeftBand = sample(1, height / 2).distance(to: TestChartRenderer.leftEdgeColor) <= colorTolerance + 25
    let noRightBand = sample(width - 2, height / 2).distance(to: TestChartRenderer.rightEdgeColor) <= colorTolerance + 25
    let noBands = noTopBand && noBottomBand && noLeftBand && noRightBand

    // 2. Verify all four corner label boxes contain bright white label pixels.
    let minDim = Double(min(width, height))
    let edgeThick = max(10.0, (minDim * 0.015).rounded())
    let boxSize = max(24, Int((minDim * 0.12).rounded()))
    let boxStart = Int(edgeThick) + 2

    func hasBrightInk(inX xRange: Range<Int>, yRange: Range<Int>) -> Bool {
      var brightCount = 0
      for y in yRange {
        for x in xRange {
          let c = sample(x, y)
          if c.r > 180 && c.g > 180 && c.b > 180 {
            brightCount += 1
          }
        }
      }
      return brightCount >= 12
    }

    let tlOK = hasBrightInk(inX: boxStart..<(boxStart + boxSize), yRange: boxStart..<(boxStart + boxSize))
    let trOK = hasBrightInk(inX: (width - boxStart - boxSize)..<(width - boxStart), yRange: boxStart..<(boxStart + boxSize))
    let blOK = hasBrightInk(inX: boxStart..<(boxStart + boxSize), yRange: (height - boxStart - boxSize)..<(height - boxStart))
    let brOK = hasBrightInk(inX: (width - boxStart - boxSize)..<(width - boxStart), yRange: (height - boxStart - boxSize)..<(height - boxStart))

    // 3. Measure center circle horizontal and vertical diameters by scanning outward from center along axes.
    let cx = width / 2
    let cy = height / 2
    let expectedR = Int((minDim * 0.22).rounded())
    let searchMin = max(10, expectedR - max(20, expectedR / 4))
    let searchMax = min(min(cx, cy) - 2, expectedR + max(20, expectedR / 4))

    func findCircleHit(dx: Int, dy: Int) -> Int? {
      for dist in searchMin...searchMax {
        let c = sample(cx + dx * dist, cy + dy * dist)
        if c.r > 180 && c.g > 180 && c.b > 180 {
          return dist
        }
      }
      return nil
    }

    let rLeft = findCircleHit(dx: -1, dy: 0) ?? 0
    let rRight = findCircleHit(dx: 1, dy: 0) ?? 0
    let rTop = findCircleHit(dx: 0, dy: -1) ?? 0
    let rBottom = findCircleHit(dx: 0, dy: 1) ?? 0

    let hDiam = (rLeft > 0 && rRight > 0) ? (rLeft + rRight) : 0
    let vDiam = (rTop > 0 && rBottom > 0) ? (rTop + rBottom) : 0
    let roundnessError = (hDiam > 0 && vDiam > 0) ? abs(hDiam - vDiam) : Int.max

    return ChartVerificationReport(
      width: width,
      height: height,
      topEdgeMatched: topOK,
      rightEdgeMatched: rightOK,
      bottomEdgeMatched: bottomOK,
      leftEdgeMatched: leftOK,
      cornersIntact: tlOK && trOK && blOK && brOK,
      circleHorizontalDiameter: hDiam,
      circleVerticalDiameter: vDiam,
      circleRoundnessError: roundnessError,
      noBandsDetected: noBands
    )
  }
}
