import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("Composition Framing & Cursor Capture Plan")
struct CompositionAndCursorPlanTests {

  // MARK: - Identity Defaults & Aspect Presets

  @Test("CompositionSettings.default is identity with zero padding, corner radius, shadow, original aspect, and hidden backdrop")
  func defaultCompositionSettingsIsIdentity() {
    let defaults = CompositionSettings.default
    #expect(defaults.isIdentity == true)
    #expect(defaults.padding == 0)
    #expect(defaults.cornerRadius == 0)
    #expect(defaults.shadowRadius == 0)
    #expect(defaults.shadowOpacity == 0)
    #expect(defaults.aspectPreset == .original)
    #expect(defaults.background == .hidden)
    #expect(defaults.background.kind == .hidden)

    // Turning on any visible framing property clears isIdentity.
    #expect(!CompositionSettings(aspectPreset: .square1x1).isIdentity)
    #expect(!CompositionSettings(background: .solid(hex: "#123456")).isIdentity)
    #expect(!CompositionSettings(padding: 0.05).isIdentity)
    #expect(!CompositionSettings(cornerRadius: 12).isIdentity)
    #expect(!CompositionSettings(shadowRadius: 16, shadowOpacity: 0.4).isIdentity)
    // Shadow radius with zero opacity produces no visible shadow, keeping identity.
    #expect(CompositionSettings(shadowRadius: 16, shadowOpacity: 0).isIdentity)
  }

  @Test("All 6 CanvasAspectPreset cases resolve expected sizes and aspect ratios")
  func allSixCanvasAspectPresets() {
    #expect(CanvasAspectPreset.allCases.count == 6)
    let original = CGSize(width: 1440, height: 900)

    #expect(CanvasAspectPreset.original.resolvedCanvasSize(original: original) == original)
    #expect(CanvasAspectPreset.original.aspectRatio == nil)

    #expect(CanvasAspectPreset.landscape16x9.resolvedCanvasSize(original: original) == CGSize(width: 1920, height: 1080))
    #expect(abs((CanvasAspectPreset.landscape16x9.aspectRatio ?? 0) - (16.0 / 9.0)) < 1e-6)

    #expect(CanvasAspectPreset.portrait9x16.resolvedCanvasSize(original: original) == CGSize(width: 1080, height: 1920))
    #expect(abs((CanvasAspectPreset.portrait9x16.aspectRatio ?? 0) - (9.0 / 16.0)) < 1e-6)

    #expect(CanvasAspectPreset.square1x1.resolvedCanvasSize(original: original) == CGSize(width: 1080, height: 1080))
    #expect(abs((CanvasAspectPreset.square1x1.aspectRatio ?? 0) - 1.0) < 1e-6)

    #expect(CanvasAspectPreset.classic4x3.resolvedCanvasSize(original: original) == CGSize(width: 1440, height: 1080))
    #expect(abs((CanvasAspectPreset.classic4x3.aspectRatio ?? 0) - (4.0 / 3.0)) < 1e-6)

    #expect(CanvasAspectPreset.portrait4x5.resolvedCanvasSize(original: original) == CGSize(width: 1080, height: 1350))
    #expect(abs((CanvasAspectPreset.portrait4x5.aspectRatio ?? 0) - (4.0 / 5.0)) < 1e-6)

    let settings = CompositionSettings(aspectPreset: .portrait4x5)
    #expect(settings.effectiveCanvasSize(original: original) == CGSize(width: 1080, height: 1350))
  }

  // MARK: - Stage Rect & Fitted Content Rect

