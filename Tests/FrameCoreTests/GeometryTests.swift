import Foundation
import FrameCore
import Testing

private let tolerance: CGFloat = 1e-6

private func makeRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
    CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
}

private func rectLeft(_ rect: CGRect) -> CGFloat { rect.origin.x }
private func rectTop(_ rect: CGRect) -> CGFloat { rect.origin.y }
private func rectWidth(_ rect: CGRect) -> CGFloat { rect.size.width }
private func rectHeight(_ rect: CGRect) -> CGFloat { rect.size.height }
private func rectRight(_ rect: CGRect) -> CGFloat { rect.origin.x + rect.size.width }
private func rectBottom(_ rect: CGRect) -> CGFloat { rect.origin.y + rect.size.height }
private func rectCenterX(_ rect: CGRect) -> CGFloat { rect.origin.x + rect.size.width / 2 }
private func rectCenterY(_ rect: CGRect) -> CGFloat { rect.origin.y + rect.size.height / 2 }

private func expectApprox(
    _ actual: CGFloat,
    _ expected: CGFloat,
    tolerance: CGFloat = tolerance,
    _ comment: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(abs(actual - expected) <= tolerance, comment, sourceLocation: sourceLocation)
}

private func expectRectApprox(
    _ actual: CGRect,
    _ expected: CGRect,
    tolerance: CGFloat = tolerance,
    _ comment: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(abs(rectLeft(actual) - rectLeft(expected)) <= tolerance, comment, sourceLocation: sourceLocation)
    #expect(abs(rectTop(actual) - rectTop(expected)) <= tolerance, comment, sourceLocation: sourceLocation)
    #expect(abs(rectWidth(actual) - rectWidth(expected)) <= tolerance, comment, sourceLocation: sourceLocation)
    #expect(abs(rectHeight(actual) - rectHeight(expected)) <= tolerance, comment, sourceLocation: sourceLocation)
}

private func expectPointApprox(
    _ actual: CGPoint,
    _ expected: CGPoint,
    tolerance: CGFloat = tolerance,
    _ comment: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(abs(actual.x - expected.x) <= tolerance, comment, sourceLocation: sourceLocation)
    #expect(abs(actual.y - expected.y) <= tolerance, comment, sourceLocation: sourceLocation)
}

private func expectGuideContainedAndMaximal(
    _ guide: CGRect,
    for screen: CGRect,
    in available: CGRect,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(rectWidth(guide) > 0, "Guide width must be positive", sourceLocation: sourceLocation)
    #expect(rectHeight(guide) > 0, "Guide height must be positive", sourceLocation: sourceLocation)

    // Strictly contained within available usable space.
    #expect(rectLeft(guide) >= rectLeft(available) - tolerance, "Guide overflows left edge", sourceLocation: sourceLocation)
    #expect(rectTop(guide) >= rectTop(available) - tolerance, "Guide overflows top edge", sourceLocation: sourceLocation)
    #expect(rectRight(guide) <= rectRight(available) + tolerance, "Guide overflows right edge", sourceLocation: sourceLocation)
    #expect(rectBottom(guide) <= rectBottom(available) + tolerance, "Guide overflows bottom edge", sourceLocation: sourceLocation)

    // Centered inside the available rectangle.
    expectApprox(rectCenterX(guide), rectCenterX(available), "Guide X center should match available X center", sourceLocation: sourceLocation)
    expectApprox(rectCenterY(guide), rectCenterY(available), "Guide Y center should match available Y center", sourceLocation: sourceLocation)

    // Preserves the screen pane's exact aspect ratio (uniform scaling on both axes).
    let scaleX = rectWidth(guide) / rectWidth(screen)
    let scaleY = rectHeight(guide) / rectHeight(screen)
    expectApprox(scaleX, scaleY, "Guide must scale screen pane uniformly", sourceLocation: sourceLocation)

    // Uses the largest valid scale: touches at least one axis and any larger scale overflows.
    let fillsWidth = abs(rectWidth(guide) - rectWidth(available)) <= tolerance
    let fillsHeight = abs(rectHeight(guide) - rectHeight(available)) <= tolerance
    #expect(fillsWidth || fillsHeight, "Guide should fill at least one dimension of available", sourceLocation: sourceLocation)

    let largerScale = scaleX * 1.001
    let overflowsWidth = rectWidth(screen) * largerScale > rectWidth(available) + tolerance
    let overflowsHeight = rectHeight(screen) * largerScale > rectHeight(available) + tolerance
    #expect(overflowsWidth || overflowsHeight, "A larger scale must overflow the available rectangle", sourceLocation: sourceLocation)
}

private enum FixtureOrientation: Sendable {
    case vertical
    case horizontal

    var orientation: Orientation {
        switch self {
        case .vertical: .vertical
        case .horizontal: .horizontal
        }
    }
}

private struct SpecFixture: Sendable, CustomTestStringConvertible {
    let name: String
    let canvas: CGSize
    let fixtureOrientation: FixtureOrientation
    let screenFraction: CGFloat
    let cameraEnabled: Bool
    let expectedScreen: CGRect
    let expectedCamera: CGRect?
    let available: CGRect
    let expectedGuide: CGRect

    var orientation: Orientation { fixtureOrientation.orientation }
    var testDescription: String { name }
}

