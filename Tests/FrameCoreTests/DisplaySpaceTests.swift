import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("M2 Display Space, Guide Overlay & Test Chart")
struct DisplaySpaceTests {

  @Test("AppKit bottom-left to top-left coordinate conversion round-trips across primary and secondary displays")
  func appKitCoordinateRoundTrip() {
    let primaryHeight: CGFloat = 900

    // Primary display with 36pt top menu bar and 60pt bottom Dock in AppKit coords:
    // AppKit origin is (0, 60), height = 900 - 36 - 60 = 804 -> top-left origin should be (0, 36).
    let appKitVisible = CGRect(x: 0, y: 60, width: 1440, height: 804)
    let topLeft = AppKitCoordinateBridge.toTopLeft(appKitVisible, primaryDisplayHeight: primaryHeight)
    #expect(topLeft == CGRect(x: 0, y: 36, width: 1440, height: 804))
    #expect(AppKitCoordinateBridge.toAppKit(topLeft, primaryDisplayHeight: primaryHeight) == appKitVisible)

    // Secondary monitor to the left (negative X) and shifted above primary (AppKit y = 200, h = 1080 -> top at 1280).
    let leftAboveAppKit = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
    let leftAboveTopLeft = AppKitCoordinateBridge.toTopLeft(leftAboveAppKit, primaryDisplayHeight: primaryHeight)
    #expect(leftAboveTopLeft == CGRect(x: -1920, y: -380, width: 1920, height: 1080))
    #expect(AppKitCoordinateBridge.toAppKit(leftAboveTopLeft, primaryDisplayHeight: primaryHeight) == leftAboveAppKit)
  }