  @Test("stageRect applies symmetric insets with safe minimum clamping and fittedContentRect contain-fits or fills accurately")
  func stageRectAndFittedContentRectMath() {
    let canvas16x9 = CGSize(width: 1920, height: 1080)
    #expect(CompositionSettings.default.stageRect(in: canvas16x9) == CGRect(origin: .zero, size: canvas16x9))

    let padded = CompositionSettings(padding: 0.10)
    let stage = padded.stageRect(in: canvas16x9)
    // Symmetric inset = min(1920, 1080) * 0.10 = 108 on all 4 sides.
    #expect(abs(stage.minX - 108) < 1e-4)
    #expect(abs(stage.minY - 108) < 1e-4)
    #expect(abs(stage.width - 1704) < 1e-4)
    #expect(abs(stage.height - 864) < 1e-4)

    // Degenerate or non-finite canvas clamps to positive >= 2x2 dimensions.
    let clampedZero = padded.stageRect(in: .zero)
    #expect(clampedZero.width >= 2 && clampedZero.height >= 2)
    let clampedNaN = padded.stageRect(in: CGSize(width: CGFloat.nan, height: -50))
    #expect(clampedNaN.width >= 2 && clampedNaN.height >= 2)

    // Contain-fit 16:9 source into square stage (centered vertically, exact source aspect, no black bars).
    let squareStage = CGRect(x: 100, y: 100, width: 800, height: 800)
    let containLandscape = padded.fittedContentRect(
      sourceSize: CGSize(width: 1920, height: 1080),
      in: squareStage,
      fill: false
    )
    #expect(abs(containLandscape.minX - 100) < 1e-4)
    #expect(abs(containLandscape.width - 800) < 1e-4)
    #expect(abs(containLandscape.height - 450) < 1e-4)
    #expect(abs(containLandscape.minY - 275) < 1e-4)
    #expect(abs((containLandscape.width / containLandscape.height) - (16.0 / 9.0)) < 1e-4)

    // Fill mode returns exact stageRect.
    let fillLandscape = padded.fittedContentRect(
      sourceSize: CGSize(width: 1920, height: 1080),
      in: squareStage,
      fill: true
    )
    #expect(fillLandscape == squareStage)

    // Contain-fit 9:16 portrait source into 16:9 stage (centered horizontally).
    let wideStage = CGRect(x: 80, y: 60, width: 1600, height: 900)
    let containPortrait = padded.fittedContentRect(
      sourceSize: CGSize(width: 1080, height: 1920),
      in: wideStage,
      fill: false
    )
    #expect(abs(containPortrait.height - 900) < 1e-4)
    #expect(abs(containPortrait.width - 506.25) < 1e-3)
    #expect(abs(containPortrait.minY - 60) < 1e-4)
    #expect(abs(containPortrait.midX - wideStage.midX) < 1e-3)
    #expect(padded.fittedContentRect(sourceSize: CGSize(width: 1080, height: 1920), in: wideStage, fill: true) == wideStage)
  }

  // MARK: - Composition Persistence & Background Round-Trips

  @Test("Solid, Gradient (including presets), and LocalBackgroundImage round-trip via ProjectManifest with revision bumps")
  func compositionBackgroundManifestRoundTrips() {
    var manifest = makeSampleManifest()
    #expect(manifest.loadComposition() == .default)
    #expect(!CompositionGradient.presets.isEmpty)

    // 1. Solid background.
    let solid = CompositionSettings(
      aspectPreset: .square1x1,
      background: .solid(hex: "#1E293B"),
      padding: 0.08,
      cornerRadius: 24,
      shadowRadius: 28,
      shadowOpacity: 0.50
    )
    let rev0 = manifest.revision
    manifest.saveComposition(solid)
    #expect(manifest.revision == rev0 + 1)
    let loadedSolid = manifest.loadComposition()
    #expect(loadedSolid == solid)
    #expect(loadedSolid.background.kind == .solid)

    // 2. Every built-in gradient preset round-trips accurately.
    for preset in CompositionGradient.presets {
      let gradSettings = CompositionSettings(
        aspectPreset: .portrait4x5,
        background: .gradient(preset.gradient),
        padding: 0.10,
        cornerRadius: 20,
        shadowRadius: 32,
        shadowOpacity: 0.45
      )
      let prevRev = manifest.revision
      manifest.saveComposition(gradSettings)
      #expect(manifest.revision == prevRev + 1)
      let loadedGrad = manifest.loadComposition()
      #expect(loadedGrad == gradSettings)
      #expect(loadedGrad.background.kind == .gradient)
    }

    // 3. LocalBackgroundImage round-trip.
    let localImg = LocalBackgroundImage(
      relativePath: "media/background.png",
      absolutePath: "/tmp/fallback-wallpaper.png",
      blurRadius: 12
    )
    let imageSettings = CompositionSettings(
      aspectPreset: .landscape16x9,
      background: .localImage(localImg),
      padding: 0.14,
      cornerRadius: 16,
      shadowRadius: 20,
      shadowOpacity: 0.65
    )
    let revBeforeImg = manifest.revision
    manifest.saveComposition(imageSettings)
    #expect(manifest.revision == revBeforeImg + 1)
    let loadedImg = manifest.loadComposition()
    #expect(loadedImg == imageSettings)
    #expect(loadedImg.background.kind == .localImage)
  }

