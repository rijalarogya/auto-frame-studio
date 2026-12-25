@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("Balanced v2 Split, Procedural Wallpapers & Export")
struct BalancedSplitAndWallpaperTests {

  // MARK: - 11 Procedural Wallpapers, Thumbnails & 3-Stop Gradient

  @Test("All 11 procedural macOS wallpapers render rich distinct palettes, cache thumbnails fast, and 3-stop Sunset Orchid transitions seamlessly")
  func proceduralWallpapersThumbnailsAndThreeStopGradient() throws {
    let compositor = SceneCompositor()
    let renderSize = CGSize(width: 320, height: 180)
    let expectedExtent = CGRect(origin: .zero, size: renderSize)

    CompositionRenderer.clearCache()

    // 1. Render all 11 presets at 320x180 and confirm exact extent, non-uniform rich color, and distinct palettes.
    var signatures: [(preset: MacWallpaperPreset, quadrants: [(Double, Double, Double)])] = []
    for preset in MacWallpaperPreset.allCases {
      let settings = CompositionSettings(
        background: .wallpaper(MacWallpaperBackground(preset: preset, blurRadius: 0)),
        layoutVersion: 2
      )
      let ci = CompositionRenderer.renderBackground(settings: settings, canvasSize: renderSize, packageRootURL: nil)
      #expect(ci.extent == expectedExtent)
      let cg = try #require(compositor.ciContext.createCGImage(ci, from: expectedExtent))
      #expect(cg.width == 320 && cg.height == 180)

      let stats = imageColorStats(cg)
      #expect(stats.maxChannelSpread > 45.0, "Preset \(preset.rawValue) appears flat")
      #expect(stats.meanLuminance > 25.0, "Preset \(preset.rawValue) appears black")
      #expect(stats.rgbStdDev > 8.0, "Preset \(preset.rawValue) lacks smooth tonal richness")
      signatures.append((preset, stats.quadrantMeans))
    }

    // Verify every pair of presets produces a genuinely distinct color palette.
    for i in 0..<signatures.count {
      for j in (i + 1)..<signatures.count {
        let dist = quadrantDistance(signatures[i].quadrants, signatures[j].quadrants)
        #expect(
          dist > 14.0,
          "Presets \(signatures[i].preset.rawValue) and \(signatures[j].preset.rawValue) are too similar (dist=\(dist))"
        )
      }
    }

    // 2. Sonoma Meadow with blurRadius: 12 renders valid 320x180 rich output.
    let blurredSettings = CompositionSettings(
      background: .wallpaper(MacWallpaperBackground(preset: .sonomaMeadow, blurRadius: 12)),
      layoutVersion: 2
    )
    let blurredCI = CompositionRenderer.renderBackground(settings: blurredSettings, canvasSize: renderSize, packageRootURL: nil)
    #expect(blurredCI.extent == expectedExtent)
    let blurredCG = try #require(compositor.ciContext.createCGImage(blurredCI, from: expectedExtent))
    let blurredStats = imageColorStats(blurredCG)
    #expect(blurredStats.meanLuminance > 30.0)
    #expect(blurredStats.maxChannelSpread > 35.0)

    // 3. Thumbnail generation & cold vs warm cache hit latency across all 11 presets.
    CompositionRenderer.clearCache()
    let clock = ContinuousClock()
    var coldThumbnails: [MacWallpaperPreset: CGImage] = [:]
    let coldDuration = clock.measure {
      for preset in MacWallpaperPreset.allCases {
        if let thumb = CompositionRenderer.wallpaperThumbnail(preset: preset) {
          coldThumbnails[preset] = thumb
        }
      }
    }
    #expect(coldThumbnails.count == 11)
    for preset in MacWallpaperPreset.allCases {
      let thumb = try #require(coldThumbnails[preset])
      #expect(thumb.width == 120 && thumb.height == 84)
      let thumbStats = imageColorStats(thumb)
      #expect(thumbStats.maxChannelSpread > 35.0)
    }

    var warmHits = 0
    let warmDuration = clock.measure {
      for preset in MacWallpaperPreset.allCases {
        if let thumb = CompositionRenderer.wallpaperThumbnail(preset: preset),
          thumb.width == 120, thumb.height == 84
        {
          warmHits += 1
        }
      }
    }
    #expect(warmHits == 11)
    #expect(warmDuration < coldDuration)

    // Also measure 1080p wallpaper cold vs warm backdrop cache hit for QA telemetry.
    let hdSize = CGSize(width: 1920, height: 1080)
    let hdSettings = CompositionSettings.balancedSplitDefault()
    let hdCold = clock.measure {
      _ = CompositionRenderer.renderBackground(settings: hdSettings, canvasSize: hdSize, packageRootURL: nil)
    }
    let hdWarm = clock.measure {
      _ = CompositionRenderer.renderBackground(settings: hdSettings, canvasSize: hdSize, packageRootURL: nil)
    }
    #expect(hdWarm < hdCold)
    print(
      "[Wallpaper Cache Benchmark] 11x 120x84 thumbnails cold=\(milliseconds(coldDuration))ms warm=\(milliseconds(warmDuration))ms | 1080p Sonoma Meadow cold=\(milliseconds(hdCold))ms warm=\(milliseconds(hdWarm))ms"
    )

    // 4. 3-stop Sunset Orchid gradient (#F472B6 -> #FB923C -> #FDE047, 135 deg) renders smoothly without seams.
    let sunset = CompositionGradient.presets[0].gradient
    #expect(sunset.midHex == "#FB923C")
    let gradSettings = CompositionSettings(background: .gradient(sunset), layoutVersion: 2)
    let gradCI = CompositionRenderer.renderBackground(settings: gradSettings, canvasSize: renderSize, packageRootURL: nil)
    #expect(gradCI.extent == expectedExtent)
    let gradCG = try #require(compositor.ciContext.createCGImage(gradCI, from: expectedExtent))

    let startPx = try pixel(in: gradCG, x: 10, y: 10)        // near start (#F472B6 pink)
    let midPx = try pixel(in: gradCG, x: 160, y: 90)         // midpoint (#FB923C orange)
    let endPx = try pixel(in: gradCG, x: 309, y: 169)        // near end (#FDE047 yellow)