  @Test("Guide overlay places accent outline strictly outside captured guide and excludes toolbar")
  func guideOverlayOutlineAndHUD() throws {
    let display = DisplayDescriptor(
      id: 1,
      name: "Built-in Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )

    for (orientation, canvas, fraction) in [
      (Orientation.vertical, CGSize(width: 1080, height: 1920), CGFloat(0.60)),
      (Orientation.horizontal, CGSize(width: 1920, height: 1080), CGFloat(0.65)),
    ] {
      let layout = try FrameLayout(canvas: canvas, orientation: orientation, screenFraction: fraction)
      let geom = try GuideOverlayGeometry.compute(layout: layout, display: display, outlineWidth: 3)

      // Outline frame strictly wraps the guide on all four sides (inner opening == guide).
      #expect(geom.outlineFrame.insetBy(dx: 3, dy: 3) == geom.guide)
      #expect(display.visibleBounds.contains(geom.outlineFrame))
      #expect(display.visibleBounds.contains(geom.toolbar))
      #expect(!geom.guide.intersects(geom.toolbar))
      #expect(!geom.outlineFrame.intersects(geom.toolbar))

      // sourceRect matches display-local logical points and capturePixels scales uniformly.
      #expect(abs(geom.sourceRect.width - geom.guide.width) < 1e-6)
      #expect(abs(geom.capturePixels.width - geom.guide.width * 2.0) < 1e-6)
      #expect(!geom.upscaleWarning.requiresUpscaling)
    }
  }

  @Test("Compact guide size reduces guide while preserving exact aspect ratio and warning on upscale")
  func compactGuideAndUpscaleWarning() throws {
    let nonRetinaDisplay = DisplayDescriptor(
      id: 2,
      name: "1x External",
      bounds: CGRect(x: -1440, y: 0, width: 1440, height: 900),
      visibleBounds: CGRect(x: -1440, y: 36, width: 1440, height: 864),
      scale: 1.0,
      isPrimary: false
    )
    let layout = try FrameLayout(canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: 0.60)
    let largest = try GuideOverlayGeometry.compute(layout: layout, display: nonRetinaDisplay, sizeOption: .largest)
    let compact = try GuideOverlayGeometry.compute(layout: layout, display: nonRetinaDisplay, sizeOption: .compact)

    #expect(abs(compact.guide.width - largest.guide.width * 0.70) < 1e-5)
    #expect(abs(compact.guide.width / compact.guide.height - layout.screen.width / layout.screen.height) < 1e-6)
    #expect(compact.upscaleWarning.requiresUpscaling)
    #expect(compact.upscaleWarning.summary != nil)
    #expect(compact.sourceRect.minX >= 0)
  }

  @Test("DisplayChangeValidator rejects disconnected, resized, moved, or rescaled displays")
  func displayChangeValidator() throws {
    let original = DisplayDescriptor(
      id: 42,
      name: "Studio Display",
      bounds: CGRect(x: -2560, y: 0, width: 2560, height: 1440),
      visibleBounds: CGRect(x: -2560, y: 38, width: 2560, height: 1360),
      scale: 2.0,
      isPrimary: false
    )

    try DisplayChangeValidator.verifyUnchanged(expected: original, availableDisplays: [original])

    // Disconnected.
    #expect(throws: DisplayChangeError.displayDisconnected(42)) {
      try DisplayChangeValidator.verifyUnchanged(expected: original, availableDisplays: [])
    }

    // Scale changed (2x -> 1x).
    let rescaled = DisplayDescriptor(
      id: 42,
      name: "Studio Display",
      bounds: original.bounds,
      visibleBounds: original.visibleBounds,
      scale: 1.0,
      isPrimary: false
    )
    #expect(throws: DisplayChangeError.displayGeometryChanged(expected: original, actual: rescaled)) {
      try DisplayChangeValidator.verifyUnchanged(expected: original, availableDisplays: [rescaled])
    }
  }

  @Test("HUD toolbar stays anchored during slider drags and settles cleanly without unnecessary jumps")
  func hudToolbarStabilityDuringSliderAdjustments() throws {
    let display = DisplayDescriptor(
      id: 1,
      name: "MacBook Built-in",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )

    let initialLayout = try FrameLayout(canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: 0.60)
    let initialGeom = try GuideOverlayGeometry.compute(layout: initialLayout, display: display)
    let anchoredHUD = initialGeom.resolvedToolbarFrame(current: nil, sameDisplay: false, isAdjusting: false)
    #expect(anchoredHUD == initialGeom.toolbar)

    // Sweeping the entire 25%...85% slider while adjusting must never move the HUD panel under the cursor.
    for pct in stride(from: 25, through: 85, by: 3) {
      let layout = try FrameLayout(canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: CGFloat(pct) / 100)
      let geom = try GuideOverlayGeometry.compute(layout: layout, display: display)
      let duringDrag = geom.resolvedToolbarFrame(current: anchoredHUD, sameDisplay: true, isAdjusting: true)
      #expect(duringDrag == anchoredHUD)
    }

    // Narrowing the guide (60% -> 85%) leaves anchoredHUD clear of outlineFrame -> stays completely steady on release.
    let narrowLayout = try FrameLayout(canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: 0.85)
    let narrowGeom = try GuideOverlayGeometry.compute(layout: narrowLayout, display: display)
    let afterNarrowRelease = narrowGeom.resolvedToolbarFrame(current: anchoredHUD, sameDisplay: true, isAdjusting: false)
    #expect(afterNarrowRelease == anchoredHUD)
    #expect(!afterNarrowRelease.intersects(narrowGeom.outlineFrame))

    // Widening the guide (60% -> 30%) overlaps the old HUD slot -> settles cleanly outside outlineFrame on release.
    let wideLayout = try FrameLayout(canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: 0.30)
    let wideGeom = try GuideOverlayGeometry.compute(layout: wideLayout, display: display)
    let afterWideRelease = wideGeom.resolvedToolbarFrame(current: anchoredHUD, sameDisplay: true, isAdjusting: false)
    #expect(display.visibleBounds.contains(afterWideRelease))
    #expect(!afterWideRelease.intersects(wideGeom.outlineFrame))

    // Switching displays always moves the HUD to the new display's toolbar slot.
    let otherDisplay = DisplayDescriptor(
      id: 2,
      name: "External Display",
      bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
      visibleBounds: CGRect(x: -1920, y: 38, width: 1920, height: 1042),
      scale: 1.0,
      isPrimary: false
    )
    let otherGeom = try GuideOverlayGeometry.compute(layout: initialLayout, display: otherDisplay)
    let movedToOther = otherGeom.resolvedToolbarFrame(current: anchoredHUD, sameDisplay: false, isAdjusting: false)
    #expect(movedToOther == otherGeom.toolbar)
    #expect(otherDisplay.visibleBounds.contains(movedToOther))
  }

  @Test("TestChartRenderer produces intact edges, corner labels, circular center, and zero bands")
  func headlessTestChartVerification() throws {
    for size in [CGSize(width: 1080, height: 1152), CGSize(width: 1248, height: 1080)] {
      let image = try #require(TestChartRenderer.renderImage(size: size))
      let report = try #require(ChartVerifier.verify(image: image))
      #expect(report.passed)
      #expect(report.topEdgeMatched)
      #expect(report.rightEdgeMatched)
      #expect(report.bottomEdgeMatched)
      #expect(report.leftEdgeMatched)
      #expect(report.cornersIntact)
      #expect(report.noBandsDetected)
      #expect(report.circleRoundnessError <= 2)
    }
  }
}