private let specFixtures: [SpecFixture] = [
    SpecFixture(
        name: "Vertical, 60%",
        canvas: CGSize(width: 1080, height: 1920),
        fixtureOrientation: .vertical,
        screenFraction: 0.60,
        cameraEnabled: true,
        expectedScreen: makeRect(0, 0, 1080, 1152),
        expectedCamera: makeRect(0, 1152, 1080, 768),
        available: makeRect(0, 0, 1440, 864),
        expectedGuide: makeRect(315, 0, 810, 864)
    ),
    SpecFixture(
        name: "Vertical, 50%",
        canvas: CGSize(width: 1080, height: 1920),
        fixtureOrientation: .vertical,
        screenFraction: 0.50,
        cameraEnabled: true,
        expectedScreen: makeRect(0, 0, 1080, 960),
        expectedCamera: makeRect(0, 960, 1080, 960),
        available: makeRect(0, 0, 1440, 864),
        expectedGuide: makeRect(234, 0, 972, 864)
    ),
    SpecFixture(
        name: "Horizontal, 65%",
        canvas: CGSize(width: 1920, height: 1080),
        fixtureOrientation: .horizontal,
        screenFraction: 0.65,
        cameraEnabled: true,
        expectedScreen: makeRect(0, 0, 1248, 1080),
        expectedCamera: makeRect(1248, 0, 672, 1080),
        available: makeRect(0, 0, 1440, 900),
        expectedGuide: makeRect(200, 0, 1040, 900)
    ),
    SpecFixture(
        name: "Horizontal, 75%",
        canvas: CGSize(width: 1920, height: 1080),
        fixtureOrientation: .horizontal,
        screenFraction: 0.75,
        cameraEnabled: true,
        expectedScreen: makeRect(0, 0, 1440, 1080),
        expectedCamera: makeRect(1440, 0, 480, 1080),
        available: makeRect(0, 0, 800, 900),
        expectedGuide: makeRect(0, 150, 800, 600)
    ),
    SpecFixture(
        name: "Vertical, camera off",
        canvas: CGSize(width: 1080, height: 1920),
        fixtureOrientation: .vertical,
        screenFraction: 0.60,
        cameraEnabled: false,
        expectedScreen: makeRect(0, 0, 1080, 1920),
        expectedCamera: nil,
        available: makeRect(0, 0, 1440, 864),
        expectedGuide: makeRect(477, 0, 486, 864)
    ),
]

@Suite("Auto Frame Geometry Acceptance Tests")
private struct GeometryTests {

    // MARK: - 1. Spec Fixtures

    @Test("All five spec fixtures produce exact panes and guides", arguments: specFixtures)
    func fiveSpecFixtures(_ fixture: SpecFixture) throws {
        let layout = try FrameLayout(
            canvas: fixture.canvas,
            orientation: fixture.orientation,
            screenFraction: fixture.screenFraction,
            cameraEnabled: fixture.cameraEnabled
        )

        expectRectApprox(layout.screen, fixture.expectedScreen, "Screen pane mismatch for \(fixture.name)")

        if let expectedCamera = fixture.expectedCamera {
            let actualCamera = try #require(layout.camera, "Expected camera pane for \(fixture.name)")
            expectRectApprox(actualCamera, expectedCamera, "Camera pane mismatch for \(fixture.name)")
        } else {
            #expect(layout.camera == nil, "Expected nil camera pane for \(fixture.name)")
        }

        let guide = try layout.guide(in: fixture.available)
        expectRectApprox(guide, fixture.expectedGuide, "Guide mismatch for \(fixture.name)")
        expectGuideContainedAndMaximal(guide, for: layout.screen, in: fixture.available)
    }