  // MARK: - Out-of-Range & Non-Finite Value Clamping

  @Test("CompositionSettings, LocalBackgroundImage, CursorSample, and CursorRenderSettings clamp out-of-range and non-finite inputs")
  func outOfRangeAndNonFiniteClamping() throws {
    // 1. CompositionSettings init, mutation (didSet), and Codable clamping.
    let highComp = CompositionSettings(padding: 0.99, cornerRadius: 250, shadowRadius: 500, shadowOpacity: 4.0)
    #expect(highComp.padding == 0.22)
    #expect(highComp.cornerRadius == 64)
    #expect(highComp.shadowRadius == 64)
    #expect(highComp.shadowOpacity == 1.0)

    let lowComp = CompositionSettings(padding: -0.5, cornerRadius: -10, shadowRadius: -20, shadowOpacity: -1.0)
    #expect(lowComp.padding == 0)
    #expect(lowComp.cornerRadius == 0)
    #expect(lowComp.shadowRadius == 0)
    #expect(lowComp.shadowOpacity == 0)

    var nanComp = CompositionSettings(padding: .nan, cornerRadius: .infinity, shadowRadius: -.infinity, shadowOpacity: .nan)
    #expect(nanComp.padding == 0)
    #expect(nanComp.cornerRadius == 0)
    #expect(nanComp.shadowRadius == 0)
    #expect(nanComp.shadowOpacity == 0)

    nanComp.padding = 0.50
    nanComp.cornerRadius = 100
    nanComp.shadowRadius = -5
    nanComp.shadowOpacity = .infinity
    #expect(nanComp.padding == 0.22)
    #expect(nanComp.cornerRadius == 64)
    #expect(nanComp.shadowRadius == 0)
    #expect(nanComp.shadowOpacity == 0)

    let rawCompJSON = Data(#"{"padding":0.8,"cornerRadius":120,"shadowRadius":-8,"shadowOpacity":2.5}"#.utf8)
    let decodedComp = try JSONDecoder().decode(CompositionSettings.self, from: rawCompJSON)
    #expect(decodedComp.padding == 0.22)
    #expect(decodedComp.cornerRadius == 64)
    #expect(decodedComp.shadowRadius == 0)
    #expect(decodedComp.shadowOpacity == 1.0)

    // 2. LocalBackgroundImage blurRadius clamping [0, 24].
    var bgImg = LocalBackgroundImage(relativePath: "media/background.png", blurRadius: 99)
    #expect(bgImg.blurRadius == 24)
    bgImg.blurRadius = -5
    #expect(bgImg.blurRadius == 0)
    bgImg.blurRadius = .nan
    #expect(bgImg.blurRadius == 0)
    let decodedImg = try JSONDecoder().decode(LocalBackgroundImage.self, from: Data(#"{"blurRadius":48}"#.utf8))
    #expect(decodedImg.blurRadius == 24)

    // 3. CursorSample clamping: timestamp >= 0, normalizedX/Y in [0, 1].
    var sample = CursorSample(timestamp: -2.0, normalizedX: -0.5, normalizedY: 1.8)
    #expect(sample.timestamp == 0)
    #expect(sample.normalizedX == 0)
    #expect(sample.normalizedY == 1)
    sample.normalizedX = .nan
    sample.normalizedY = .infinity
    #expect(sample.normalizedX == 0)
    #expect(sample.normalizedY == 0)

    let nanTimeSample = CursorSample(timestamp: .nan, normalizedX: 0.5, normalizedY: 0.5)
    #expect(nanTimeSample.timestamp == 0)
    let decodedSample = try JSONDecoder().decode(
      CursorSample.self,
      from: Data(#"{"timestamp":-1.5,"normalizedX":3.2,"normalizedY":-0.4}"#.utf8)
    )
    #expect(decodedSample.timestamp == 0)
    #expect(decodedSample.normalizedX == 1)
    #expect(decodedSample.normalizedY == 0)

    // 4. CursorRenderSettings clamping: scale [0.75, 3.0] (non-finite -> 1.25), unit doubles [0, 1].
    let highCursor = CursorRenderSettings(scale: 9.0, shadowOpacity: 3.0, smoothing: 2.0, motionBlurStrength: 5.0)
    #expect(highCursor.scale == 3.0)
    #expect(highCursor.shadowOpacity == 1.0)
    #expect(highCursor.smoothing == 1.0)
    #expect(highCursor.motionBlurStrength == 1.0)

    let lowCursor = CursorRenderSettings(scale: 0.1, shadowOpacity: -0.5, smoothing: -0.2, motionBlurStrength: -1.0)
    #expect(lowCursor.scale == 0.75)
    #expect(lowCursor.shadowOpacity == 0)
    #expect(lowCursor.smoothing == 0)
    #expect(lowCursor.motionBlurStrength == 0)

    var nanCursor = CursorRenderSettings(scale: .nan, shadowOpacity: .infinity, smoothing: .nan, motionBlurStrength: -.infinity)
    #expect(nanCursor.scale == 1.25)
    #expect(nanCursor.shadowOpacity == 0)
    #expect(nanCursor.smoothing == 0)
    #expect(nanCursor.motionBlurStrength == 0)

    nanCursor.scale = .infinity
    nanCursor.smoothing = 4.5
    #expect(nanCursor.scale == 1.25)
    #expect(nanCursor.smoothing == 1.0)

    let decodedCursor = try JSONDecoder().decode(
      CursorRenderSettings.self,
      from: Data(#"{"scale":0.2,"shadowOpacity":1.5,"smoothing":-0.4,"motionBlurStrength":2.0}"#.utf8)
    )
    #expect(decodedCursor.scale == 0.75)
    #expect(decodedCursor.shadowOpacity == 1.0)
    #expect(decodedCursor.smoothing == 0)
    #expect(decodedCursor.motionBlurStrength == 1.0)

    let clampedMeta = CursorCaptureMetadata(bakedSystemCursor: false, sampleRateHz: 0)
    #expect(clampedMeta.sampleRateHz == 1)
  }

  // MARK: - Zero-Double-Cursor Policy

  @Test("CursorRenderPolicy.shouldRenderSyntheticCursor strictly prevents double cursors on legacy and baked captures")
  func shouldRenderSyntheticCursorPolicy() throws {
    let oneSample = [CursorSample(timestamp: 0.1, normalizedX: 0.5, normalizedY: 0.5)]

    // 1. nil bundle -> false.
    #expect(CursorRenderPolicy.shouldRenderSyntheticCursor(bundle: nil) == false)

    // 2. Legacy manifest (cursorCaptureJSON == nil) -> hasBakedSystemCursor == true.
    var legacyManifest = makeSampleManifest()
    #expect(legacyManifest.cursorCaptureJSON == nil)
    #expect(legacyManifest.hasBakedSystemCursor == true)
    #expect(CursorRenderPolicy.shouldRenderSyntheticCursor(bundle: legacyManifest.loadCursorCaptureBundle()) == false)

    // 3. Partial CursorCaptureMetadata JSON missing bakedSystemCursor -> defaults to true.
    let partialMeta = try JSONDecoder().decode(
      CursorCaptureMetadata.self,
      from: Data(#"{"sampleRateHz":120}"#.utf8)
    )
    #expect(partialMeta.bakedSystemCursor == true)
    #expect(partialMeta.sampleRateHz == 120)
    #expect(partialMeta.coordinateSpace == "normalizedTopLeftScreen")

    // 4. bakedSystemCursor == true with samples & enabled -> false (zero double cursor!).
    let bakedBundle = CursorCaptureBundle(
      metadata: CursorCaptureMetadata(bakedSystemCursor: true),
      settings: CursorRenderSettings(enabled: true),
      samples: oneSample
    )
    #expect(CursorRenderPolicy.shouldRenderSyntheticCursor(bundle: bakedBundle) == false)

    // 5. bakedSystemCursor == false, enabled == false -> false.
    let disabledBundle = CursorCaptureBundle(
      metadata: CursorCaptureMetadata(bakedSystemCursor: false),
      settings: CursorRenderSettings(enabled: false),
      samples: oneSample
    )
    #expect(CursorRenderPolicy.shouldRenderSyntheticCursor(bundle: disabledBundle) == false)

    // 6. bakedSystemCursor == false, enabled == true, empty samples -> false.
    let emptySamplesBundle = CursorCaptureBundle(
      metadata: CursorCaptureMetadata(bakedSystemCursor: false),
      settings: CursorRenderSettings(enabled: true),
      samples: []
    )
    #expect(CursorRenderPolicy.shouldRenderSyntheticCursor(bundle: emptySamplesBundle) == false)

    // 7. bakedSystemCursor == false, enabled == true, non-empty samples -> true.
    let activeBundle = CursorCaptureBundle(
      metadata: CursorCaptureMetadata(bakedSystemCursor: false, sampleRateHz: 120),
      settings: CursorRenderSettings(enabled: true, scale: 1.5, smoothing: 0.4),
      samples: oneSample
    )
    #expect(CursorRenderPolicy.shouldRenderSyntheticCursor(bundle: activeBundle) == true)

    // Persist into manifest and verify hasBakedSystemCursor updates cleanly.
    let prevRev = legacyManifest.revision
    legacyManifest.saveCursorCaptureBundle(activeBundle)
    #expect(legacyManifest.revision == prevRev + 1)
    #expect(legacyManifest.hasBakedSystemCursor == false)
    #expect(legacyManifest.loadCursorCaptureBundle() == activeBundle)
  }

  // MARK: - Deterministic Smoothed Cursor Evaluation

  @Test("CursorRenderPolicy.smoothedCursorState is order-independent, accurate at smoothing 0, dampens jitter at smoothing 1, computes velocity, and preserves state")
  func smoothedCursorStateEvaluation() throws {
    // Empty samples or non-finite time return nil.
    #expect(CursorRenderPolicy.smoothedCursorState(at: 0.5, samples: [], smoothing: 0.5) == nil)
    let single = [CursorSample(timestamp: 0.5, normalizedX: 0.4, normalizedY: 0.6)]
    #expect(CursorRenderPolicy.smoothedCursorState(at: .nan, samples: single, smoothing: 0.5) == nil)
    #expect(CursorRenderPolicy.smoothedCursorState(at: .infinity, samples: single, smoothing: 0.5) == nil)

    // 1. Deterministic evaluation across forward, reverse, and random query orders (and unsorted input).
    let trajectory: [CursorSample] = (0...60).map { i in
      let t = Double(i) / 60.0
      let x = CGFloat(0.1 + 0.8 * t)
      let y = CGFloat(0.5 + 0.25 * sin(t * .pi * 2.0))
      return CursorSample(
        timestamp: t,
        normalizedX: x,
        normalizedY: y,
        shape: i < 20 ? .arrow : (i < 40 ? .pointingHand : .iBeam),
        isPressed: i % 10 == 0,
        isVisible: i != 30
      )
    }
    let queryTimes = [0.0, 0.13, 0.27, 0.42, 0.50, 0.68, 0.91, 1.0]
    let forwardResults = queryTimes.map { CursorRenderPolicy.smoothedCursorState(at: $0, samples: trajectory, smoothing: 0.55) }
    let reverseResults: [SmoothedCursorState?] = Array(
      queryTimes.reversed().map {
        CursorRenderPolicy.smoothedCursorState(at: $0, samples: trajectory, smoothing: 0.55)
      }.reversed()
    )
    let randomOrderIndices = [4, 1, 7, 0, 5, 2, 6, 3]
    var randomResults = Array<SmoothedCursorState?>(repeating: nil, count: queryTimes.count)
    for idx in randomOrderIndices {
      randomResults[idx] = CursorRenderPolicy.smoothedCursorState(at: queryTimes[idx], samples: trajectory, smoothing: 0.55)
    }
    let shuffledInput = Array(trajectory.reversed())
    let shuffledInputResults = queryTimes.map {
      CursorRenderPolicy.smoothedCursorState(at: $0, samples: shuffledInput, smoothing: 0.55)
    }

    for i in queryTimes.indices {
      #expect(forwardResults[i] == reverseResults[i])
      #expect(forwardResults[i] == randomResults[i])
      #expect(forwardResults[i] == shuffledInputResults[i])
    }

    // 2. smoothing == 0 linear interpolation accuracy.
    let twoPoints = [
      CursorSample(timestamp: 0.0, normalizedX: 0.20, normalizedY: 0.80),
      CursorSample(timestamp: 1.0, normalizedX: 0.80, normalizedY: 0.20),
    ]
    let quarter = try #require(CursorRenderPolicy.smoothedCursorState(at: 0.25, samples: twoPoints, smoothing: 0.0))
    #expect(abs(quarter.position.x - 0.35) < 1e-5)
    #expect(abs(quarter.position.y - 0.65) < 1e-5)

    let threeQuarters = try #require(CursorRenderPolicy.smoothedCursorState(at: 0.75, samples: twoPoints, smoothing: 0.0))
    #expect(abs(threeQuarters.position.x - 0.65) < 1e-5)
    #expect(abs(threeQuarters.position.y - 0.35) < 1e-5)

    // 3. smoothing == 1 strongly reduces high-frequency jitter amplitude.
    let jitterSamples: [CursorSample] = (0...120).map { i in
      let t = Double(i) / 120.0
      let offset: CGFloat = (i % 2 == 0) ? 0.08 : -0.08
      return CursorSample(timestamp: t, normalizedX: 0.5 + offset, normalizedY: 0.5 - offset)
    }
    var maxDeviationRaw: CGFloat = 0
    var maxDeviationSmoothed: CGFloat = 0
    for i in 36...84 {
      let t = Double(i) / 120.0
      let rawState = try #require(CursorRenderPolicy.smoothedCursorState(at: t, samples: jitterSamples, smoothing: 0.0))
      let smoothState = try #require(CursorRenderPolicy.smoothedCursorState(at: t, samples: jitterSamples, smoothing: 1.0))
      maxDeviationRaw = max(maxDeviationRaw, abs(rawState.position.x - 0.5))
      maxDeviationSmoothed = max(maxDeviationSmoothed, abs(smoothState.position.x - 0.5))
    }
    #expect(maxDeviationRaw >= 0.075)
    #expect(maxDeviationSmoothed < 0.015)

    // 4. Velocity sign and magnitude on a constant-speed ramp: dx = +0.30/s, dy = -0.20/s.
    let rampSamples: [CursorSample] = (0...240).map { i in
      let t = Double(i) / 120.0
      return CursorSample(
        timestamp: t,
        normalizedX: CGFloat(0.10 + 0.30 * t),
        normalizedY: CGFloat(0.90 - 0.20 * t)
      )
    }
    for smoothing in [0.0, 0.5] {
      let mid = try #require(CursorRenderPolicy.smoothedCursorState(at: 1.0, samples: rampSamples, smoothing: smoothing))
      #expect(mid.velocity.dx > 0)
      #expect(mid.velocity.dy < 0)
      #expect(abs(mid.velocity.dx - 0.30) < 0.02)
      #expect(abs(mid.velocity.dy - (-0.20)) < 0.02)
    }

    // 5. Nearest-sample visibility, press, and shape lookup.
    let stateSamples = [
      CursorSample(timestamp: 0.0, normalizedX: 0.2, normalizedY: 0.2, shape: .arrow, isPressed: false, isVisible: true),
      CursorSample(timestamp: 0.5, normalizedX: 0.5, normalizedY: 0.5, shape: .pointingHand, isPressed: true, isVisible: false),
      CursorSample(timestamp: 1.0, normalizedX: 0.8, normalizedY: 0.8, shape: .iBeam, isPressed: false, isVisible: true),
    ]
    let nearFirst = try #require(CursorRenderPolicy.smoothedCursorState(at: 0.1, samples: stateSamples, smoothing: 0.2))
    #expect(nearFirst.shape == .arrow && !nearFirst.isPressed && nearFirst.isVisible)

    let nearSecond = try #require(CursorRenderPolicy.smoothedCursorState(at: 0.48, samples: stateSamples, smoothing: 0.2))
    #expect(nearSecond.shape == .pointingHand && nearSecond.isPressed && !nearSecond.isVisible)

    let nearThird = try #require(CursorRenderPolicy.smoothedCursorState(at: 0.9, samples: stateSamples, smoothing: 0.2))
    #expect(nearThird.shape == .iBeam && !nearThird.isPressed && nearThird.isVisible)
  }

  // MARK: - Helpers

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
      screenFraction: 0.65,
      cameraEnabled: true,
      display: display,
      guide: CGRect(x: 100, y: 100, width: 1200, height: 675),
      sourceRect: CGRect(x: 100, y: 100, width: 1200, height: 675),
      captureScale: 2.0,
      fps: 30,
      durationSeconds: 4.0
    )
    return ProjectManifest(
      title: "Composition Test",
      capture: snapshot,
      tracks: ProjectTracks(
        screenRelativePath: "media/screen.mov",
        cameraRelativePath: "media/camera.mov",
        microphoneRelativePath: "media/mic.m4a"
      )
    )
  }
}