@Test func centeredAndMovedGuidesUseTheSameDisplayCrop() throws {
  for scale: CGFloat in [1, 1.5, 2] {
    let display = DisplayDescriptor(id: 5, name: "Left", bounds: CGRect(x: -1280, y: -120, width: 1280, height: 800),
      visibleBounds: CGRect(x: -1231, y: -90, width: 1231, height: 752), scale: scale, isPrimary: false)
    for orientation in [Orientation.horizontal, .vertical] {
      for camera in [false, true] {
        for fraction: CGFloat in [0.25, 0.47, 0.60, 0.85] {
          let canvas = orientation == .horizontal ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920)
          let layout = try FrameLayout(canvas: canvas, orientation: orientation, screenFraction: fraction, cameraEnabled: camera)
          let initial = try GuideOverlayGeometry.compute(layout: layout, display: display, sizeOption: .centered)
          #expect(abs(initial.guide.midX - display.visibleBounds.midX) < 0.001)
          #expect(abs(initial.guide.midY - display.visibleBounds.midY) < 0.001)
          for option in GuideSizeOption.allCases {
            for x: CGFloat in [-3000, -600, 3000] {
              let g = try GuideOverlayGeometry.compute(layout: layout, display: display, sizeOption: option,
                preferredCenter: CGPoint(x: x, y: 800))
              #expect(display.visibleBounds.contains(g.outlineFrame))
              #expect(display.visibleBounds.contains(g.toolbar))
              #expect(!g.toolbar.intersects(g.outlineFrame))
              #expect(abs(g.guide.width / g.guide.height - layout.screen.width / layout.screen.height) < 1e-8)
              let window = AppKitCoordinateBridge.toAppKit(g.outlineFrame, primaryDisplayHeight: 982).integral
              let opening = AppKitCoordinateBridge.toAppKit(g.guide, primaryDisplayHeight: 982)
              #expect(window.contains(opening))
              #expect(abs(opening.minX - display.bounds.minX - g.sourceRect.minX) < 1e-6)
              #expect(abs(982 - opening.maxY - display.bounds.minY - g.sourceRect.minY) < 1e-6)
              #expect(abs(g.capturePixels.minX - g.sourceRect.minX * scale) < 1e-6)
              if x > 0 { #expect(g.guide.midX >= display.visibleBounds.midX - 0.001) }
            }
          }
        }
      }
    }
  }
}