    #expect(startPx[0] > 210 && startPx[1] < 155 && startPx[2] > 140)
    #expect(midPx[0] > 220 && midPx[1] >= 120 && midPx[1] <= 180 && midPx[2] < 95)
    #expect(endPx[0] > 220 && endPx[1] > 195 && endPx[2] < 110)

    // Monotone green & luminance progression across start -> mid -> end, and zero seam jump along diagonal.
    #expect(startPx[1] < midPx[1] && midPx[1] < endPx[1])
    #expect(luminance(startPx) < luminance(midPx) && luminance(midPx) < luminance(endPx))

    var maxAdjacentStep: Double = 0
    var previous = try pixel(in: gradCG, x: 8, y: 5)
    for step in 1...60 {
      let t = Double(step) / 60.0
      let x = Int((8.0 + t * 300.0).rounded())
      let y = Int((5.0 + t * 168.0).rounded())
      let current = try pixel(in: gradCG, x: x, y: y)
      let delta = max(
        abs(Double(current[0]) - Double(previous[0])),
        max(abs(Double(current[1]) - Double(previous[1])), abs(Double(current[2]) - Double(previous[2])))
      )
      maxAdjacentStep = max(maxAdjacentStep, delta)
      previous = current
    }
    #expect(maxAdjacentStep < 14.0, "Unexpected gradient seam jump: \(maxAdjacentStep)")
  }

  // MARK: - 2-Pass Shadowed Dual-Card Compositing

  @Test("2-pass compositeFramedLayers casts dark exterior shadows without darkening inner facing edges of adjacent white cards")
  func twoPassDualCardShadowCompositing() throws {
    let compositor = SceneCompositor()
    let canvasSize = CGSize(width: 600, height: 400)
    let canvasExtent = CGRect(origin: .zero, size: canvasSize)
    let darkBg = solidImage(r: 0.22, g: 0.27, b: 0.35, size: canvasSize) // dark slate (~56, 69, 89)
    let whiteCard = solidImage(r: 1.0, g: 1.0, b: 1.0, size: canvasSize)

    // Two adjacent cards separated by a 20px gap in Core Image coords (symmetric vertically: y=60..<340).
    let leftCard = CGRect(x: 40, y: 60, width: 250, height: 280)
    let rightCard = CGRect(x: 310, y: 60, width: 250, height: 280)

    let composed = CompositionRenderer.compositeFramedLayers(
      [
        CompositionRenderer.FramedLayerItem(
          image: whiteCard,
          frameRectCI: leftCard,
          cornerRadiusPx: 14,
          shape: .roundedRectangle
        ),
        CompositionRenderer.FramedLayerItem(
          image: whiteCard,
          frameRectCI: rightCard,
          cornerRadiusPx: 14,
          shape: .roundedRectangle
        ),
      ],
      over: darkBg,
      canvasExtent: canvasExtent,
      shadowRadiusRefPx: 40,
      shadowOpacity: 0.90
    )

    let cg = try #require(compositor.ciContext.createCGImage(composed, from: canvasExtent))

    // Inner facing edges of BOTH cards remain pure white (>= 250 RGB) with zero shadow contamination.
    let leftInnerEdge = try pixel(in: cg, x: 287, y: 200)
    let rightInnerEdge = try pixel(in: cg, x: 313, y: 200)
    #expect(leftInnerEdge[0] >= 250 && leftInnerEdge[1] >= 250 && leftInnerEdge[2] >= 250)
    #expect(rightInnerEdge[0] >= 250 && rightInnerEdge[1] >= 250 && rightInnerEdge[2] >= 250)

    // Exterior dark background beneath cards and in the gap clearly displays the drop shadow.
    let clearCorner = try pixel(in: cg, x: 6, y: 6)
    let shadowBelowLeft = try pixel(in: cg, x: 165, y: 348)
    let shadowBelowRight = try pixel(in: cg, x: 435, y: 348)
    let shadowInGap = try pixel(in: cg, x: 300, y: 200)
    #expect(luminance(shadowBelowLeft) < luminance(clearCorner) - 18.0)
    #expect(luminance(shadowBelowRight) < luminance(clearCorner) - 18.0)
    #expect(luminance(shadowInGap) < luminance(clearCorner) - 18.0)
  }

  // MARK: - Tight .fillExact Aspect Guard

  @Test("Legacy .fillExact aspect guard prevents anamorphic squashing on 16:9-into-9:16 while allowing <=0.5% even-encoder rounding")
  func fillExactAspectGuardPreventsAnamorphicSquashing() throws {
    let compositor = SceneCompositor()
    let source16x9 = try makeAspectTestPattern(size: CGSize(width: 640, height: 360))

    // 1. Extreme mismatch: 16:9 source into 9:16 target (360x640) under legacy .preserveOriginal (.fillExact).
    let portraitCanvas = CGSize(width: 360, height: 640)
    let portraitLayout = try FrameLayout(canvas: portraitCanvas, orientation: .vertical, screenFraction: 0.6, cameraEnabled: false)
    let portraitSpec = SceneRenderSpec(
      canvasSize: portraitCanvas,
      layout: portraitLayout,
      aspectPolicy: .preserveOriginal,
      composition: .default
    )
    let portraitCG = try #require(compositor.renderCGImage(screenImage: source16x9, cameraImage: nil, spec: portraitSpec))

    // Uniform .cover fallback crops the left RED and right BLUE quarters instead of squashing them onto screen edges.
    #expect(try isGreen(pixel(in: portraitCG, x: 4, y: 320)))
    #expect(try isGreen(pixel(in: portraitCG, x: 355, y: 320)))

    // The centered white circle (1:1 aspect in source) stays circular (~1:1 bounding box), proving zero anamorphic stretch.
    let circleBounds = try whitePixelBoundingBox(in: portraitCG)
    #expect(circleBounds.width > 180 && circleBounds.height > 180)
    let circleAspect = circleBounds.width / max(1, circleBounds.height)
    #expect(abs(circleAspect - 1.0) < 0.05, "Expected circular 1:1 aspect, got \(circleAspect)")

    // 2. Rounding tolerance <= 0.5%: 640x360 (1.7778) into 642x360 (1.7833 -> 0.31% delta) fits edge-to-edge cleanly.
    let nearExactCanvas = CGSize(width: 642, height: 360)
    let nearExactLayout = try FrameLayout(canvas: nearExactCanvas, orientation: .horizontal, screenFraction: 0.6, cameraEnabled: false)
    let nearExactSpec = SceneRenderSpec(
      canvasSize: nearExactCanvas,
      layout: nearExactLayout,
      aspectPolicy: .preserveOriginal,
      composition: .default
    )
    let nearExactCG = try #require(compositor.renderCGImage(screenImage: source16x9, cameraImage: nil, spec: nearExactSpec))
    #expect(try isRed(pixel(in: nearExactCG, x: 4, y: 180)))
    #expect(try isBlue(pixel(in: nearExactCG, x: 637, y: 180)))
  }

  // MARK: - Balanced v2 Split, Universal Split Edges, Automatic Floating Shadow, Fade-Through, zoomsEnabled Gate & v1 Parity

  @Test("Balanced v2 renders horizontal & portrait splits, universal Split edges, floating shadow, midpoint fade-through, zoomsEnabled gate, and legacy v1 parity")
  func balancedV2SplitEdgesShadowFadeThroughAndGates() throws {
    let compositor = SceneCompositor()
    let screen16x9 = solidImage(r: 0, g: 0, b: 1, size: CGSize(width: 640, height: 360)) // BLUE screen
    let camera16x9 = solidImage(r: 0, g: 1, b: 0, size: CGSize(width: 640, height: 360)) // GREEN camera

    // 1. v2 Horizontal Split (16:9 and 1:1) over Sonoma Meadow shows matched-height cards + backdrop above/below/between.
    for canvas in [CGSize(width: 640, height: 360), CGSize(width: 480, height: 480)] {
      let comp = CompositionSettings.balancedSplitDefault(splitCameraShare: 0.30)
      let stage = comp.stageRect(in: canvas)
      let geom = SplitStageGeometry.solve(
        canvasSize: canvas,
        stageRect: stage,
        screenSourceSize: CGSize(width: 640, height: 360),
        cameraSourceSize: CGSize(width: 640, height: 360),
        cameraShare: 0.30,
        cameraFirst: false,
        isHiddenBackground: false,
        cornerRadiusRef1080: comp.cornerRadius
      )
      let layout = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.70, cameraEnabled: true)
      let spec = SceneRenderSpec(
        canvasSize: canvas,
        layout: layout,
        cameraTransform: CameraTransform(mirrored: false, bubble: nil, restingLayout: .splitScreenFirst),
        composition: comp
      )
      let img = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: spec))

      #expect(try isBlue(pixel(in: img, x: Int(geom.screenRect.midX), y: Int(geom.screenRect.midY))))
      #expect(try isGreen(pixel(in: img, x: Int(geom.cameraRect.midX), y: Int(geom.cameraRect.midY))))
      // Backdrop visible above, below, and in the horizontal gap between cards.
      let topBg = try pixel(in: img, x: Int(canvas.width * 0.5), y: 4)
      let bottomBg = try pixel(in: img, x: Int(canvas.width * 0.5), y: Int(canvas.height) - 5)
      let gapX = Int(((geom.screenRect.maxX + geom.cameraRect.minX) * 0.5).rounded())
      let gapBg = try pixel(in: img, x: gapX, y: Int(geom.screenRect.midY))
      #expect(!isBlue(topBg) && !isGreen(topBg))
      #expect(!isBlue(bottomBg) && !isGreen(bottomBg))
      #expect(!isBlue(gapBg) && !isGreen(gapBg))
    }

    // 2. v2 Portrait Split (9:16): splitScreenFirst, splitCameraFirst, and Hidden zero-gap edge-to-edge.
    let portrait = CGSize(width: 360, height: 640)
    let portraitLayout = try FrameLayout(canvas: portrait, orientation: .vertical, screenFraction: 0.60, cameraEnabled: true)
    let portraitVisibleComp = CompositionSettings.balancedSplitDefault(splitCameraShare: 0.34)
    let portraitStage = portraitVisibleComp.stageRect(in: portrait)

    let sfGeom = SplitStageGeometry.solve(
      canvasSize: portrait, stageRect: portraitStage,
      screenSourceSize: CGSize(width: 640, height: 360), cameraSourceSize: CGSize(width: 640, height: 360),
      cameraShare: 0.34, cameraFirst: false, isHiddenBackground: false, cornerRadiusRef1080: portraitVisibleComp.cornerRadius
    )
    let sfSpec = SceneRenderSpec(
      canvasSize: portrait, layout: portraitLayout,
      cameraTransform: CameraTransform(mirrored: false, bubble: nil, restingLayout: .splitScreenFirst),
      composition: portraitVisibleComp
    )
    let sfImg = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: sfSpec))
    #expect(try isBlue(pixel(in: sfImg, x: Int(sfGeom.screenRect.midX), y: Int(sfGeom.screenRect.midY))))
    #expect(try isGreen(pixel(in: sfImg, x: Int(sfGeom.cameraRect.midX), y: Int(sfGeom.cameraRect.midY))))
    #expect(sfGeom.screenRect.midY < sfGeom.cameraRect.midY)

    let cfGeom = SplitStageGeometry.solve(
      canvasSize: portrait, stageRect: portraitStage,
      screenSourceSize: CGSize(width: 640, height: 360), cameraSourceSize: CGSize(width: 640, height: 360),
      cameraShare: 0.34, cameraFirst: true, isHiddenBackground: false, cornerRadiusRef1080: portraitVisibleComp.cornerRadius
    )
    let cfSpec = SceneRenderSpec(
      canvasSize: portrait, layout: portraitLayout,
      cameraTransform: CameraTransform(mirrored: false, bubble: nil, restingLayout: .splitCameraFirst),
      composition: portraitVisibleComp
    )
    let cfImg = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: cfSpec))
    #expect(try isGreen(pixel(in: cfImg, x: Int(cfGeom.cameraRect.midX), y: Int(cfGeom.cameraRect.midY))))
    #expect(try isBlue(pixel(in: cfImg, x: Int(cfGeom.screenRect.midX), y: Int(cfGeom.screenRect.midY))))
    #expect(cfGeom.cameraRect.midY < cfGeom.screenRect.midY)

    // Portrait Hidden fills edge-to-edge with zero gap.
    let portraitHiddenComp = CompositionSettings(
      aspectPreset: .portrait9x16, background: .hidden, padding: 0, cornerRadius: 0, shadowRadius: 0, shadowOpacity: 0, layoutVersion: 2
    )
    let hiddenGeom = SplitStageGeometry.solve(
      canvasSize: portrait, stageRect: CGRect(origin: .zero, size: portrait),
      screenSourceSize: CGSize(width: 640, height: 360), cameraSourceSize: CGSize(width: 640, height: 360),
      cameraShare: 0.30, cameraFirst: false, isHiddenBackground: true, cornerRadiusRef1080: 0
    )
    let hiddenSpec = SceneRenderSpec(
      canvasSize: portrait, layout: portraitLayout,
      cameraTransform: CameraTransform(mirrored: false, bubble: nil, restingLayout: .splitScreenFirst),
      composition: portraitHiddenComp
    )
    let hiddenImg = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: hiddenSpec))
    #expect(try isBlue(pixel(in: hiddenImg, x: 180, y: 2)))
    #expect(try isBlue(pixel(in: hiddenImg, x: 180, y: Int(hiddenGeom.screenRect.maxY) - 2)))
    #expect(try isGreen(pixel(in: hiddenImg, x: 180, y: Int(hiddenGeom.cameraRect.minY) + 2)))
    #expect(try isGreen(pixel(in: hiddenImg, x: 180, y: 637)))

    // 3. Universal Split Edges: splitShape = .circle, .rectangle, and legacy nil (defaultCircle does NOT render a circle in Split).
    let edgeCanvas = CGSize(width: 640, height: 360)
    let edgeComp = CompositionSettings(
      aspectPreset: .original,
      background: .solid(hex: "#FF0000"),
      padding: 0.05,
      cornerRadius: 18,
      shadowRadius: 0,
      shadowOpacity: 0,
      layoutVersion: 2,
      splitCameraShare: 0.35
    )
    let edgeGeom = SplitStageGeometry.solve(
      canvasSize: edgeCanvas,
      stageRect: edgeComp.stageRect(in: edgeCanvas),
      screenSourceSize: CGSize(width: 640, height: 360),
      cameraSourceSize: CGSize(width: 640, height: 360),
      cameraShare: 0.35,
      cameraFirst: false,
      isHiddenBackground: false,
      cornerRadiusRef1080: edgeComp.cornerRadius
    )
    let edgeLayout = try FrameLayout(canvas: edgeCanvas, orientation: .horizontal, screenFraction: 0.65, cameraEnabled: true)

    func renderSplitEdge(_ style: CameraOverlayStyle) throws -> CGImage {
      let spec = SceneRenderSpec(
        canvasSize: edgeCanvas,
        layout: edgeLayout,
        cameraTransform: CameraTransform(mirrored: false, bubble: nil, overlayStyle: style, restingLayout: .splitScreenFirst),
        composition: edgeComp
      )
      return try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: spec))
    }

    let circleSplitImg = try renderSplitEdge(CameraOverlayStyle(shape: .circle, splitShape: .circle))
    let rectSplitImg = try renderSplitEdge(CameraOverlayStyle(shape: .circle, splitShape: .rectangle))
    let legacyDefaultCircleSplitImg = try renderSplitEdge(.defaultCircle) // shape == .circle, splitShape == nil

    // Center of camera card is GREEN in all three.
    #expect(try isGreen(pixel(in: circleSplitImg, x: Int(edgeGeom.cameraRect.midX), y: Int(edgeGeom.cameraRect.midY))))
    #expect(try isGreen(pixel(in: rectSplitImg, x: Int(edgeGeom.cameraRect.midX), y: Int(edgeGeom.cameraRect.midY))))
    #expect(try isGreen(pixel(in: legacyDefaultCircleSplitImg, x: Int(edgeGeom.cameraRect.midX), y: Int(edgeGeom.cameraRect.midY))))

    // Corner inside inscribed circle bounding box (distance from center > radius, inside rounded-rect interior):
    let camRect = edgeGeom.cameraRect
    let minDim = min(camRect.width, camRect.height)
    let circleBox = CGRect(
      x: camRect.midX - minDim * 0.5,
      y: camRect.midY - minDim * 0.5,
      width: minDim,
      height: minDim
    )
    // Sample a point near the corner of the inscribed circle square (outside circle, inside rounded card!).
    let circleCornerX = Int((circleBox.minX + 8).rounded())
    let circleCornerY = Int((circleBox.minY + 8).rounded())
    #expect(try isRed(pixel(in: circleSplitImg, x: circleCornerX, y: circleCornerY)))
    #expect(try isGreen(pixel(in: rectSplitImg, x: circleCornerX, y: circleCornerY)))
    #expect(try isGreen(pixel(in: legacyDefaultCircleSplitImg, x: circleCornerX, y: circleCornerY)))

    // Extreme square corner of camera card: RED backdrop on circle & rounded-default, GREEN on rectangle!
    let extremeCornerX = Int((camRect.minX + 1).rounded())
    let extremeCornerY = Int((camRect.minY + 1).rounded())
    #expect(try isRed(pixel(in: circleSplitImg, x: extremeCornerX, y: extremeCornerY)))
    #expect(try isGreen(pixel(in: rectSplitImg, x: extremeCornerX, y: extremeCornerY)))

    // 4. Floating automatic shadow over visible Studio Off-White backdrop.
    let floatShadowComp = CompositionSettings(
      aspectPreset: .portrait9x16,
      background: .solid(hex: "#F8FAFC"),
      padding: 0.05,
      cornerRadius: 18,
      shadowRadius: 0,
      shadowOpacity: 0,
      layoutVersion: 2
    )
    let floatBubble = CameraBubble(size: 0.36, x: 0.5, y: 0.84)
    let floatCam = CameraTransform(
      mirrored: false,
      bubble: floatBubble,
      overlayStyle: .defaultCircle, // explicit shadow == .none, relies on automaticShadowOverBackdrop
      restingLayout: .floating,
      savedFloatingBubble: floatBubble
    )
    let floatShadowSpec = SceneRenderSpec(
      canvasSize: portrait,
      layout: portraitLayout,
      cameraTransform: floatCam,
      composition: floatShadowComp
    )
    let floatShadowImg = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: floatShadowSpec))
    let bubbleFrame = CameraPlacementGeometry.overlayFrame(for: floatBubble, style: .defaultCircle, in: portrait)
    let cleanWhiteMargin = try pixel(in: floatShadowImg, x: 10, y: 630)
    let belowCircle = try pixel(in: floatShadowImg, x: Int(bubbleFrame.midX), y: min(635, Int(bubbleFrame.maxY) + 4))
    #expect(luminance(belowCircle) < luminance(cleanWhiteMargin) - 10.0)

    // 5. Split <-> Split Flip midpoint fade-through renders pure backdrop at progress == 0.5.
    let flipComp = CompositionSettings(
      background: .solid(hex: "#EE22CC"),
      padding: 0.05,
      cornerRadius: 18,
      shadowRadius: 16,
      shadowOpacity: 0.45,
      layoutVersion: 2,
      splitCameraShare: 0.30
    )
    let flipCam = CameraTransform(
      mirrored: false,
      bubble: nil,
      zoomCoordination: CameraZoomCoordination(zoomedLayout: .splitCameraFirst),
      restingLayout: .splitScreenFirst
    )
    let flipMidSpec = SceneRenderSpec(
      canvasSize: edgeCanvas,
      layout: edgeLayout,
      cameraTransform: flipCam,
      composition: flipComp,
      zoomState: ZoomFrameState(viewport: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), progress: 0.5, scale: 1.5, focusPoint: CGPoint(x: 0.5, y: 0.5))
    )
    let flipMidImg = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: flipMidSpec))
    for pt in [(10, 10), (200, 180), (320, 180), (500, 180), (620, 340)] {
      let px = try pixel(in: flipMidImg, x: pt.0, y: pt.1)
      #expect(px[0] > 215 && px[1] < 55 && px[2] > 180, "Expected pure magenta backdrop at \(pt), got \(px)")
    }

    // 6. zoomsEnabled == false produces byte-for-byte pixel-identical output to resting state despite 2.0x screenZoom + coordination.
    let patternScreen = try makeAspectTestPattern(size: CGSize(width: 640, height: 360))
    let zoomedViewport = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
    let activeZoomState = ZoomFrameState(viewport: zoomedViewport, progress: 1.0, scale: 2.0, focusPoint: CGPoint(x: 0.5, y: 0.5))

    let gateCases: [CameraTransform] = [
      CameraTransform(
        mirrored: false,
        bubble: CameraBubble(size: 0.34, x: 0.90, y: 0.88),
        zoomCoordination: CameraZoomCoordination(mode: .shrink, zoomedSize: 0.16, zoomedOpacity: 0.6, zoomedLayout: .floating),
        restingLayout: .floating,
        savedFloatingBubble: CameraBubble(size: 0.34, x: 0.90, y: 0.88)
      ),
      CameraTransform(
        mirrored: false,
        bubble: nil,
        zoomCoordination: CameraZoomCoordination(zoomedLayout: .splitCameraFirst),
        restingLayout: .splitScreenFirst
      ),
    ]
    for cam in gateCases {
      let restingSpec = SceneRenderSpec(
        canvasSize: edgeCanvas,
        layout: edgeLayout,
        cameraTransform: cam,
        screenZoom: .full,
        composition: flipComp,
        zoomState: .resting,
        zoomsEnabled: true,
        previewZoomTarget: false
      )
      let disabledSpec = SceneRenderSpec(
        canvasSize: edgeCanvas,
        layout: edgeLayout,
        cameraTransform: cam,
        screenZoom: ScreenZoomCrop(normalizedRect: zoomedViewport),
        composition: flipComp,
        zoomState: activeZoomState,
        zoomsEnabled: false,
        previewZoomTarget: true
      )
      let restingImg = try #require(compositor.renderCGImage(screenImage: patternScreen, cameraImage: camera16x9, spec: restingSpec))
      let disabledImg = try #require(compositor.renderCGImage(screenImage: patternScreen, cameraImage: camera16x9, spec: disabledSpec))
      #expect(pixelBytes(of: restingImg) == pixelBytes(of: disabledImg))
    }

    // 7. Legacy v1 (layoutVersion == nil) split renders identically to v1 contiguous expectations.
    let v1Canvas = CGSize(width: 600, height: 400)
    let v1Layout = try FrameLayout(canvas: v1Canvas, orientation: .horizontal, screenFraction: 0.60, cameraEnabled: true)
    let v1Spec = SceneRenderSpec(
      canvasSize: v1Canvas,
      layout: v1Layout,
      cameraTransform: CameraTransform(mirrored: false, bubble: nil),
      composition: .default
    )
    let v1Img = try #require(compositor.renderCGImage(screenImage: screen16x9, cameraImage: camera16x9, spec: v1Spec))
    #expect(try isBlue(pixel(in: v1Img, x: 2, y: 2)))
    #expect(try isBlue(pixel(in: v1Img, x: 358, y: 200)))
    #expect(try isGreen(pixel(in: v1Img, x: 362, y: 200)))
    #expect(try isGreen(pixel(in: v1Img, x: 597, y: 397)))
  }

  // MARK: - End-to-End Balanced v2 Reopen & 720p MP4 Export

  @Test("Balanced v2 portrait split with Sonoma Meadow, zoom swap, and zoomsEnabled=false persists across reopen and exports valid 720x1280 MP4 without mutating media")
  func balancedV2ReopenAndMP4Export() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-BalancedV2Export-\(UUID().uuidString)", isDirectory: true)
    let pkgURL = tempDir.appendingPathComponent("BalancedPortrait.afstudio", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let (package, initialManifest) = try await SyntheticTakeGenerator.createTake(
      in: pkgURL,
      title: "BalancedPortrait",
      orientation: .horizontal,
      screenFraction: 0.70,
      cameraEnabled: true,
      durationSeconds: 2.0,
      fps: 30,
      flashTimes: []
    )

    // Snapshot original source media bytes for strict byte-for-byte immutability check.
    let screenOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("screen.mov"))
    let cameraOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("camera.mov"))
    let micOriginal = try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("mic.m4a"))

    var manifest = initialManifest
    let comp = CompositionSettings(
      aspectPreset: .portrait9x16,
      background: .wallpaper(.default), // Sonoma Meadow
      padding: 0.05,
      cornerRadius: 18,
      shadowRadius: 28,
      shadowOpacity: 0.45,
      layoutVersion: 2,
      splitCameraShare: 0.34
    )
    let cameraTransform = CameraTransform(
      mirrored: true,
      scale: 1.0,
      panX: 0,
      panY: 0,
      bubble: nil,
      overlayStyle: CameraOverlayStyle(shape: .circle, cornerRadius: 0.20, splitShape: .roundedRectangle),
      sourceCrop: .full,
      zoomCoordination: CameraZoomCoordination(zoomedLayout: .splitCameraFirst),
      restingLayout: .splitScreenFirst,
      savedFloatingBubble: CameraBubble(size: 0.28, x: 0.5, y: 0.85)
    )
    let zoomSegment = ZoomSegment(
      startTime: 0.4,
      endTime: 1.4,
      strength: 1.9,
      focusX: 0.5,
      focusY: 0.5,
      easeDuration: 0.15
    )

    manifest.cameraTransform = cameraTransform
    manifest.aspectPolicy = .containWithBackground
    manifest.zoomsEnabled = true
    manifest.saveComposition(comp)
    manifest.saveZoomSegments([zoomSegment])
    try package.saveManifest(manifest)

    // Reopen fresh from disk and assert exact persistence.
    let reopenedPackage = ProjectPackage(rootURL: pkgURL)
    let reopened = try reopenedPackage.loadManifest()
    #expect(reopened.loadComposition() == comp)
    #expect(reopened.loadComposition().layoutVersion == 2)
    #expect(reopened.loadComposition().background == .wallpaper(.default))
    #expect(abs(reopened.loadComposition().resolvedSplitCameraShare - 0.34) < 1e-6)
    #expect(reopened.cameraTransform == cameraTransform)
    #expect(reopened.cameraTransform.restingLayout == .splitScreenFirst)
    #expect(reopened.cameraTransform.zoomCoordination.zoomedLayout == .splitCameraFirst)
    #expect(reopened.cameraTransform.overlayStyle.splitShape == .roundedRectangle)
    #expect(reopened.resolvedZoomsEnabled == true)

    let timeline = reopened.loadTimeline()
    let mappedZooms = timeline.mappedZoomSegments(from: reopened.loadZoomSegments())
    let callbacks = FrameEvaluationCallbacks(
      screenZoomAtOutputTime: { t in
        ScreenZoomCrop(normalizedRect: ZoomEvaluator.normalizedViewport(at: t, segments: mappedZooms))
      }
    )

    let engine = ExportEngine()
    let previewSize = try await previewRenderSize(
      engine: engine,
      package: reopenedPackage,
      manifest: reopened,
      callbacks: callbacks
    )
    #expect(previewSize == CGSize(width: 1080, height: 1920))

    // Pass 1: Export 720p MP4 with zoomsEnabled == true.
    let export1 = try await engine.export(
      package: reopenedPackage,
      manifest: reopened,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30, outputFileName: "BalancedV2ZoomOn"),
      callbacks: callbacks
    )
    #expect(FileManager.default.fileExists(atPath: export1.outputURL.path))
    #expect(export1.fileSizeBytes > 5_000)

    let asset1 = AVURLAsset(url: export1.outputURL)
    let videoTrack = try #require(try await asset1.loadTracks(withMediaType: .video).first)
    let audioTrack = try #require(try await asset1.loadTracks(withMediaType: .audio).first)
    let naturalSize = try await videoTrack.load(.naturalSize)
    #expect(Int(naturalSize.width.rounded()) == 720)
    #expect(Int(naturalSize.height.rounded()) == 1280)
    #expect(Int(naturalSize.width.rounded()) % 2 == 0)
    #expect(Int(naturalSize.height.rounded()) % 2 == 0)

    // Confirm H.264 video and AAC audio codec subtypes.
    let videoDescs = try await videoTrack.load(.formatDescriptions)
    let audioDescs = try await audioTrack.load(.formatDescriptions)
    #expect(videoDescs.contains { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_H264 })
    #expect(audioDescs.contains { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC })

    let restingFrame1 = try await SyntheticScreenRecorder.extractFrame(from: export1.outputURL, at: 0.10)
    let zoomedFrame1 = try await SyntheticScreenRecorder.extractFrame(from: export1.outputURL, at: 0.90)
    #expect(restingFrame1.width == 720 && restingFrame1.height == 1280)
    #expect(zoomedFrame1.width == 720 && zoomedFrame1.height == 1280)

    // Compare exported top margin backdrop against rendered preview Sonoma Meadow backdrop at 720x1280.
    let exportCanvas = CGSize(width: 720, height: 1280)
    let previewCompositor = SceneCompositor()
    let expectedBackdropCI = CompositionRenderer.renderBackground(
      settings: comp,
      canvasSize: exportCanvas,
      packageRootURL: nil
    )
    let expectedBackdropCG = try #require(
      previewCompositor.ciContext.createCGImage(expectedBackdropCI, from: CGRect(origin: .zero, size: exportCanvas))
    )
    let topMarginBand = CGRect(x: 40, y: 4, width: 640, height: 24)
    let backdropError = try meanAbsRGBDiff(restingFrame1, expectedBackdropCG, in: topMarginBand)
    #expect(backdropError < 14.0, "Exported Sonoma Meadow top margin diverged from preview backdrop (MAE=\(backdropError))")

    // Solve expected resting split card rects on 720x1280 (screen = 1344x1080 -> 1.244 aspect from SyntheticTakeGenerator 0.70*1920 x 1080).
    let stage720 = comp.stageRect(in: exportCanvas)
    let screenSrcSize = CGSize(width: 1920 * 0.70, height: 1080)
    let restingSplit = SplitStageGeometry.solve(
      canvasSize: exportCanvas,
      stageRect: stage720,
      screenSourceSize: screenSrcSize,
      cameraSourceSize: CGSize(width: 640, height: 480),
      cameraShare: 0.34,
      cameraFirst: false,
      isHiddenBackground: false,
      cornerRadiusRef1080: comp.cornerRadius
    )
    // Verify screen card (top) vs camera card (bottom) render expected source content and swap at zoomed (0.90s).
    let topCardProbe = restingSplit.screenRect.insetBy(dx: 40, dy: 40)
    let bottomCardProbe = restingSplit.cameraRect.insetBy(dx: 40, dy: 40)
    #expect(try meanAbsRGBDiff(restingFrame1, zoomedFrame1, in: topCardProbe) > 15.0)
    #expect(try meanAbsRGBDiff(restingFrame1, zoomedFrame1, in: bottomCardProbe) > 15.0)

    // In restingFrame1, the centered chartreuse marker circle of synthetic camera.mov sits inside restingSplit.cameraRect.
    let camCenterPx = try pixel(
      in: restingFrame1,
      x: Int(restingSplit.cameraRect.midX.rounded()),
      y: Int(restingSplit.cameraRect.midY.rounded())
    )
    #expect(camCenterPx[0] > 150 && camCenterPx[1] > 180 && camCenterPx[2] < 120, "Expected synthetic camera chartreuse center in bottom card, got \(camCenterPx)")

    // In zoomedFrame1 (splitCameraFirst), the chartreuse camera center moves to the top camera card!
    let flippedSplit = SplitStageGeometry.solve(
      canvasSize: exportCanvas,
      stageRect: stage720,
      screenSourceSize: screenSrcSize,
      cameraSourceSize: CGSize(width: 640, height: 480),
      cameraShare: 0.34,
      cameraFirst: true,
      isHiddenBackground: false,
      cornerRadiusRef1080: comp.cornerRadius
    )
    let flippedCamCenterPx = try pixel(
      in: zoomedFrame1,
      x: Int(flippedSplit.cameraRect.midX.rounded()),
      y: Int(flippedSplit.cameraRect.midY.rounded())
    )
    #expect(flippedCamCenterPx[0] > 150 && flippedCamCenterPx[1] > 180 && flippedCamCenterPx[2] < 120, "Expected flipped camera chartreuse center in top card, got \(flippedCamCenterPx)")

    // Verify top uncropped screen card in restingFrame1 matches direct SceneCompositor preview rendering closely.
    let rawScreenFrame = try await SyntheticScreenRecorder.extractFrame(
      from: package.mediaDirectoryURL.appendingPathComponent("screen.mov"),
      at: 0.10
    )
    let rawCameraFrame = try await SyntheticScreenRecorder.extractFrame(
      from: package.mediaDirectoryURL.appendingPathComponent("camera.mov"),
      at: 0.10
    )
    let previewLayout = try FrameLayout(canvas: exportCanvas, orientation: .vertical, screenFraction: 0.60, cameraEnabled: true)
    let previewSpec = SceneRenderSpec(
      canvasSize: exportCanvas,
      layout: previewLayout,
      cameraTransform: cameraTransform,
      screenZoom: .full,
      aspectPolicy: .containWithBackground,
      composition: comp,
      zoomState: .resting,
      zoomsEnabled: true
    )
    let expectedPreviewCG = try #require(
      previewCompositor.renderCGImage(
        screenImage: CIImage(cgImage: rawScreenFrame),
        cameraImage: CIImage(cgImage: rawCameraFrame),
        spec: previewSpec
      )
    )
    let screenPreviewError = try meanAbsRGBDiff(restingFrame1, expectedPreviewCG, in: topCardProbe)
    let cameraPreviewError = try meanAbsRGBDiff(restingFrame1, expectedPreviewCG, in: bottomCardProbe)
    #expect(screenPreviewError < 18.0, "Exported screen card diverged from preview (MAE=\(screenPreviewError))")
    #expect(cameraPreviewError < 18.0, "Exported camera card diverged from preview (MAE=\(cameraPreviewError))")

    // Pass 2: Set zoomsEnabled = false, save & reopen, verify persistence & export stays un-zoomed / un-flipped at 0.90s!
    var manifestNoZoom = reopened
    manifestNoZoom.zoomsEnabled = false
    manifestNoZoom.bumpRevision()
    try reopenedPackage.saveManifest(manifestNoZoom)

    let reopenedNoZoom = try ProjectPackage(rootURL: pkgURL).loadManifest()
    #expect(reopenedNoZoom.zoomsEnabled == false)
    #expect(reopenedNoZoom.resolvedZoomsEnabled == false)
    #expect(reopenedNoZoom.loadZoomSegments().count == 1) // segments preserved on timeline

    let export2 = try await engine.export(
      package: reopenedPackage,
      manifest: reopenedNoZoom,
      request: ExportRequest(resolution: .p720, quality: .standard, format: .mp4, fps: 30, outputFileName: "BalancedV2ZoomOff"),
      callbacks: callbacks
    )
    #expect(FileManager.default.fileExists(atPath: export2.outputURL.path))

    let frame2At90 = try await SyntheticScreenRecorder.extractFrame(from: export2.outputURL, at: 0.90)
    #expect(frame2At90.width == 720 && frame2At90.height == 1280)
    // At 0.90s with zoomsEnabled=false, top and bottom cards stay un-swapped (far from Pass 1's flipped 0.90s frame!).
    #expect(try meanAbsRGBDiff(zoomedFrame1, frame2At90, in: topCardProbe) > 15.0)
    #expect(try meanAbsRGBDiff(zoomedFrame1, frame2At90, in: bottomCardProbe) > 15.0)

    // Verify original media files remain byte-for-byte untouched.
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("screen.mov")) == screenOriginal)
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("camera.mov")) == cameraOriginal)
    #expect(try Data(contentsOf: package.mediaDirectoryURL.appendingPathComponent("mic.m4a")) == micOriginal)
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

  private func sRGBColor(r: CGFloat, g: CGFloat, b: CGFloat) -> CIColor {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    return CIColor(red: r, green: g, blue: b, alpha: 1.0, colorSpace: cs)
      ?? CIColor(red: r, green: g, blue: b, alpha: 1.0)
  }

  private func solidImage(r: CGFloat, g: CGFloat, b: CGFloat, size: CGSize) -> CIImage {
    CIImage(color: sRGBColor(r: r, g: g, b: b)).cropped(to: CGRect(origin: .zero, size: size))
  }

  /// Creates a 16:9 pattern: left quarter RED, right quarter BLUE, center half GREEN with a centered 1:1 WHITE circle.
  private func makeAspectTestPattern(size: CGSize) throws -> CIImage {
    let w = Int(size.width)
    let h = Int(size.height)
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = try #require(
      CGContext(
        data: nil,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    )
    let q = CGFloat(w) * 0.25
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: q, height: CGFloat(h)))
    ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: q, y: 0, width: q * 2, height: CGFloat(h)))
    ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    ctx.fill(CGRect(x: q * 3, y: 0, width: q, height: CGFloat(h)))
    let radius = min(CGFloat(w), CGFloat(h)) * 0.16
    ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    ctx.fillEllipse(
      in: CGRect(
        x: CGFloat(w) * 0.5 - radius,
        y: CGFloat(h) * 0.5 - radius,
        width: radius * 2,
        height: radius * 2
      )
    )
    let cg = try #require(ctx.makeImage())
    return CIImage(cgImage: cg)
  }

  private func whitePixelBoundingBox(in image: CGImage) throws -> CGRect {
    let bytes = pixelBytes(of: image)
    let w = image.width
    let h = image.height
    var minX = w
    var maxX = -1
    var minY = h
    var maxY = -1
    for y in 0..<h {
      for x in 0..<w {
        let idx = (y * w + x) * 4
        if bytes[idx] > 235 && bytes[idx + 1] > 235 && bytes[idx + 2] > 235 {
          minX = min(minX, x)
          maxX = max(maxX, x)
          minY = min(minY, y)
          maxY = max(maxY, y)
        }
      }
    }
    try #require(maxX >= minX && maxY >= minY)
    return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
  }

  private struct ColorStats {
    let meanLuminance: Double
    let rgbStdDev: Double
    let maxChannelSpread: Double
    let quadrantMeans: [(Double, Double, Double)]
  }

  private func imageColorStats(_ image: CGImage) -> ColorStats {
    let bytes = pixelBytes(of: image)
    let w = image.width
    let h = image.height
    let halfW = max(1, w / 2)
    let halfH = max(1, h / 2)

    var minR = 255.0, maxR = 0.0
    var minG = 255.0, maxG = 0.0
    var minB = 255.0, maxB = 0.0
    var sumLum = 0.0
    var sumR = 0.0, sumG = 0.0, sumB = 0.0
    var sumR2 = 0.0, sumG2 = 0.0, sumB2 = 0.0
    var count = 0.0

    var qSums = [(0.0, 0.0, 0.0), (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), (0.0, 0.0, 0.0)]
    var qCounts = [0.0, 0.0, 0.0, 0.0]

    for y in stride(from: 0, to: h, by: 2) {
      for x in stride(from: 0, to: w, by: 2) {
        let i = (y * w + x) * 4
        let r = Double(bytes[i])
        let g = Double(bytes[i + 1])
        let b = Double(bytes[i + 2])
        minR = min(minR, r); maxR = max(maxR, r)
        minG = min(minG, g); maxG = max(maxG, g)
        minB = min(minB, b); maxB = max(maxB, b)
        sumLum += 0.2126 * r + 0.7152 * g + 0.0722 * b
        sumR += r; sumG += g; sumB += b
        sumR2 += r * r; sumG2 += g * g; sumB2 += b * b
        count += 1.0

        let q = (y >= halfH ? 2 : 0) + (x >= halfW ? 1 : 0)
        qSums[q] = (qSums[q].0 + r, qSums[q].1 + g, qSums[q].2 + b)
        qCounts[q] += 1.0
      }
    }

    let n = max(1.0, count)
    let varR = max(0, sumR2 / n - pow(sumR / n, 2))
    let varG = max(0, sumG2 / n - pow(sumG / n, 2))
    let varB = max(0, sumB2 / n - pow(sumB / n, 2))
    let stdDev = sqrt((varR + varG + varB) / 3.0)
    let spread = max(maxR - minR, max(maxG - minG, maxB - minB))
    let qMeans = (0..<4).map { idx -> (Double, Double, Double) in
      let c = max(1.0, qCounts[idx])
      return (qSums[idx].0 / c, qSums[idx].1 / c, qSums[idx].2 / c)
    }
    return ColorStats(meanLuminance: sumLum / n, rgbStdDev: stdDev, maxChannelSpread: spread, quadrantMeans: qMeans)
  }

  private func quadrantDistance(_ a: [(Double, Double, Double)], _ b: [(Double, Double, Double)]) -> Double {
    var total = 0.0
    for i in 0..<min(a.count, b.count) {
      total += abs(a[i].0 - b[i].0) + abs(a[i].1 - b[i].1) + abs(a[i].2 - b[i].2)
    }
    return total / Double(max(1, min(a.count, b.count) * 3))
  }

  private func milliseconds(_ duration: Duration) -> String {
    let comps = duration.components
    let ms = Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) / 1_000_000_000_000_000.0
    return String(format: "%.2f", ms)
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

  private func luminance(_ rgba: [UInt8]) -> Double {
    guard rgba.count >= 3 else { return 0 }
    return 0.2126 * Double(rgba[0]) + 0.7152 * Double(rgba[1]) + 0.0722 * Double(rgba[2])
  }

  private func isRed(_ rgba: [UInt8]) -> Bool {
    rgba.count >= 3 && rgba[0] > 210 && rgba[1] < 45 && rgba[2] < 45
  }

  private func isGreen(_ rgba: [UInt8]) -> Bool {
    rgba.count >= 3 && rgba[1] > 210 && rgba[0] < 45 && rgba[2] < 45
  }

  private func isBlue(_ rgba: [UInt8]) -> Bool {
    rgba.count >= 3 && rgba[2] > 210 && rgba[0] < 45 && rgba[1] < 45
  }
}