    @Test("Default cameraEnabled parameter defaults to true and derives guide from screen pane, never full canvas")
    func defaultCameraEnabledAndScreenPaneDerivation() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.60
        )

        #expect(layout.camera != nil)
        expectRectApprox(layout.screen, makeRect(0, 0, 1080, 1152))

        let guide = try layout.guide(in: makeRect(0, 0, 1440, 864))
        let guideAspect = rectWidth(guide) / rectHeight(guide)
        let screenAspect = rectWidth(layout.screen) / rectHeight(layout.screen)
        let fullCanvasAspect: CGFloat = 1080.0 / 1920.0

        expectApprox(guideAspect, screenAspect)
        #expect(abs(guideAspect - fullCanvasAspect) > 0.1)
    }

    @Test("Horizontal camera off gives screen the full canvas and omits camera pane")
    func horizontalCameraOff() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1920, height: 1080),
            orientation: .horizontal,
            screenFraction: 0.65,
            cameraEnabled: false
        )

        expectRectApprox(layout.screen, makeRect(0, 0, 1920, 1080))
        #expect(layout.camera == nil)

        let available = makeRect(0, 0, 1440, 900)
        let guide = try layout.guide(in: available)
        // min(1440 / 1920, 900 / 1080) = 0.75 -> 1440 x 810 centered vertically at y = 45
        expectRectApprox(guide, makeRect(0, 45, 1440, 810))
        expectGuideContainedAndMaximal(guide, for: layout.screen, in: available)
    }

    // MARK: - 2. Containment and Maximality

    @Test("All five fixtures remain contained, centered, and maximal in inset available rectangles", arguments: specFixtures)
    func containmentInInsetAvailableRect(_ fixture: SpecFixture) throws {
        let layout = try FrameLayout(
            canvas: fixture.canvas,
            orientation: fixture.orientation,
            screenFraction: fixture.screenFraction,
            cameraEnabled: fixture.cameraEnabled
        )

        // Simulates Dock on left (72pt), menu bar on top (38pt), and clearance margins (16pt).
        let available = makeRect(88, 54, 1336, 794)
        let guide = try layout.guide(in: available)

        expectGuideContainedAndMaximal(guide, for: layout.screen, in: available)
    }

    @Test("Containment holds across width-constrained, height-constrained, exact-aspect, and upscaled spaces")
    func containmentAcrossAspectRegimes() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.60,
            cameraEnabled: true
        ) // screen: 1080 x 1152

        // Very wide strip -> height-constrained.
        let wideStrip = makeRect(10, 20, 3000, 300)
        let wideGuide = try layout.guide(in: wideStrip)
        expectApprox(rectHeight(wideGuide), 300)
        #expect(rectWidth(wideGuide) < 3000)
        expectGuideContainedAndMaximal(wideGuide, for: layout.screen, in: wideStrip)

        // Very tall narrow column -> width-constrained.
        let narrowColumn = makeRect(10, 20, 300, 2000)
        let narrowGuide = try layout.guide(in: narrowColumn)
        expectApprox(rectWidth(narrowGuide), 300)
        #expect(rectHeight(narrowGuide) < 2000)
        expectGuideContainedAndMaximal(narrowGuide, for: layout.screen, in: narrowColumn)

        // Exact aspect ratio match -> fills available completely.
        let exactMatch = makeRect(50, 40, 540, 576)
        let exactGuide = try layout.guide(in: exactMatch)
        expectRectApprox(exactGuide, exactMatch)
        expectGuideContainedAndMaximal(exactGuide, for: layout.screen, in: exactMatch)

        // Larger than canvas screen pane -> upscales uniformly while staying contained.
        let largeDisplay = makeRect(0, 0, 2560, 1440)
        let largeGuide = try layout.guide(in: largeDisplay)
        // scale = min(2560/1080, 1440/1152) = 1.25 -> 1350 x 1440 centered at x = 605
        expectRectApprox(largeGuide, makeRect(605, 0, 1350, 1440))
        expectGuideContainedAndMaximal(largeGuide, for: layout.screen, in: largeDisplay)
    }

    // MARK: - 3. Divider Changes and Rounding

    @Test("Vertical divider sweep partitions canvas cleanly and updates guide monotonically")
    func verticalDividerSweep() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let available = makeRect(0, 0, 1440, 864)
        let fractions: [CGFloat] = [0.25, 0.333, 0.40, 0.50, 0.60, 0.667, 0.75, 0.80]

        var previousScreenHeight: CGFloat = 0
        var previousCameraHeight: CGFloat = canvas.height + 1

        for fraction in fractions {
            let layout = try FrameLayout(
                canvas: canvas,
                orientation: .vertical,
                screenFraction: fraction,
                cameraEnabled: true
            )
            let camera = try #require(layout.camera)

            let expectedSplit = (canvas.height * fraction).rounded()
            expectRectApprox(layout.screen, makeRect(0, 0, canvas.width, expectedSplit))
            expectRectApprox(camera, makeRect(0, expectedSplit, canvas.width, canvas.height - expectedSplit))

            // Exact partition: integer pixel split, zero gap, zero overlap.
            expectApprox(rectHeight(layout.screen), rectHeight(layout.screen).rounded())
            expectApprox(rectBottom(layout.screen), rectTop(camera))
            expectApprox(rectHeight(layout.screen) + rectHeight(camera), canvas.height)

            #expect(rectHeight(layout.screen) > previousScreenHeight)
            #expect(rectHeight(camera) < previousCameraHeight)
            previousScreenHeight = rectHeight(layout.screen)
            previousCameraHeight = rectHeight(camera)

            let guide = try layout.guide(in: available)
            expectGuideContainedAndMaximal(guide, for: layout.screen, in: available)
        }

        // Verify transition from width-bound (25%) to height-bound (50%, 60%, 75%) in 1440 x 864.
        let guide25 = try FrameLayout(canvas: canvas, orientation: .vertical, screenFraction: 0.25).guide(in: available)
        let guide50 = try FrameLayout(canvas: canvas, orientation: .vertical, screenFraction: 0.50).guide(in: available)
        let guide60 = try FrameLayout(canvas: canvas, orientation: .vertical, screenFraction: 0.60).guide(in: available)
        let guide75 = try FrameLayout(canvas: canvas, orientation: .vertical, screenFraction: 0.75).guide(in: available)

        expectRectApprox(guide25, makeRect(0, 112, 1440, 640))
        expectRectApprox(guide50, makeRect(234, 0, 972, 864))
        expectRectApprox(guide60, makeRect(315, 0, 810, 864))
        expectRectApprox(guide75, makeRect(396, 0, 648, 864))
        #expect(rectWidth(guide50) > rectWidth(guide60))
        #expect(rectWidth(guide60) > rectWidth(guide75))
    }

    @Test("Horizontal divider sweep partitions canvas cleanly and updates guide in wide and narrow spaces")
    func horizontalDividerSweep() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let wideAvailable = makeRect(0, 0, 1440, 900)
        let narrowAvailable = makeRect(0, 0, 800, 900)
        let fractions: [CGFloat] = [0.25, 0.333, 0.50, 0.65, 0.667, 0.75, 0.80]

        var previousScreenWidth: CGFloat = 0
        var previousCameraWidth: CGFloat = canvas.width + 1

        for fraction in fractions {
            let layout = try FrameLayout(
                canvas: canvas,
                orientation: .horizontal,
                screenFraction: fraction,
                cameraEnabled: true
            )
            let camera = try #require(layout.camera)

            let expectedSplit = (canvas.width * fraction).rounded()
            expectRectApprox(layout.screen, makeRect(0, 0, expectedSplit, canvas.height))
            expectRectApprox(camera, makeRect(expectedSplit, 0, canvas.width - expectedSplit, canvas.height))

            // Exact partition: integer pixel split, zero gap, zero overlap.
            expectApprox(rectWidth(layout.screen), rectWidth(layout.screen).rounded())
            expectApprox(rectRight(layout.screen), rectLeft(camera))
            expectApprox(rectWidth(layout.screen) + rectWidth(camera), canvas.width)

            #expect(rectWidth(layout.screen) > previousScreenWidth)
            #expect(rectWidth(camera) < previousCameraWidth)
            previousScreenWidth = rectWidth(layout.screen)
            previousCameraWidth = rectWidth(camera)

            let wideGuide = try layout.guide(in: wideAvailable)
            expectGuideContainedAndMaximal(wideGuide, for: layout.screen, in: wideAvailable)

            let narrowGuide = try layout.guide(in: narrowAvailable)
            expectGuideContainedAndMaximal(narrowGuide, for: layout.screen, in: narrowAvailable)
        }

        // In 1440 x 900 (height-bound), increasing horizontal fraction widens the guide.
        let wide50 = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.50).guide(in: wideAvailable)
        let wide65 = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.65).guide(in: wideAvailable)
        let wide75 = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.75).guide(in: wideAvailable)
        expectRectApprox(wide50, makeRect(320, 0, 800, 900))
        expectRectApprox(wide65, makeRect(200, 0, 1040, 900))
        expectRectApprox(wide75, makeRect(120, 0, 1200, 900))

        // In 800 x 900 (width-bound), increasing horizontal fraction shrinks guide height.
        let narrow50 = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.50).guide(in: narrowAvailable)
        let narrow75 = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.75).guide(in: narrowAvailable)
        expectRectApprox(narrow50, makeRect(0, 0, 800, 900))
        expectRectApprox(narrow75, makeRect(0, 150, 800, 600))
    }

    @Test("Split is rounded once in output pixels and guide derives from rounded pane rather than unrounded fraction")
    func singleRoundingAndOddCanvasDimensions() throws {
        // 101 * 0.334 = 33.734 -> rounds once to 34; remainder = 67.
        let verticalSmall = try FrameLayout(
            canvas: CGSize(width: 100, height: 101),
            orientation: .vertical,
            screenFraction: 0.334,
            cameraEnabled: true
        )
        let verticalCamera = try #require(verticalSmall.camera)
        expectRectApprox(verticalSmall.screen, makeRect(0, 0, 100, 34))
        expectRectApprox(verticalCamera, makeRect(0, 34, 100, 67))

        let squareAvailable = makeRect(0, 0, 340, 340)
        let verticalGuide = try verticalSmall.guide(in: squareAvailable)
        // Rounded aspect ratio is 100/34; unrounded 100/33.734 would give height 114.6956 instead of 115.6.
        expectRectApprox(verticalGuide, makeRect(0, 112.2, 340, 115.6))

        let horizontalSmall = try FrameLayout(
            canvas: CGSize(width: 101, height: 100),
            orientation: .horizontal,
            screenFraction: 0.334,
            cameraEnabled: true
        )
        let horizontalCamera = try #require(horizontalSmall.camera)
        expectRectApprox(horizontalSmall.screen, makeRect(0, 0, 34, 100))
        expectRectApprox(horizontalCamera, makeRect(34, 0, 67, 100))

        let horizontalGuide = try horizontalSmall.guide(in: squareAvailable)
        expectRectApprox(horizontalGuide, makeRect(112.2, 0, 115.6, 340))

        // Odd full-HD-like dimensions.
        let oddVertical = try FrameLayout(
            canvas: CGSize(width: 1081, height: 1921),
            orientation: .vertical,
            screenFraction: 0.60,
            cameraEnabled: true
        ) // 1921 * 0.6 = 1152.6 -> 1153; remainder 768
        let oddVerticalCam = try #require(oddVertical.camera)
        expectRectApprox(oddVertical.screen, makeRect(0, 0, 1081, 1153))
        expectRectApprox(oddVerticalCam, makeRect(0, 1153, 1081, 768))
        let oddVerticalGuide = try oddVertical.guide(in: makeRect(0, 0, 1440, 864))
        expectGuideContainedAndMaximal(oddVerticalGuide, for: oddVertical.screen, in: makeRect(0, 0, 1440, 864))

        let oddHorizontal = try FrameLayout(
            canvas: CGSize(width: 1921, height: 1081),
            orientation: .horizontal,
            screenFraction: 0.40,
            cameraEnabled: true
        ) // 1921 * 0.4 = 768.4 -> 768; remainder 1153
        let oddHorizontalCam = try #require(oddHorizontal.camera)
        expectRectApprox(oddHorizontal.screen, makeRect(0, 0, 768, 1081))
        expectRectApprox(oddHorizontalCam, makeRect(768, 0, 1153, 1081))
        let oddHorizontalGuide = try oddHorizontal.guide(in: makeRect(0, 0, 1440, 900))
        expectGuideContainedAndMaximal(oddHorizontalGuide, for: oddHorizontal.screen, in: makeRect(0, 0, 1440, 900))
    }

    @Test("Turning camera off ignores screenFraction changes")
    func cameraOffIgnoresDividerChanges() throws {
        let available = makeRect(0, 0, 1440, 864)
        let layoutA = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.35,
            cameraEnabled: false
        )
        let layoutB = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.75,
            cameraEnabled: false
        )

        #expect(layoutA.camera == nil)
        #expect(layoutB.camera == nil)
        expectRectApprox(layoutA.screen, layoutB.screen)
        expectRectApprox(try layoutA.guide(in: available), try layoutB.guide(in: available))
    }

    // MARK: - 4. Negative Origins (Secondary Monitors)

    @Test("All five fixtures pass on a negative-origin left display at 1x and 2x scale", arguments: specFixtures)
    func allFixturesOnNegativeOriginDisplay(_ fixture: SpecFixture) throws {
        let layout = try FrameLayout(
            canvas: fixture.canvas,
            orientation: fixture.orientation,
            screenFraction: fixture.screenFraction,
            cameraEnabled: fixture.cameraEnabled
        )

        let display = makeRect(-1440, 0, 1440, 900)
        let topInset: CGFloat = 900 - rectHeight(fixture.available) // 36pt for 864-tall fixtures, 0pt for 900-tall fixtures
        let negativeAvailable = makeRect(
            rectLeft(display),
            rectTop(display) + topInset,
            rectWidth(fixture.available),
            rectHeight(fixture.available)
        )

        let guide = try layout.guide(in: negativeAvailable)
        let expectedGlobalGuide = makeRect(
            rectLeft(negativeAvailable) + rectLeft(fixture.expectedGuide),
            rectTop(negativeAvailable) + rectTop(fixture.expectedGuide),
            rectWidth(fixture.expectedGuide),
            rectHeight(fixture.expectedGuide)
        )
        expectRectApprox(guide, expectedGlobalGuide, "Global guide mismatch on negative-origin display for \(fixture.name)")
        expectGuideContainedAndMaximal(guide, for: layout.screen, in: negativeAvailable)
        #expect(rectLeft(guide) < 0, "Guide X origin should remain in negative global coordinates")

        let expectedLocalX = rectLeft(expectedGlobalGuide) - rectLeft(display)
        let expectedLocalY = rectTop(expectedGlobalGuide) - rectTop(display)

        for scale in [CGFloat(1.0), CGFloat(2.0)] {
            let pixels = try Coordinates.pixels(guide, display: display, scale: scale)
            let expectedPixels = makeRect(
                expectedLocalX * scale,
                expectedLocalY * scale,
                rectWidth(fixture.expectedGuide) * scale,
                rectHeight(fixture.expectedGuide) * scale
            )
            expectRectApprox(pixels, expectedPixels, "Display-local pixels mismatch at \(scale)x for \(fixture.name)")
            #expect(rectLeft(pixels) >= -tolerance)
            #expect(rectTop(pixels) >= -tolerance)
            #expect(rectRight(pixels) <= rectWidth(display) * scale + tolerance)
            #expect(rectBottom(pixels) <= rectHeight(display) * scale + tolerance)
        }
    }

    @Test("Negative X and negative Y display origin translates once to display-local pixels")
    func negativeXAndYDisplayOrigin() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1920, height: 1080),
            orientation: .horizontal,
            screenFraction: 0.65,
            cameraEnabled: true
        ) // screen: 1248 x 1080

        let display = makeRect(-1920, -1080, 1920, 1080)
        let available = makeRect(-1880, -1044, 1440, 900) // offset (+40, +36) inside display

        let guide = try layout.guide(in: available)
        // Guide size 1040 x 900, centered in available -> (-1680, -1044, 1040, 900).
        expectRectApprox(guide, makeRect(-1680, -1044, 1040, 900))
        expectGuideContainedAndMaximal(guide, for: layout.screen, in: available)

        // Local origin: (-1680 - (-1920), -1044 - (-1080)) = (240, 36).
        let pixels1x = try Coordinates.pixels(guide, display: display, scale: 1.0)
        expectRectApprox(pixels1x, makeRect(240, 36, 1040, 900))

        let pixels2x = try Coordinates.pixels(guide, display: display, scale: 2.0)
        expectRectApprox(pixels2x, makeRect(480, 72, 2080, 1800))
    }

    @Test("Above-primary negative Y display and right-of-primary positive X display translate accurately")
    func aboveAndRightSecondaryDisplays() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.60,
            cameraEnabled: true
        )

        // Monitor directly above primary (y < 0).
        let aboveDisplay = makeRect(0, -900, 1440, 900)
        let aboveAvailable = makeRect(0, -864, 1440, 864)
        let aboveGuide = try layout.guide(in: aboveAvailable)
        expectRectApprox(aboveGuide, makeRect(315, -864, 810, 864))
        expectRectApprox(
            try Coordinates.pixels(aboveGuide, display: aboveDisplay, scale: 2.0),
            makeRect(630, 72, 1620, 1728)
        )

        // Monitor to the right and shifted down (x > 0, y > 0).
        let rightDisplay = makeRect(1440, 120, 1440, 900)
        let rightAvailable = makeRect(1440, 156, 1440, 864)
        let rightGuide = try layout.guide(in: rightAvailable)
        expectRectApprox(rightGuide, makeRect(1755, 156, 810, 864))
        expectRectApprox(
            try Coordinates.pixels(rightGuide, display: rightDisplay, scale: 2.0),
            makeRect(630, 72, 1620, 1728)
        )
    }

    // MARK: - 5. Pointer Mapping

    @Test("Pointer mapping covers all four corners, edge midpoints, center, and top-left axis direction")
    func pointerMappingCornersEdgesAndInterior() throws {
        let guide = makeRect(315, 36, 810, 864)

        // Four corners in top-left coordinates.
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 315, y: 36), in: guide)), CGPoint(x: 0, y: 0))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 1125, y: 36), in: guide)), CGPoint(x: 1, y: 0))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 315, y: 900), in: guide)), CGPoint(x: 0, y: 1))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 1125, y: 900), in: guide)), CGPoint(x: 1, y: 1))

        // Four edge midpoints (exact boundary points).
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 720, y: 36), in: guide)), CGPoint(x: 0.5, y: 0))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 720, y: 900), in: guide)), CGPoint(x: 0.5, y: 1))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 315, y: 468), in: guide)), CGPoint(x: 0, y: 0.5))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 1125, y: 468), in: guide)), CGPoint(x: 1, y: 0.5))

        // Center.
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: 720, y: 468), in: guide)), CGPoint(x: 0.5, y: 0.5))

        // Asymmetric interior point confirms X grows right and Y grows downward (top-left origin).
        let interior = CGPoint(x: 315 + 0.25 * 810, y: 36 + 0.75 * 864)
        expectPointApprox(try #require(Coordinates.normalized(interior, in: guide)), CGPoint(x: 0.25, y: 0.75))
    }

    @Test("Center click maps to (0.5, 0.5) for every fixture in both orientations", arguments: specFixtures)
    func centerClickMapsToHalfHalfAcrossFixtures(_ fixture: SpecFixture) throws {
        let layout = try FrameLayout(
            canvas: fixture.canvas,
            orientation: fixture.orientation,
            screenFraction: fixture.screenFraction,
            cameraEnabled: fixture.cameraEnabled
        )
        let guide = try layout.guide(in: fixture.available)
        let center = CGPoint(x: rectCenterX(guide), y: rectCenterY(guide))

        let mapped = try #require(Coordinates.normalized(center, in: guide))
        expectPointApprox(mapped, CGPoint(x: 0.5, y: 0.5), "Center click failed for \(fixture.name)")
    }

    @Test("Pointer mapping works on negative-origin and fractional guides")
    func pointerMappingNegativeAndFractionalGuides() throws {
        let negativeGuide = makeRect(-1125, -864, 810, 864)
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: -1125, y: -864), in: negativeGuide)), CGPoint(x: 0, y: 0))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: -315, y: -864), in: negativeGuide)), CGPoint(x: 1, y: 0))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: -1125, y: 0), in: negativeGuide)), CGPoint(x: 0, y: 1))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: -315, y: 0), in: negativeGuide)), CGPoint(x: 1, y: 1))
        expectPointApprox(try #require(Coordinates.normalized(CGPoint(x: -720, y: -432), in: negativeGuide)), CGPoint(x: 0.5, y: 0.5))

        let fractionalGuide = makeRect(171.875, 12.25, 656.25, 700)
        let point = CGPoint(x: 171.875 + 0.4 * 656.25, y: 12.25 + 0.6 * 700)
        expectPointApprox(try #require(Coordinates.normalized(point, in: fractionalGuide)), CGPoint(x: 0.4, y: 0.6))
    }

    // MARK: - 6. Outside Clicks

    @Test("Clicks just outside every edge and corner return nil")
    func outsideClicksReturnNil() {
        let guide = makeRect(315, 36, 810, 864)
        let left = rectLeft(guide)
        let right = rectRight(guide)
        let top = rectTop(guide)
        let bottom = rectBottom(guide)
        let midX = rectCenterX(guide)
        let midY = rectCenterY(guide)

        let deltas: [CGFloat] = [1e-4, 1.0, 50.0]
        for delta in deltas {
            // Outside each edge.
            #expect(Coordinates.normalized(CGPoint(x: left - delta, y: midY), in: guide) == nil)
            #expect(Coordinates.normalized(CGPoint(x: right + delta, y: midY), in: guide) == nil)
            #expect(Coordinates.normalized(CGPoint(x: midX, y: top - delta), in: guide) == nil)
            #expect(Coordinates.normalized(CGPoint(x: midX, y: bottom + delta), in: guide) == nil)

            // Outside each corner diagonally.
            #expect(Coordinates.normalized(CGPoint(x: left - delta, y: top - delta), in: guide) == nil)
            #expect(Coordinates.normalized(CGPoint(x: right + delta, y: top - delta), in: guide) == nil)
            #expect(Coordinates.normalized(CGPoint(x: left - delta, y: bottom + delta), in: guide) == nil)
            #expect(Coordinates.normalized(CGPoint(x: right + delta, y: bottom + delta), in: guide) == nil)
        }

        // Non-finite points.
        #expect(Coordinates.normalized(CGPoint(x: .nan, y: midY), in: guide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: midX, y: .nan), in: guide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: .infinity, y: midY), in: guide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: midX, y: -.infinity), in: guide) == nil)
    }

    @Test("Clicks inside available margins outside the guide and on negative-origin outside edges return nil")
    func outsideClicksInAvailableMarginsAndNegativeOrigin() throws {
        // Vertical pillarboxed case: guide occupies x in [315, 1125] inside available [0, 1440].
        let verticalLayout = try FrameLayout(canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: 0.60)
        let verticalGuide = try verticalLayout.guide(in: makeRect(0, 0, 1440, 864))
        #expect(Coordinates.normalized(CGPoint(x: 100, y: 432), in: verticalGuide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: 1300, y: 432), in: verticalGuide) == nil)

        // Horizontal letterboxed case: guide occupies y in [150, 750] inside available [0, 900].
        let horizontalLayout = try FrameLayout(canvas: CGSize(width: 1920, height: 1080), orientation: .horizontal, screenFraction: 0.75)
        let horizontalGuide = try horizontalLayout.guide(in: makeRect(0, 0, 800, 900))
        #expect(Coordinates.normalized(CGPoint(x: 400, y: 75), in: horizontalGuide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: 400, y: 825), in: horizontalGuide) == nil)

        // Negative-origin guide outside edges.
        let negativeGuide = makeRect(-1125, -864, 810, 864)
        #expect(Coordinates.normalized(CGPoint(x: -1125.001, y: -432), in: negativeGuide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: -314.999, y: -432), in: negativeGuide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: -720, y: -864.001), in: negativeGuide) == nil)
        #expect(Coordinates.normalized(CGPoint(x: -720, y: 0.001), in: negativeGuide) == nil)

        // Degenerate zero-sized guides.
        #expect(Coordinates.normalized(CGPoint(x: 10, y: 10), in: makeRect(10, 10, 0, 100)) == nil)
        #expect(Coordinates.normalized(CGPoint(x: 10, y: 10), in: makeRect(10, 10, 100, 0)) == nil)
    }

    // MARK: - 7. Retina Scale and Fractional Pixels

    @Test("First fixture at 2x Retina yields 1620x1728 pixels with uniform 2/3 downscale on both axes")
    func retinaScaleFirstFixtureVector() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.60,
            cameraEnabled: true
        )
        let display = makeRect(0, 0, 1440, 900)
        let available = makeRect(0, 36, 1440, 864)
        let guide = try layout.guide(in: available)

        let pixels2x = try Coordinates.pixels(guide, display: display, scale: 2.0)
        expectRectApprox(pixels2x, makeRect(630, 72, 1620, 1728))

        let downscaleX = rectWidth(layout.screen) / rectWidth(pixels2x)
        let downscaleY = rectHeight(layout.screen) / rectHeight(pixels2x)
        expectApprox(downscaleX, 2.0 / 3.0)
        expectApprox(downscaleY, 2.0 / 3.0)
        expectApprox(downscaleX, downscaleY)

        // 1x display must not apply a fixed 2x multiplier.
        let pixels1x = try Coordinates.pixels(guide, display: display, scale: 1.0)
        expectRectApprox(pixels1x, makeRect(315, 36, 810, 864))
    }

    @Test("All five fixtures scale cleanly on 1x and 2x displays with uniform axis ratios", arguments: specFixtures)
    func allFixturesAt1xAnd2xScales(_ fixture: SpecFixture) throws {
        let layout = try FrameLayout(
            canvas: fixture.canvas,
            orientation: fixture.orientation,
            screenFraction: fixture.screenFraction,
            cameraEnabled: fixture.cameraEnabled
        )
        let display = makeRect(0, 0, 1440, 900)
        let guide = try layout.guide(in: fixture.available)

        for scale in [CGFloat(1.0), CGFloat(2.0)] {
            let pixels = try Coordinates.pixels(guide, display: display, scale: scale)
            let expectedPixels = makeRect(
                rectLeft(fixture.expectedGuide) * scale,
                rectTop(fixture.expectedGuide) * scale,
                rectWidth(fixture.expectedGuide) * scale,
                rectHeight(fixture.expectedGuide) * scale
            )
            expectRectApprox(pixels, expectedPixels, "Pixel rect mismatch at \(scale)x for \(fixture.name)")

            let ratioX = rectWidth(layout.screen) / rectWidth(pixels)
            let ratioY = rectHeight(layout.screen) / rectHeight(pixels)
            expectApprox(ratioX, ratioY, "Axes must scale uniformly at \(scale)x for \(fixture.name)")
        }
    }

    @Test("Fractional pixel geometry is preserved across 1x, 1.5x, 2x, and 3x scales")
    func fractionalPixelsPreservedWithoutPrematureRounding() throws {
        let display = makeRect(0, 0, 1440, 900)
        let fractionalGuide = makeRect(10.25, 20.75, 333.33, 444.44)

        expectRectApprox(
            try Coordinates.pixels(fractionalGuide, display: display, scale: 1.0),
            makeRect(10.25, 20.75, 333.33, 444.44)
        )
        expectRectApprox(
            try Coordinates.pixels(fractionalGuide, display: display, scale: 1.5),
            makeRect(15.375, 31.125, 499.995, 666.66)
        )
        expectRectApprox(
            try Coordinates.pixels(fractionalGuide, display: display, scale: 2.0),
            makeRect(20.5, 41.5, 666.66, 888.88)
        )
        expectRectApprox(
            try Coordinates.pixels(fractionalGuide, display: display, scale: 3.0),
            makeRect(30.75, 62.25, 999.99, 1333.32)
        )

        // Same fractional geometry on a negative-origin display yields identical display-local fractional pixels.
        let negativeDisplay = makeRect(-1440, -900, 1440, 900)
        let negativeFractionalGuide = makeRect(-1429.75, -879.25, 333.33, 444.44)
        expectRectApprox(
            try Coordinates.pixels(negativeFractionalGuide, display: negativeDisplay, scale: 2.0),
            makeRect(20.5, 41.5, 666.66, 888.88)
        )

        // End-to-end fractional guide from FrameLayout preserves exact aspect ratio in pixels.
        let layout = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.60,
            cameraEnabled: true
        )
        let endToEndDisplay = makeRect(0, 0, 1000, 700)
        let guide = try layout.guide(in: endToEndDisplay)
        // 1080 * (700 / 1152) = 656.25; x = (1000 - 656.25) / 2 = 171.875.
        expectRectApprox(guide, makeRect(171.875, 0, 656.25, 700))

        let pixels1x = try Coordinates.pixels(guide, display: endToEndDisplay, scale: 1.0)
        expectRectApprox(pixels1x, makeRect(171.875, 0, 656.25, 700))

        let pixels2x = try Coordinates.pixels(guide, display: endToEndDisplay, scale: 2.0)
        expectRectApprox(pixels2x, makeRect(343.75, 0, 1312.5, 1400))
        expectApprox(
            rectWidth(pixels2x) / rectHeight(pixels2x),
            rectWidth(layout.screen) / rectHeight(layout.screen)
        )
    }

    // MARK: - 8. Invalid Inputs

    @Test("FrameLayout rejects invalid canvas sizes and out-of-range screen fractions")
    func frameLayoutRejectsInvalidInputs() {
        #expect(throws: (any Error).self) {
            _ = try FrameLayout(canvas: CGSize(width: 0, height: 1920), orientation: .vertical, screenFraction: 0.6)
        }
        #expect(throws: (any Error).self) {
            _ = try FrameLayout(canvas: CGSize(width: 1080, height: 0), orientation: .vertical, screenFraction: 0.6)
        }
        #expect(throws: (any Error).self) {
            _ = try FrameLayout(canvas: CGSize(width: -1080, height: 1920), orientation: .vertical, screenFraction: 0.6)
        }
        #expect(throws: (any Error).self) {
            _ = try FrameLayout(canvas: CGSize(width: CGFloat.nan, height: 1920), orientation: .vertical, screenFraction: 0.6)
        }
        #expect(throws: (any Error).self) {
            _ = try FrameLayout(canvas: CGSize(width: 1080, height: CGFloat.infinity), orientation: .vertical, screenFraction: 0.6)
        }

        for badFraction in [CGFloat(-0.2), CGFloat(0.0), CGFloat(1.0), CGFloat(1.2), CGFloat.nan, CGFloat.infinity] {
            #expect(throws: (any Error).self) {
                _ = try FrameLayout(
                    canvas: CGSize(width: 1080, height: 1920),
                    orientation: .vertical,
                    screenFraction: badFraction,
                    cameraEnabled: true
                )
            }
        }
    }

    @Test("guide(in:) and Coordinates.pixels reject invalid rectangles and scales")
    func guideAndPixelsRejectInvalidInputs() throws {
        let layout = try FrameLayout(
            canvas: CGSize(width: 1080, height: 1920),
            orientation: .vertical,
            screenFraction: 0.60
        )

        #expect(throws: (any Error).self) {
            _ = try layout.guide(in: makeRect(0, 0, 0, 864))
        }
        #expect(throws: (any Error).self) {
            _ = try layout.guide(in: makeRect(0, 0, 1440, 0))
        }
        #expect(throws: (any Error).self) {
            _ = try layout.guide(in: makeRect(0, 0, .nan, 864))
        }
        #expect(throws: (any Error).self) {
            _ = try layout.guide(in: makeRect(0, 0, 1440, .infinity))
        }

        let validGuide = makeRect(315, 36, 810, 864)
        let validDisplay = makeRect(0, 0, 1440, 900)

        for badScale in [CGFloat(-2.0), CGFloat(0.0), CGFloat.nan, CGFloat.infinity] {
            #expect(throws: (any Error).self) {
                _ = try Coordinates.pixels(validGuide, display: validDisplay, scale: badScale)
            }
        }

        #expect(throws: (any Error).self) {
            _ = try Coordinates.pixels(makeRect(0, 0, 0, 100), display: validDisplay, scale: 2.0)
        }
        #expect(throws: (any Error).self) {
            _ = try Coordinates.pixels(makeRect(0, 0, 100, 0), display: validDisplay, scale: 2.0)
        }
        #expect(throws: (any Error).self) {
            _ = try Coordinates.pixels(validGuide, display: makeRect(0, 0, 0, 900), scale: 2.0)
        }
        #expect(throws: (any Error).self) {
            _ = try Coordinates.pixels(validGuide, display: makeRect(0, 0, 1440, 0), scale: 2.0)
        }
    }
}
