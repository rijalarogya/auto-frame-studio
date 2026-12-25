import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("Balanced Split, Backdrop Presets & Stage Layout Transitions")
struct SplitAndBackdropTests {

  // MARK: - CaptureSnapshot CaptureMode Persistence & Legacy Inference

  @Test("CaptureSnapshot persists explicit captureMode and infers legacy captureMode accurately")
  func captureModePersistenceAndLegacyInference() throws {
    let primary = DisplayDescriptor(
      id: 1,
      name: "Built-in Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )
    let secondary = DisplayDescriptor(
      id: 2,
      name: "External Studio",
      bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
      visibleBounds: CGRect(x: -1920, y: 25, width: 1920, height: 1055),
      scale: 2.0,
      isPrimary: false
    )

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    // 1. Explicit captureMode round-trips cleanly for all cases, overriding geometry heuristics.
    for mode in CaptureMode.allCases {
      let snapshot = CaptureSnapshot(
        canvas: CGSize(width: 1920, height: 1080),
        orientation: .horizontal,
        screenFraction: 0.70,
        cameraEnabled: true,
        display: primary,
        guide: CGRect(x: 120, y: 90, width: 960, height: 540),
        sourceRect: CGRect(x: 0, y: 0, width: 960, height: 540),
        captureScale: 2.0,
        fps: 30,
        durationSeconds: 3.0,
        captureMode: mode
      )
      let encoded = try encoder.encode(snapshot)
      let decoded = try decoder.decode(CaptureSnapshot.self, from: encoded)
      #expect(decoded.captureMode == mode)
      #expect(decoded.resolvedCaptureMode == mode)
    }

    // Helper: encodes a snapshot and deletes "captureMode" to simulate legacy Build-21 JSON.
    func decodeLegacySnapshot(
      display: DisplayDescriptor,
      guide: CGRect,
      sourceRect: CGRect
    ) throws -> CaptureSnapshot {
      let snapshot = CaptureSnapshot(
        canvas: CGSize(width: 1920, height: 1080),
        orientation: .horizontal,
        screenFraction: 0.65,
        cameraEnabled: true,
        display: display,
        guide: guide,
        sourceRect: sourceRect,
        captureScale: display.scale,
        fps: 30,
        durationSeconds: 2.0,
        captureMode: .window
      )
      let data = try encoder.encode(snapshot)
      var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      object.removeValue(forKey: "captureMode")
      let legacyData = try JSONSerialization.data(withJSONObject: object)
      let decoded = try decoder.decode(CaptureSnapshot.self, from: legacyData)
      #expect(decoded.captureMode == nil)
      return decoded
    }

    // 2. Legacy Auto Frame inference: sourceRect origin offset (> 1pt in X, Y, or both).
    let autoFrameBoth = try decodeLegacySnapshot(
      display: primary,
      guide: CGRect(x: 120, y: 80, width: 960, height: 640),
      sourceRect: CGRect(x: 120, y: 80, width: 960, height: 640)
    )
    #expect(autoFrameBoth.resolvedCaptureMode == .autoFrame)

    let autoFrameXOnly = try decodeLegacySnapshot(
      display: primary,
      guide: CGRect(x: 10, y: 0, width: 1000, height: 982),
      sourceRect: CGRect(x: 1.5, y: 0, width: 1000, height: 982)
    )
    #expect(autoFrameXOnly.resolvedCaptureMode == .autoFrame)

    let autoFrameYOnly = try decodeLegacySnapshot(
      display: primary,
      guide: CGRect(x: 0, y: 38, width: 1512, height: 904),
      sourceRect: CGRect(x: 0, y: 38, width: 1512, height: 904)
    )
    #expect(autoFrameYOnly.resolvedCaptureMode == .autoFrame)

    // 3. Legacy Entire Screen inference: sourceRect origin == (0,0) and guide ≈ display.bounds (±1pt).
    let entirePrimary = try decodeLegacySnapshot(
      display: primary,
      guide: primary.bounds,
      sourceRect: CGRect(origin: .zero, size: primary.bounds.size)
    )
    #expect(entirePrimary.resolvedCaptureMode == .entireScreen)

    let entireWithTolerance = try decodeLegacySnapshot(
      display: primary,
      guide: CGRect(x: 0.5, y: -0.5, width: 1511.2, height: 982.8),
      sourceRect: CGRect(x: 0.5, y: 0.5, width: 1511.2, height: 982.8)
    )
    #expect(entireWithTolerance.resolvedCaptureMode == .entireScreen)

    let entireSecondary = try decodeLegacySnapshot(
      display: secondary,
      guide: secondary.bounds,
      sourceRect: CGRect(origin: .zero, size: secondary.bounds.size)
    )
    #expect(entireSecondary.resolvedCaptureMode == .entireScreen)

    // 4. Legacy Window inference: sourceRect origin == (0,0) and guide smaller than display.bounds.
    let windowCentered = try decodeLegacySnapshot(
      display: primary,
      guide: CGRect(x: 160, y: 120, width: 1100, height: 740),
      sourceRect: CGRect(x: 0, y: 0, width: 1100, height: 740)
    )
    #expect(windowCentered.resolvedCaptureMode == .window)

    let windowAtOrigin = try decodeLegacySnapshot(
      display: primary,
      guide: CGRect(x: 0, y: 0, width: 1200, height: 800),
      sourceRect: CGRect(x: 0, y: 0, width: 1200, height: 800)
    )
    #expect(windowAtOrigin.resolvedCaptureMode == .window)
  }

  // MARK: - CameraTransform 10-Field Codable & Pan Preservation

  @Test("CameraTransform round-trips all 10 fields, decodes legacy JSON cleanly, and preserves every field in panned(by:overflow:)")
  func cameraTransformCodableAndPanPreservation() throws {
    let bubble = CameraBubble(size: 0.31, x: 0.84, y: 0.72)
    let savedBubble = CameraBubble(size: 0.26, x: 0.14, y: 0.88)
    let overlayStyle = CameraOverlayStyle(
      shape: .roundedRectangle,
      cornerRadius: 0.24,
      border: CameraBorderStyle(width: 6, colorHex: "#C8E94A", opacity: 0.9),
      shadow: CameraShadowStyle(radius: 18, opacity: 0.45, offsetY: 10),
      splitShape: .circle
    )
    let sourceCrop = CameraSourceCrop(x: 0.12, y: 0.16, width: 0.62, height: 0.68, aspect: .landscape4x3)
    let zoomCoordination = CameraZoomCoordination(
      mode: .customZoomed,
      zoomedSize: 0.19,
      zoomedX: 0.08,
      zoomedY: 0.90,
      zoomedOpacity: 0.82,
      zoomedLayout: .hidden
    )

    let full = CameraTransform(
      mirrored: false,
      scale: 1.75,
      panX: -0.22,
      panY: 0.18,
      bubble: bubble,
      overlayStyle: overlayStyle,
      sourceCrop: sourceCrop,
      zoomCoordination: zoomCoordination,
      restingLayout: .splitCameraFirst,
      savedFloatingBubble: savedBubble
    )

    // 1. Full 10-field JSON round-trip.
    let encoded = try JSONEncoder().encode(full)
    let decoded = try JSONDecoder().decode(CameraTransform.self, from: encoded)
    #expect(decoded == full)
    #expect(decoded.bubble == bubble)
    #expect(decoded.restingLayout == .splitCameraFirst)
    #expect(decoded.resolvedRestingLayout == .splitCameraFirst)
    #expect(decoded.savedFloatingBubble == savedBubble)
    #expect(decoded.overlayStyle == overlayStyle)
    #expect(decoded.overlayStyle.splitShape == .circle)
    #expect(decoded.sourceCrop == sourceCrop)
    #expect(decoded.zoomCoordination == zoomCoordination)
    #expect(decoded.zoomCoordination.zoomedLayout == .hidden)
    #expect(decoded.mirrored == false)
    #expect(decoded.scale == 1.75)
    #expect(decoded.panX == -0.22)
    #expect(decoded.panY == 0.18)

    // 2. Legacy JSON missing restingLayout, savedFloatingBubble, splitShape, zoomedLayout.
    let legacyFloatingJSON = Data(
      #"""
      {
        "mirrored": true,
        "scale": 1.2,
        "panX": 0.05,
        "panY": -0.05,
        "bubble": { "size": 0.28, "x": 0.92, "y": 0.90 },
        "overlayStyle": { "shape": "circle", "cornerRadius": 0.18 },
        "zoomCoordination": { "mode": "shrink", "zoomedSize": 0.20, "zoomedOpacity": 0.9 }
      }
      """#.utf8
    )
    let legacyFloating = try JSONDecoder().decode(CameraTransform.self, from: legacyFloatingJSON)
    #expect(legacyFloating.restingLayout == nil)
    #expect(legacyFloating.savedFloatingBubble == nil)
    #expect(legacyFloating.overlayStyle.splitShape == nil)
    #expect(legacyFloating.zoomCoordination.zoomedLayout == nil)
    #expect(legacyFloating.resolvedRestingLayout == .floating)
    #expect(legacyFloating.zoomCoordination.resolvedZoomedLayout(resting: legacyFloating.resolvedRestingLayout) == .floating)
    // Legacy defaultCircle with nil splitShape never accidentally renders circle in Split mode.
    #expect(legacyFloating.overlayStyle.resolvedShape(isFloating: true, isHiddenBackground: false) == .circle)
    #expect(legacyFloating.overlayStyle.resolvedShape(isFloating: false, isHiddenBackground: false) == .roundedRectangle)
    #expect(legacyFloating.overlayStyle.resolvedShape(isFloating: false, isHiddenBackground: true) == .rectangle)

    let legacySplitJSON = Data(#"{"mirrored":false,"scale":1.0,"panX":0,"panY":0}"#.utf8)
    let legacySplit = try JSONDecoder().decode(CameraTransform.self, from: legacySplitJSON)
    #expect(legacySplit.bubble == nil)
    #expect(legacySplit.restingLayout == nil)
    #expect(legacySplit.resolvedRestingLayout == .splitScreenFirst)
    #expect(legacySplit.zoomCoordination.resolvedZoomedLayout(resting: legacySplit.resolvedRestingLayout) == .splitScreenFirst)

    // 3. panned(by:overflow:) updates panX/panY while preserving ALL 8 remaining fields.
    let panned = full.panned(by: CGSize(width: 40, height: -25), overflow: CGSize(width: 200, height: 100))
    #expect(abs(panned.panX - (-0.02)) < 1e-5)
    #expect(abs(panned.panY - (-0.07)) < 1e-5)
    #expect(panned.mirrored == full.mirrored)
    #expect(panned.scale == full.scale)
    #expect(panned.bubble == bubble)
    #expect(panned.restingLayout == .splitCameraFirst)
    #expect(panned.savedFloatingBubble == savedBubble)
    #expect(panned.overlayStyle == overlayStyle)
    #expect(panned.overlayStyle.splitShape == .circle)
    #expect(panned.sourceCrop == sourceCrop)
    #expect(panned.zoomCoordination == zoomCoordination)
    #expect(panned.zoomCoordination.zoomedLayout == .hidden)
  }

  // MARK: - CompositionSettings v2 Discriminator, Smart Chrome & Backdrop Presets

  @Test("CompositionSettings enforces v2 discriminator, balancedSplitDefault, smart chrome transitions, and all 11+12+18 backdrop presets")
  func compositionV2DiscriminatorSmartChromeAndPresets() throws {
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    // 1. Legacy JSON without layoutVersion stays v1 and preserves identity semantics.
    let legacyData = Data(#"{"aspectPreset":"original","background":{"hidden":{}},"padding":0,"cornerRadius":0,"shadowRadius":0,"shadowOpacity":0}"#.utf8)
    let legacy = try decoder.decode(CompositionSettings.self, from: legacyData)
    #expect(legacy.layoutVersion == nil)
    #expect(legacy.isBalancedV2 == false)
    #expect(legacy.isIdentity == true)
    #expect(CompositionSettings.default.layoutVersion == nil)
    #expect(CompositionSettings.default.isBalancedV2 == false)
    #expect(CompositionSettings.default.isIdentity == true)

    // 2. balancedSplitDefault seeds v2 balanced Sonoma Meadow chrome and clamps splitCameraShare [0.22, 0.50].
    let balanced = CompositionSettings.balancedSplitDefault(splitCameraShare: 0.34)
    #expect(balanced.layoutVersion == 2)
    #expect(balanced.isBalancedV2 == true)
    #expect(balanced.isIdentity == false)
    #expect(balanced.background == .wallpaper(.default))
    #expect(balanced.background == .wallpaper(MacWallpaperBackground(preset: .sonomaMeadow, blurRadius: 0)))
    #expect(abs(balanced.padding - 0.05) < 1e-6)
    #expect(abs(balanced.cornerRadius - 18) < 1e-6)
    #expect(abs(balanced.shadowRadius - 28) < 1e-6)
    #expect(abs(balanced.shadowOpacity - 0.45) < 1e-6)
    #expect(abs(balanced.resolvedSplitCameraShare - 0.34) < 1e-6)

    let clampedLow = CompositionSettings.balancedSplitDefault(splitCameraShare: 0.05)
    let clampedHigh = CompositionSettings.balancedSplitDefault(splitCameraShare: 0.90)
    let clampedNaN = CompositionSettings.balancedSplitDefault(splitCameraShare: .nan)
    #expect(abs(clampedLow.resolvedSplitCameraShare - 0.22) < 1e-6)
    #expect(abs(clampedHigh.resolvedSplitCameraShare - 0.50) < 1e-6)
    #expect(abs(clampedNaN.resolvedSplitCameraShare - 0.30) < 1e-6)

    // 3. applyBackgroundWithSmartChrome transitions: Hidden -> visible -> visible -> Hidden.
    var settings = CompositionSettings.default
    settings.applyBackgroundWithSmartChrome(.wallpaper(.default))
    #expect(settings.layoutVersion == 2)
    #expect(settings.isBalancedV2 == true)
    #expect(settings.background == .wallpaper(.default))
    #expect(abs(settings.padding - 0.05) < 1e-6)
    #expect(abs(settings.cornerRadius - 18) < 1e-6)
    #expect(abs(settings.shadowRadius - 28) < 1e-6)
    #expect(abs(settings.shadowOpacity - 0.45) < 1e-6)

    // Customize Frame sliders; switching visible -> visible must preserve user sliders.
    settings.padding = 0.11
    settings.cornerRadius = 32
    settings.shadowRadius = 42
    settings.shadowOpacity = 0.65
    settings.applyBackgroundWithSmartChrome(.gradient(CompositionGradient.defaultPreset))
    #expect(settings.background == .gradient(CompositionGradient.defaultPreset))
    #expect(abs(settings.padding - 0.11) < 1e-6)
    #expect(abs(settings.cornerRadius - 32) < 1e-6)
    #expect(abs(settings.shadowRadius - 42) < 1e-6)
    #expect(abs(settings.shadowOpacity - 0.65) < 1e-6)

    settings.applyBackgroundWithSmartChrome(.solid(hex: CompositionSolidPalette.defaultHex))
    #expect(settings.background == .solid(hex: "#F8FAFC"))
    #expect(abs(settings.padding - 0.11) < 1e-6)
    #expect(abs(settings.cornerRadius - 32) < 1e-6)
    #expect(abs(settings.shadowRadius - 42) < 1e-6)
    #expect(abs(settings.shadowOpacity - 0.65) < 1e-6)

    // Visible -> Hidden zeroes all decorative chrome while staying v2.
    settings.applyBackgroundWithSmartChrome(.hidden)
    #expect(settings.background == .hidden)
    #expect(settings.layoutVersion == 2)
    #expect(settings.padding == 0)
    #expect(settings.cornerRadius == 0)
    #expect(settings.shadowRadius == 0)
    #expect(settings.shadowOpacity == 0)

    // Hidden -> visible again re-seeds balanced chrome.
    settings.applyBackgroundWithSmartChrome(.wallpaper(MacWallpaperBackground(preset: .tahoeGlass, blurRadius: 6)))
    #expect(abs(settings.padding - 0.05) < 1e-6)
    #expect(abs(settings.cornerRadius - 18) < 1e-6)
    #expect(abs(settings.shadowRadius - 28) < 1e-6)
    #expect(abs(settings.shadowOpacity - 0.45) < 1e-6)

    // 4. All 11 MacWallpaperPreset cases round-trip cleanly.
    #expect(MacWallpaperPreset.allCases.count == 11)
    #expect(MacWallpaperPreset.defaultPreset == .sonomaMeadow)
    for preset in MacWallpaperPreset.allCases {
      #expect(!preset.displayName.isEmpty)
      let bg = CompositionBackground.wallpaper(MacWallpaperBackground(preset: preset, blurRadius: 8))
      let comp = CompositionSettings(background: bg, layoutVersion: 2, splitCameraShare: 0.32)
      let roundTripped = try decoder.decode(CompositionSettings.self, from: try encoder.encode(comp))
      #expect(roundTripped == comp)
      #expect(roundTripped.background.kind == .wallpaper)
      #expect(roundTripped.background.isImageTab == true)
    }

    // 5. All 12 CompositionGradient.presets (Sunset Orchid first with midHex) round-trip cleanly.
    #expect(CompositionGradient.presets.count == 12)
    #expect(CompositionGradient.presets[0].name == "Sunset Orchid")
    #expect(CompositionGradient.presets[0].gradient.midHex == "#FB923C")
    #expect(CompositionGradient.defaultPreset == CompositionGradient.presets[0].gradient)
    for entry in CompositionGradient.presets {
      let encodedGrad = try encoder.encode(entry.gradient)
      let decodedGrad = try decoder.decode(CompositionGradient.self, from: encodedGrad)
      #expect(decodedGrad == entry.gradient)
      #expect(decodedGrad.midHex != nil)
    }

    // 6. All 18 CompositionSolidPalette.presets (#F8FAFC first) round-trip cleanly.
    #expect(CompositionSolidPalette.presets.count == 18)
    #expect(CompositionSolidPalette.presets[0].hex == "#F8FAFC")
    #expect(CompositionSolidPalette.defaultHex == "#F8FAFC")
    for swatch in CompositionSolidPalette.presets {
      let bg = CompositionBackground.solid(hex: swatch.hex)
      let roundTripped = try decoder.decode(CompositionBackground.self, from: try encoder.encode(bg))
      #expect(roundTripped == bg)
    }

    // 7. MacWallpaperBackground.blurRadius clamps NaN / negative / > 24 in init, mutation, and Codable.
    var wp = MacWallpaperBackground(preset: .sonomaMeadow, blurRadius: .nan)
    #expect(wp.blurRadius == 0)
    wp = MacWallpaperBackground(preset: .sonomaMeadow, blurRadius: -12)
    #expect(wp.blurRadius == 0)
    wp = MacWallpaperBackground(preset: .sonomaMeadow, blurRadius: 48)
    #expect(wp.blurRadius == 24)
    wp.blurRadius = .infinity
    #expect(wp.blurRadius == 0)
    wp.blurRadius = -3
    #expect(wp.blurRadius == 0)
    wp.blurRadius = 31
    #expect(wp.blurRadius == 24)

    let decodedHighBlur = try decoder.decode(
      MacWallpaperBackground.self,
      from: Data(#"{"preset":"velvetDusk","blurRadius":99}"#.utf8)
    )
    #expect(decodedHighBlur.preset == .velvetDusk)
    #expect(decodedHighBlur.blurRadius == 24)

    let decodedNegBlur = try decoder.decode(
      MacWallpaperBackground.self,
      from: Data(#"{"preset":"cobaltSwirl","blurRadius":-5}"#.utf8)
    )
    #expect(decodedNegBlur.preset == .cobaltSwirl)
    #expect(decodedNegBlur.blurRadius == 0)
  }

  // MARK: - SplitStageGeometry Across Aspect Ratios & Source Extremes

  @Test("SplitStageGeometry solves matched-height horizontal splits and uncropped portrait vertical splits cleanly")
  func splitStageGeometryAllAspectsAndExtremes() {
    let cameraSize = CGSize(width: 1280, height: 720)
    let sources: [CGSize] = [
      CGSize(width: 1920, height: 1080), // 16:9 widescreen
      CGSize(width: 2520, height: 1080), // 21:9 ultrawide
      CGSize(width: 1440, height: 1080), // 4:3 tall/classic
    ]

    // 1. Landscape & square canvases (16:9, 4:3, 1:1) -> .horizontal, matched height, disjoint, uncropped.
    let horizontalCanvases: [CGSize] = [
      CGSize(width: 1920, height: 1080), // 16:9
      CGSize(width: 1440, height: 1080), // 4:3
      CGSize(width: 1080, height: 1080), // 1:1
    ]
    for canvas in horizontalCanvases {
      #expect(Orientation.effectiveSplitOrientation(for: canvas) == .horizontal)
      for isHidden in [false, true] {
        let comp = isHidden
          ? CompositionSettings(background: .hidden, padding: 0, cornerRadius: 0, layoutVersion: 2)
          : CompositionSettings.balancedSplitDefault()
        let stage = comp.stageRect(in: canvas)

        for src in sources {
          let srcAspect = src.width / src.height
          for share in [CGFloat(0.22), CGFloat(0.30), CGFloat(0.50)] {
            let screenFirst = SplitStageGeometry.solve(
              canvasSize: canvas,
              stageRect: stage,
              screenSourceSize: src,
              cameraSourceSize: cameraSize,
              cameraShare: share,
              cameraFirst: false,
              isHiddenBackground: isHidden,
              cornerRadiusRef1080: comp.cornerRadius
            )
            let cameraFirst = SplitStageGeometry.solve(
              canvasSize: canvas,
              stageRect: stage,
              screenSourceSize: src,
              cameraSourceSize: cameraSize,
              cameraShare: share,
              cameraFirst: true,
              isHiddenBackground: isHidden,
              cornerRadiusRef1080: comp.cornerRadius
            )

            for geom in [screenFirst, cameraFirst] {
              #expect(geom.orientation == .horizontal)
              #expect(geom.cameraFillsRemainingPortraitSpace == false)
              #expect(geom.gap >= 0)
              #expect(isHidden ? geom.gap == 0 : geom.gap > 0)
              #expect(abs(geom.screenRect.height - geom.cameraRect.height) < 0.01)
              #expect(abs((geom.screenRect.width / geom.screenRect.height) - srcAspect) < 0.01)
              #expect(rectContains(stage, geom.screenRect))
              #expect(rectContains(stage, geom.cameraRect))
              #expect(rectsDisjoint(geom.screenRect, geom.cameraRect))
            }

            // cameraFirst flips horizontal left/right ordering cleanly with identical card dimensions.
            #expect(abs(screenFirst.screenRect.maxX + screenFirst.gap - screenFirst.cameraRect.minX) < 0.01)
            #expect(abs(cameraFirst.cameraRect.maxX + cameraFirst.gap - cameraFirst.screenRect.minX) < 0.01)
            #expect(abs(screenFirst.screenRect.width - cameraFirst.screenRect.width) < 0.01)
            #expect(abs(screenFirst.cameraRect.width - cameraFirst.cameraRect.width) < 0.01)
          }
        }
      }
    }

    // 2. Portrait canvases (9:16, 4:5) -> .vertical, 100% uncropped across 16:9, 21:9, and 4:3 sources.
    let portraitCanvases: [CGSize] = [
      CGSize(width: 1080, height: 1920), // 9:16
      CGSize(width: 1080, height: 1350), // 4:5
    ]
    for canvas in portraitCanvases {
      #expect(Orientation.effectiveSplitOrientation(for: canvas) == .vertical)
      let hiddenStage = CGRect(origin: .zero, size: canvas)
      let visibleComp = CompositionSettings.balancedSplitDefault()
      let visibleStage = visibleComp.stageRect(in: canvas)

      for src in sources {
        let srcAspect = src.width / src.height

        // 2a. Hidden background: gap == 0, cardCornerRadius == 0, cameraFillsRemainingPortraitSpace == true, fills full height.
        let hiddenSF = SplitStageGeometry.solve(
          canvasSize: canvas,
          stageRect: hiddenStage,
          screenSourceSize: src,
          cameraSourceSize: cameraSize,
          cameraShare: 0.30,
          cameraFirst: false,
          isHiddenBackground: true,
          cornerRadiusRef1080: 18
        )
        let hiddenCF = SplitStageGeometry.solve(
          canvasSize: canvas,
          stageRect: hiddenStage,
          screenSourceSize: src,
          cameraSourceSize: cameraSize,
          cameraShare: 0.30,
          cameraFirst: true,
          isHiddenBackground: true,
          cornerRadiusRef1080: 18
        )

        for geom in [hiddenSF, hiddenCF] {
          #expect(geom.orientation == .vertical)
          #expect(geom.gap == 0)
          #expect(geom.cardCornerRadius == 0)
          #expect(geom.cameraFillsRemainingPortraitSpace == true)
          #expect(abs((geom.screenRect.width / geom.screenRect.height) - srcAspect) < 0.01)
          #expect(abs((geom.screenRect.height + geom.cameraRect.height) - hiddenStage.height) < 0.01)
          #expect(rectContains(hiddenStage, geom.screenRect))
          #expect(rectContains(hiddenStage, geom.cameraRect))
          #expect(rectsDisjoint(geom.screenRect, geom.cameraRect))
        }
        #expect(abs(hiddenSF.screenRect.maxY - hiddenSF.cameraRect.minY) < 0.01)
        #expect(abs(hiddenCF.cameraRect.maxY - hiddenCF.screenRect.minY) < 0.01)

        // 2b. Visible background: splitCameraShare 0.22 -> 0.50 monotonically increases cameraRect.height while keeping screen uncropped.
        let shares: [CGFloat] = [0.22, 0.29, 0.36, 0.43, 0.50]
        var previousCamH: CGFloat = 0
        for share in shares {
          let visSF = SplitStageGeometry.solve(
            canvasSize: canvas,
            stageRect: visibleStage,
            screenSourceSize: src,
            cameraSourceSize: cameraSize,
            cameraShare: share,
            cameraFirst: false,
            isHiddenBackground: false,
            cornerRadiusRef1080: visibleComp.cornerRadius
          )
          let visCF = SplitStageGeometry.solve(
            canvasSize: canvas,
            stageRect: visibleStage,
            screenSourceSize: src,
            cameraSourceSize: cameraSize,
            cameraShare: share,
            cameraFirst: true,
            isHiddenBackground: false,
            cornerRadiusRef1080: visibleComp.cornerRadius
          )

          #expect(visSF.orientation == .vertical)
          #expect(visSF.gap > 0)
          #expect(visSF.cardCornerRadius > 0)
          #expect(visSF.cameraFillsRemainingPortraitSpace == false)
          #expect(abs((visSF.screenRect.width / visSF.screenRect.height) - srcAspect) < 0.01)
          #expect(rectContains(visibleStage, visSF.screenRect))
          #expect(rectContains(visibleStage, visSF.cameraRect))
          #expect(rectsDisjoint(visSF.screenRect, visSF.cameraRect))
          #expect(visSF.cameraRect.height > previousCamH)
          previousCamH = visSF.cameraRect.height

          // cameraFirst flips vertical top/bottom order cleanly.
          #expect(abs(visSF.screenRect.maxY + visSF.gap - visSF.cameraRect.minY) < 0.01)
          #expect(abs(visCF.cameraRect.maxY + visCF.gap - visCF.screenRect.minY) < 0.01)
          #expect(abs(visSF.screenRect.height - visCF.screenRect.height) < 0.01)
          #expect(abs(visSF.cameraRect.height - visCF.cameraRect.height) < 0.01)
        }
      }
    }
  }

  // MARK: - FloatingStageGeometry & Portrait Bubble Suggestion

  @Test("FloatingStageGeometry applies 0.30 portrait vertical bias, 0.50 landscape bias, and moves only overlapping bubbles below screenRect")
  func floatingStageGeometryAndPortraitBubbleSuggestion() {
    let screenSource = CGSize(width: 1920, height: 1080)

    // 1. Portrait canvas uses verticalBias == 0.30.
    let portraitCanvas = CGSize(width: 1080, height: 1920)
    let portraitStage = CompositionSettings.balancedSplitDefault().stageRect(in: portraitCanvas)
    let portraitFloat = FloatingStageGeometry.solve(
      canvasSize: portraitCanvas,
      stageRect: portraitStage,
      screenSourceSize: screenSource
    )
    #expect(abs(portraitFloat.verticalBias - 0.30) < 1e-6)
    #expect(portraitFloat.screenRect.midY < portraitStage.midY)
    #expect(abs((portraitFloat.screenRect.width / portraitFloat.screenRect.height) - (16.0 / 9.0)) < 0.01)

    // 2. Landscape canvas uses verticalBias == 0.50.
    let landscapeCanvas = CGSize(width: 1920, height: 1080)
    let landscapeStage = CompositionSettings.balancedSplitDefault().stageRect(in: landscapeCanvas)
    let landscapeFloat = FloatingStageGeometry.solve(
      canvasSize: landscapeCanvas,
      stageRect: landscapeStage,
      screenSourceSize: CGSize(width: 1440, height: 1080)
    )
    #expect(abs(landscapeFloat.verticalBias - 0.50) < 1e-6)
    #expect(abs(landscapeFloat.screenRect.midY - landscapeStage.midY) < 0.01)

    // 3. suggestedPortraitBubble moves an overlapping default bubble into the open lower margin.
    let overlappingBubble = CameraBubble(size: 0.28, x: 0.88, y: 0.35)
    let overlappingFrame = CameraPlacementGeometry.overlayFrame(for: overlappingBubble, in: portraitCanvas)
    #expect(overlappingFrame.intersects(portraitFloat.screenRect))

    let suggested = FloatingStageGeometry.suggestedPortraitBubble(
      from: overlappingBubble,
      canvasSize: portraitCanvas,
      screenRect: portraitFloat.screenRect
    )
    let suggestedFrame = CameraPlacementGeometry.overlayFrame(for: suggested, in: portraitCanvas)
    #expect(suggested != overlappingBubble)
    #expect(!suggestedFrame.intersects(portraitFloat.screenRect))
    #expect(suggestedFrame.minY >= portraitFloat.screenRect.maxY - 0.01)
    #expect(suggestedFrame.maxY <= portraitCanvas.height + 0.01)

    // 4. Non-overlapping bubble already in lower margin is left untouched.
    let clearBubble = CameraBubble(size: 0.28, x: 0.90, y: 0.96)
    let clearFrame = CameraPlacementGeometry.overlayFrame(for: clearBubble, in: portraitCanvas)
    #expect(!clearFrame.intersects(portraitFloat.screenRect))
    let untouched = FloatingStageGeometry.suggestedPortraitBubble(
      from: clearBubble,
      canvasSize: portraitCanvas,
      screenRect: portraitFloat.screenRect
    )
    #expect(untouched == clearBubble)
  }

  // MARK: - StageLayoutSolver Transitions, zoomsEnabled Gate & ProjectManifest Persistence

  @Test("StageLayoutSolver handles single-eased Floating/Split/Hidden transitions, fade-through swaps, zoomsEnabled gate, and interactive targets")
  func stageLayoutSolverTransitionsAndZoomsGate() throws {
    let canvas = CGSize(width: 1920, height: 1080)
    let comp = CompositionSettings.balancedSplitDefault(splitCameraShare: 0.30)
    let stage = comp.stageRect(in: canvas)
    let screenSrc = CGSize(width: 1920, height: 1080)
    let camSrc = CGSize(width: 1280, height: 720)
    let floatingBubble = CameraBubble(size: 0.28, x: 0.92, y: 0.90)

    func zoomAt(_ p: CGFloat) -> ZoomFrameState {
      ZoomFrameState(
        viewport: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
        progress: p,
        scale: 1.0 + p,
        focusPoint: CGPoint(x: 0.5, y: 0.5)
      )
    }

    // 1. Floating <-> Split: exact resting at p=0, exact disjoint split at p=1, linear (single-eased) at 0.25/0.5/0.75.
    let floatToSplitCam = CameraTransform(
      bubble: floatingBubble,
      zoomCoordination: CameraZoomCoordination(zoomedLayout: .splitScreenFirst),
      restingLayout: .floating,
      savedFloatingBubble: floatingBubble
    )
    let f2s0 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: floatToSplitCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0)
    )
    let f2s25 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: floatToSplitCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.25)
    )
    let f2s50 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: floatToSplitCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.50)
    )
    let f2s75 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: floatToSplitCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.75)
    )
    let f2s1 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: floatToSplitCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(1.0)
    )

    #expect(f2s0.cameraIsFloating == true)
    #expect(f2s0.isInteractiveFloatingTarget == true)
    #expect(f2s1.cameraIsFloating == false)
    #expect(f2s1.isInteractiveFloatingTarget == false)
    #expect(f2s1.activeSplitOrientation == .horizontal)
    let endCam1 = try #require(f2s1.cameraRect)
    #expect(rectsDisjoint(f2s1.screenRect, endCam1))

    // Verify exact linear interpolation in p (proving zero double-easing).
    let startCam0 = try #require(f2s0.cameraRect)
    for (p, sample) in [(CGFloat(0.25), f2s25), (CGFloat(0.50), f2s50), (CGFloat(0.75), f2s75)] {
      let expScrW = f2s0.screenRect.width + (f2s1.screenRect.width - f2s0.screenRect.width) * p
      let expScrX = f2s0.screenRect.minX + (f2s1.screenRect.minX - f2s0.screenRect.minX) * p
      #expect(abs(sample.screenRect.width - expScrW) < 1e-3)
      #expect(abs(sample.screenRect.minX - expScrX) < 1e-3)

      let sampleCam = try #require(sample.cameraRect)
      let expCamW = startCam0.width + (endCam1.width - startCam0.width) * p
      let expCamX = startCam0.minX + (endCam1.minX - startCam0.minX) * p
      #expect(abs(sampleCam.width - expCamW) < 1e-3)
      #expect(abs(sampleCam.minX - expCamX) < 1e-3)
      #expect(sample.isInteractiveFloatingTarget == false)
    }
    #expect(f2s0.screenRect.width > f2s25.screenRect.width)
    #expect(f2s25.screenRect.width > f2s50.screenRect.width)
    #expect(f2s50.screenRect.width > f2s75.screenRect.width)
    #expect(f2s75.screenRect.width > f2s1.screenRect.width)

    // 1b. Reverse direction: Split Camera-First -> Floating interpolates linearly and becomes interactive at p=1.
    let splitToFloatCam = CameraTransform(
      bubble: nil,
      zoomCoordination: CameraZoomCoordination(zoomedLayout: .floating),
      restingLayout: .splitCameraFirst,
      savedFloatingBubble: floatingBubble
    )
    let s2f0 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: splitToFloatCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0)
    )
    let s2f50 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: splitToFloatCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.5)
    )
    let s2f1 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: splitToFloatCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(1.0)
    )
    #expect(s2f0.cameraIsFloating == false && s2f0.isInteractiveFloatingTarget == false)
    #expect(s2f50.isInteractiveFloatingTarget == false)
    #expect(s2f1.cameraIsFloating == true && s2f1.isInteractiveFloatingTarget == true)
    #expect(abs(s2f50.screenRect.width - (s2f0.screenRect.width + s2f1.screenRect.width) * 0.5) < 1e-3)

    // 2. Floating <-> Hidden and Split <-> Hidden fade opacity as (1 - p) and hide camera at p = 1.
    for resting in [CameraRestingLayout.floating, .splitScreenFirst] {
      let toHiddenCam = CameraTransform(
        bubble: resting == .floating ? floatingBubble : nil,
        zoomCoordination: CameraZoomCoordination(zoomedLayout: .hidden),
        restingLayout: resting,
        savedFloatingBubble: floatingBubble
      )
      for p in [CGFloat(0.25), CGFloat(0.50), CGFloat(0.75)] {
        let mid = StageLayoutSolver.solve(
          canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
          camera: toHiddenCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(p)
        )
        #expect(mid.cameraRect != nil)
        #expect(abs(mid.cameraOpacity - (1.0 - Double(p))) < 1e-5)
      }
      let atEnd = StageLayoutSolver.solve(
        canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
        camera: toHiddenCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(1.0)
      )
      #expect(atEnd.cameraRect == nil)
      #expect(atEnd.cameraOpacity == 0.0)
      #expect(atEnd.isInteractiveFloatingTarget == false)
    }

    // 3. Split Screen-First <-> Split Camera-First fade-through swap (zero mid-frame crossover).
    let swapCam = CameraTransform(
      bubble: nil,
      zoomCoordination: CameraZoomCoordination(zoomedLayout: .splitCameraFirst),
      restingLayout: .splitScreenFirst
    )
    let swap0 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: swapCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.0)
    )
    let swap25 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: swapCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.25)
    )
    let swap50 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: swapCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.50)
    )
    let swap75 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: swapCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.75)
    )
    let swap1 = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: swapCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(1.0)
    )

    // Midpoint p = 0.5 fades completely through backdrop (screenOpacity == 0, cameraOpacity == 0).
    #expect(abs(swap50.screenOpacity) < 1e-6)
    #expect(abs(swap50.cameraOpacity) < 1e-6)
    #expect(abs(swap25.screenOpacity - 0.5) < 1e-5)
    #expect(abs(swap25.cameraOpacity - 0.5) < 1e-5)
    #expect(abs(swap75.screenOpacity - 0.5) < 1e-5)
    #expect(abs(swap75.cameraOpacity - 0.5) < 1e-5)

    // Before p = 0.5 screen stays on resting (left) side; after p = 0.5 screen is on opposite (right) side.
    #expect(swap0.screenRect.minX < (try #require(swap0.cameraRect)).minX)
    #expect(swap25.screenRect == swap0.screenRect)
    #expect(swap25.cameraRect == swap0.cameraRect)
    #expect(swap1.screenRect.minX > (try #require(swap1.cameraRect)).minX)
    #expect(swap75.screenRect == swap1.screenRect)
    #expect(swap75.cameraRect == swap1.cameraRect)

    // 4. zoomsEnabled == false forces p = 0 resting layout even when zoomState.progress == 1.0 AND previewZoomTarget == true!
    let shrinkFloatCam = CameraTransform(
      bubble: floatingBubble,
      zoomCoordination: CameraZoomCoordination(mode: .shrink, zoomedSize: 0.16, zoomedOpacity: 0.5, zoomedLayout: .floating),
      restingLayout: .floating,
      savedFloatingBubble: floatingBubble
    )
    for testCam in [floatToSplitCam, swapCam, shrinkFloatCam] {
      let restingBaseline = StageLayoutSolver.solve(
        canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
        camera: testCam, cameraEnabled: true, composition: comp,
        zoomState: .resting, zoomsEnabled: true, previewZoomTarget: false
      )
      let zoomsDisabled = StageLayoutSolver.solve(
        canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
        camera: testCam, cameraEnabled: true, composition: comp,
        zoomState: zoomAt(1.0), zoomsEnabled: false, previewZoomTarget: true
      )
      #expect(zoomsDisabled == restingBaseline)
    }

    // 5. isInteractiveFloatingTarget across modes: true in Floating, false in Split / Solo Camera / Hidden-zoomed.
    let soloCamera = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: shrinkFloatCam, cameraEnabled: true, screenHidden: true, composition: comp
    )
    #expect(soloCamera.isInteractiveFloatingTarget == false)
    #expect(swap0.isInteractiveFloatingTarget == false)
    let pureFloat = StageLayoutSolver.solve(
      canvasSize: canvas, stageRect: stage, screenSourceSize: screenSrc, cameraSourceSize: camSrc,
      camera: shrinkFloatCam, cameraEnabled: true, composition: comp, zoomState: zoomAt(0.5)
    )
    #expect(pureFloat.isInteractiveFloatingTarget == true)

    // 6. ProjectManifest.zoomsEnabled legacy default (true) and explicit false round-trip.
    let manifest = makeSampleManifest()
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601

    let rawData = try encoder.encode(manifest)
    var json = try #require(JSONSerialization.jsonObject(with: rawData) as? [String: Any])
    json.removeValue(forKey: "zoomsEnabled")
    let legacyManifest = try decoder.decode(ProjectManifest.self, from: try JSONSerialization.data(withJSONObject: json))
    #expect(legacyManifest.zoomsEnabled == nil)
    #expect(legacyManifest.resolvedZoomsEnabled == true)

    var disabledManifest = manifest
    disabledManifest.zoomsEnabled = false
    let roundTrippedDisabled = try decoder.decode(ProjectManifest.self, from: try encoder.encode(disabledManifest))
    #expect(roundTrippedDisabled.zoomsEnabled == false)
    #expect(roundTrippedDisabled.resolvedZoomsEnabled == false)
  }

  // MARK: - Helpers

  private func rectContains(_ outer: CGRect, _ inner: CGRect, tolerance: CGFloat = 0.05) -> Bool {
    inner.minX >= outer.minX - tolerance
      && inner.minY >= outer.minY - tolerance
      && inner.maxX <= outer.maxX + tolerance
      && inner.maxY <= outer.maxY + tolerance
  }

  private func rectsDisjoint(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.05) -> Bool {
    let overlap = a.intersection(b)
    return overlap.isNull || overlap.width <= tolerance || overlap.height <= tolerance
  }

  private func makeSampleManifest() -> ProjectManifest {
    let display = DisplayDescriptor(
      id: 1,
      name: "Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )
    let snapshot = CaptureSnapshot(
      canvas: CGSize(width: 1920, height: 1080),
      orientation: .horizontal,
      screenFraction: 0.70,
      cameraEnabled: true,
      display: display,
      guide: display.bounds,
      sourceRect: CGRect(origin: .zero, size: display.bounds.size),
      captureScale: 2.0,
      fps: 30,
      durationSeconds: 4.0,
      captureMode: .entireScreen
    )
    return ProjectManifest(
      title: "SplitBackdropTest",
      capture: snapshot,
      tracks: ProjectTracks(
        screenRelativePath: "media/screen.mov",
        cameraRelativePath: "media/camera.mov",
        microphoneRelativePath: "media/mic.m4a"
      )
    )
  }
}
