import CoreGraphics
import CoreImage
import Foundation
import FrameCore
import FrameEngine
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite("Camera & Composition Pixel Rendering")
struct CameraAndCompositionRenderTests {

  // MARK: - Floating Camera Shapes

  @Test("Floating camera circle, roundedRectangle, and rectangle produce distinct corner masks ordered circle < rounded < rectangle")
  func floatingCameraShapesCornerMasks() throws {
    let compositor = SceneCompositor()
    let canvas = CGSize(width: 400, height: 400)
    let screen = solidImage(r: 1, g: 0, b: 0, size: canvas) // RED screen
    let camera = solidImage(r: 0, g: 1, b: 0, size: canvas) // GREEN 1:1 camera
    let bubble = CameraBubble(size: 0.5, x: 0.5, y: 0.5)     // centered 200x200 at (100, 100)

    func renderShape(_ shape: CameraShape) throws -> CGImage {
      let style = CameraOverlayStyle(shape: shape, cornerRadius: 0.25, border: .none, shadow: .none)
      let overlayRect = CameraPlacementGeometry.overlayFrame(
        for: bubble,
        style: style,
        cameraSourceSize: canvas,
        in: canvas
      )
      #expect(abs(overlayRect.minX - 100) < 0.5 && abs(overlayRect.minY - 100) < 0.5)
      #expect(abs(overlayRect.width - 200) < 0.5 && abs(overlayRect.height - 200) < 0.5)

      let layout = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.6, cameraEnabled: false)
        .withFloatingCamera(overlayRect, in: canvas)
      let transform = CameraTransform(mirrored: false, bubble: bubble, overlayStyle: style)
      let spec = SceneRenderSpec(canvasSize: canvas, layout: layout, cameraTransform: transform)
      return try #require(compositor.renderCGImage(screenImage: screen, cameraImage: camera, spec: spec))
    }

    let circleImg = try renderShape(.circle)
    let roundedImg = try renderShape(.roundedRectangle)
    let rectImg = try renderShape(.rectangle)

    // Center (200, 200) is GREEN camera in all 3 shapes.
    #expect(try isGreen(pixel(in: circleImg, x: 200, y: 200)))
    #expect(try isGreen(pixel(in: roundedImg, x: 200, y: 200)))
    #expect(try isGreen(pixel(in: rectImg, x: 200, y: 200)))

    // Extreme top-left corner (104, 104) is RED screen for circle & roundedRectangle, GREEN camera for rectangle.
    #expect(try isRed(pixel(in: circleImg, x: 104, y: 104)))
    #expect(try isRed(pixel(in: roundedImg, x: 104, y: 104)))
    #expect(try isGreen(pixel(in: rectImg, x: 104, y: 104)))

    // Intermediate diagonal point (122, 122): outside circle (dist 110.3 > 100), inside rounded corner (dist 39.6 < 50).
    #expect(try isRed(pixel(in: circleImg, x: 122, y: 122)))
    #expect(try isGreen(pixel(in: roundedImg, x: 122, y: 122)))
    #expect(try isGreen(pixel(in: rectImg, x: 122, y: 122)))

    // Area ordering: circle < roundedRectangle < rectangle strictly inside the 200x200 overlay bounding box.
    let box = CGRect(x: 100, y: 100, width: 200, height: 200)
    let circleGreen = try countGreenPixels(in: circleImg, region: box)
    let roundedGreen = try countGreenPixels(in: roundedImg, region: box)
    let rectGreen = try countGreenPixels(in: rectImg, region: box)
    #expect(circleGreen < roundedGreen)
    #expect(roundedGreen < rectGreen)
  }

  // MARK: - Camera Border & Drop Shadow

  @Test("Camera border and drop shadow visibly affect perimeter/outside pixels while default .none leaves outside untouched")
  func cameraBorderAndDropShadow() throws {
    let compositor = SceneCompositor()
    let canvas = CGSize(width: 400, height: 400)
    let screen = solidImage(r: 1, g: 0, b: 0, size: canvas) // RED screen
    let camera = solidImage(r: 0, g: 0, b: 1, size: canvas) // BLUE camera
    let bubble = CameraBubble(size: 0.5, x: 0.5, y: 0.5)     // centered 200x200 at (100, 100)

    func render(style: CameraOverlayStyle) throws -> CGImage {
      let overlayRect = CameraPlacementGeometry.overlayFrame(
        for: bubble,
        style: style,
        cameraSourceSize: canvas,
        in: canvas
      )
      let layout = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.6, cameraEnabled: false)
        .withFloatingCamera(overlayRect, in: canvas)
      let transform = CameraTransform(mirrored: false, bubble: bubble, overlayStyle: style)
      let spec = SceneRenderSpec(canvasSize: canvas, layout: layout, cameraTransform: transform)
      return try #require(compositor.renderCGImage(screenImage: screen, cameraImage: camera, spec: spec))
    }

    // 1. Default circle with .none border & .none shadow keeps outside pixels pure RED untouched.
    let defaultCircle = try render(style: .defaultCircle)
    #expect(try isRed(pixel(in: defaultCircle, x: 102, y: 102)))
    #expect(try isRed(pixel(in: defaultCircle, x: 200, y: 306)))

    // 2. Plain rectangle without border/shadow has pure BLUE at top inner perimeter (200, 102) and pure RED outside (200, 306).
    let plainRect = try render(style: CameraOverlayStyle(shape: .rectangle, border: .none, shadow: .none))
    #expect(try isBlue(pixel(in: plainRect, x: 200, y: 102)))
    #expect(try isRed(pixel(in: plainRect, x: 200, y: 306)))

    // 3. Enabled bright green border visibly changes perimeter pixel (200, 102) without touching exterior (200, 315).
    let borderedRect = try render(
      style: CameraOverlayStyle(
        shape: .rectangle,
        border: CameraBorderStyle(width: 16, colorHex: "#00FF00", opacity: 1.0),
        shadow: .none
      )
    )
    let perimeterPixel = try pixel(in: borderedRect, x: 200, y: 102)
    #expect(isGreen(perimeterPixel))
    #expect(try isRed(pixel(in: borderedRect, x: 200, y: 315)))

    // 4. Enabled drop shadow visibly darkens exterior pixel below overlay (200, 306) compared to plain baseline.
    let shadowedRect = try render(
      style: CameraOverlayStyle(
        shape: .rectangle,
        border: .none,
        shadow: CameraShadowStyle(radius: 36, opacity: 0.9, offsetY: 16)
      )
    )
    let baselineOutside = try pixel(in: plainRect, x: 200, y: 306)
    let shadowedOutside = try pixel(in: shadowedRect, x: 200, y: 306)
    #expect(baselineOutside[0] >= 250)
    #expect(Int(shadowedOutside[0]) < Int(baselineOutside[0]) - 40)
  }

  // MARK: - Camera Source Crop + Mirror Independence

  @Test("Camera sourceCrop and mirrored render exact 4-quadrant pixels independent of overlay placement")
  func sourceCropAndMirrorIndependentOfPlacement() throws {
    let compositor = SceneCompositor()
    let canvas = CGSize(width: 400, height: 400)
    let screen = solidImage(r: 0.2, g: 0.2, b: 0.2, size: canvas)
    let cameraSize = CGSize(width: 200, height: 200)
    let camera = fourQuadrantCameraImage(size: cameraSize) // TL=Red, TR=Green, BL=Blue, BR=Yellow
    let style = CameraOverlayStyle(shape: .rectangle, border: .none, shadow: .none)

    let placements = [
      CameraBubble(size: 0.40, x: 0.05, y: 0.05), // top-left placement
      CameraBubble(size: 0.40, x: 0.95, y: 0.95), // bottom-right placement
    ]

    func renderOverlay(
      bubble: CameraBubble,
      crop: CameraSourceCrop,
      mirrored: Bool
    ) throws -> (image: CGImage, rect: CGRect) {
      let rect = CameraPlacementGeometry.overlayFrame(
        for: bubble,
        style: style,
        sourceCrop: crop,
        cameraSourceSize: cameraSize,
        in: canvas
      )
      let layout = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.6, cameraEnabled: false)
        .withFloatingCamera(rect, in: canvas)
      let transform = CameraTransform(
        mirrored: mirrored,
        bubble: bubble,
        overlayStyle: style,
        sourceCrop: crop
      )
      let spec = SceneRenderSpec(canvasSize: canvas, layout: layout, cameraTransform: transform)
      let img = try #require(compositor.renderCGImage(screenImage: screen, cameraImage: camera, spec: spec))
      return (img, rect)
    }

    // 1. Cropping top-left quadrant (RED) renders pure RED regardless of mirror or bubble placement.
    let topLeftCrop = CameraSourceCrop(x: 0.0, y: 0.0, width: 0.5, height: 0.5)
    for bubble in placements {
      for mirrored in [false, true] {
        let (img, rect) = try renderOverlay(bubble: bubble, crop: topLeftCrop, mirrored: mirrored)
        let center = try pixel(in: img, x: Int(rect.midX), y: Int(rect.midY))
        #expect(isRed(center))
      }
    }

    // 2. Cropping top half (RED left, GREEN right) flips cleanly when mirrored == true at both placements.
    let topHalfCrop = CameraSourceCrop(x: 0.0, y: 0.0, width: 1.0, height: 0.5)
    for bubble in placements {
      let (unmirroredImg, unmirroredRect) = try renderOverlay(bubble: bubble, crop: topHalfCrop, mirrored: false)
      let leftUnmirrored = try pixel(
        in: unmirroredImg,
        x: Int(unmirroredRect.minX + unmirroredRect.width * 0.25),
        y: Int(unmirroredRect.midY)
      )
      let rightUnmirrored = try pixel(
        in: unmirroredImg,
        x: Int(unmirroredRect.minX + unmirroredRect.width * 0.75),
        y: Int(unmirroredRect.midY)
      )
      #expect(isRed(leftUnmirrored))
      #expect(isGreen(rightUnmirrored))

      let (mirroredImg, mirroredRect) = try renderOverlay(bubble: bubble, crop: topHalfCrop, mirrored: true)
      let leftMirrored = try pixel(
        in: mirroredImg,
        x: Int(mirroredRect.minX + mirroredRect.width * 0.25),
        y: Int(mirroredRect.midY)
      )
      let rightMirrored = try pixel(
        in: mirroredImg,
        x: Int(mirroredRect.minX + mirroredRect.width * 0.75),
        y: Int(mirroredRect.midY)
      )
      #expect(isGreen(leftMirrored))
      #expect(isRed(rightMirrored))
    }

    // 3. Cropping bottom-right quadrant (YELLOW) confirms top-left Y to Core Image bottom-left Y conversion.
    let bottomRightCrop = CameraSourceCrop(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
    let (brImg, brRect) = try renderOverlay(bubble: placements[0], crop: bottomRightCrop, mirrored: false)
    let brCenter = try pixel(in: brImg, x: Int(brRect.midX), y: Int(brRect.midY))
    #expect(brCenter[0] > 230 && brCenter[1] > 230 && brCenter[2] < 25)
  }

  // MARK: - Composition Backgrounds & Missing Image Fallback

  @Test("Composition solid, gradient, and localImage backgrounds render around a rounded shadowed card and missing images fall back to #111215")
  func compositionBackgroundsAndFallback() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-CompRender-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let wallpaperURL = tempDir.appendingPathComponent("wallpaper.png")
    try writeSolidPNG(r: 0.93, g: 0.13, b: 0.93, size: 64, to: wallpaperURL) // vivid magenta

    let compositor = SceneCompositor()
    let canvas = CGSize(width: 600, height: 600)
    let screen = solidImage(r: 1, g: 1, b: 1, size: canvas) // WHITE screen
    let layout = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.65, cameraEnabled: false)

    func renderWithBackground(_ background: CompositionBackground) throws -> CGImage {
      let comp = CompositionSettings(
        aspectPreset: .original,
        background: background,
        padding: 0.15,        // stageRect = (90, 90, 420, 420)
        cornerRadius: 48,     // ~26.7px rounded corners
        shadowRadius: 28,
        shadowOpacity: 0.85
      )
      let spec = SceneRenderSpec(
        canvasSize: canvas,
        layout: layout,
        composition: comp
      )
      return try #require(compositor.renderCGImage(screenImage: screen, cameraImage: nil, spec: spec))
    }

    // 1. Solid backdrop (#2266CC) + rounded corner clipping + visible bottom drop shadow.
    let solidImg = try renderWithBackground(.solid(hex: "#2266CC"))
    let solidMargin = try pixel(in: solidImg, x: 15, y: 15)
    #expect(solidMargin[0] < 60 && solidMargin[1] > 80 && solidMargin[2] > 180)
    let solidCenter = try pixel(in: solidImg, x: 300, y: 300)
    #expect(solidCenter[0] > 245 && solidCenter[1] > 245 && solidCenter[2] > 245)
    // Corner inside stageRect (92, 92) is clipped by rounded mask -> NOT white screen.
    let clippedCorner = try pixel(in: solidImg, x: 92, y: 92)
    #expect(clippedCorner[0] < 180)
    // Drop shadow just below card bottom edge (300, 518) is visibly darker than clear top margin (300, 15).
    let topMargin = try pixel(in: solidImg, x: 300, y: 15)
    let shadowBelow = try pixel(in: solidImg, x: 300, y: 518)
    #expect(Int(shadowBelow[2]) < Int(topMargin[2]) - 25)

    // 2. Gradient backdrop (90° left-to-right: red -> blue).
    let gradientImg = try renderWithBackground(
      .gradient(CompositionGradient(startHex: "#FF2222", endHex: "#2222FF", angleDegrees: 90))
    )
    let leftMargin = try pixel(in: gradientImg, x: 15, y: 300)
    let rightMargin = try pixel(in: gradientImg, x: 585, y: 300)
    #expect(leftMargin[0] > 190 && leftMargin[2] < 90)
    #expect(rightMargin[2] > 190 && rightMargin[0] < 90)
    let gradCenter = try pixel(in: gradientImg, x: 300, y: 300)
    #expect(gradCenter[0] > 245 && gradCenter[1] > 245 && gradCenter[2] > 245)

    // 3. Local image backdrop written to temp PNG renders magenta in margins.
    let localImg = try renderWithBackground(
      .localImage(LocalBackgroundImage(relativePath: nil, absolutePath: wallpaperURL.path, blurRadius: 0))
    )
    let imgMargin = try pixel(in: localImg, x: 15, y: 15)
    #expect(imgMargin[0] > 200 && imgMargin[1] < 60 && imgMargin[2] > 200)
    let imgCenter = try pixel(in: localImg, x: 300, y: 300)
    #expect(imgCenter[0] > 245 && imgCenter[1] > 245 && imgCenter[2] > 245)

    // 4. Missing local image falls back gracefully to dark neutral #111215 (~17, 18, 21).
    let missingImg = try renderWithBackground(
      .localImage(LocalBackgroundImage(relativePath: "media/missing.png", absolutePath: "/nonexistent/missing.png"))
    )
    let fallbackMargin = try pixel(in: missingImg, x: 15, y: 15)
    #expect(abs(Int(fallbackMargin[0]) - 17) <= 4)
    #expect(abs(Int(fallbackMargin[1]) - 18) <= 4)
    #expect(abs(Int(fallbackMargin[2]) - 21) <= 4)
  }

  // MARK: - Split Layout With Identity & Non-Identity Composition + Source Crop

  @Test("Split layout renders intact under default identity composition and under padded, rounded, shadowed composition with camera sourceCrop")
  func splitLayoutIdentityAndFramedWithCrop() throws {
    let compositor = SceneCompositor()
    let canvas = CGSize(width: 600, height: 400)
    let layout = try FrameLayout(
      canvas: canvas,
      orientation: .horizontal,
      screenFraction: 0.60,
      cameraEnabled: true,
      bubble: nil
    )
    let screen = solidImage(r: 0, g: 0, b: 1, size: canvas) // BLUE screen
    let camera = fourQuadrantCameraImage(size: CGSize(width: 200, height: 200))

    // 1. Default identity composition (screen x: 0..<360, camera x: 360..<600).
    let identitySpec = SceneRenderSpec(
      canvasSize: canvas,
      layout: layout,
      cameraTransform: CameraTransform(mirrored: false, bubble: nil, sourceCrop: .full),
      composition: .default
    )
    let identityImg = try #require(compositor.renderCGImage(screenImage: screen, cameraImage: camera, spec: identitySpec))
    #expect(try isBlue(pixel(in: identityImg, x: 2, y: 2)))
    #expect(try isBlue(pixel(in: identityImg, x: 180, y: 200)))
    #expect(try isRed(pixel(in: identityImg, x: 400, y: 100)))   // camera top-left
    #expect(try isGreen(pixel(in: identityImg, x: 560, y: 100))) // camera top-right

    // 2. Non-identity composition (green backdrop, padding 0.15, rounded corners, shadow) + top-left RED camera crop.
    let framedComp = CompositionSettings(
      aspectPreset: .original,
      background: .solid(hex: "#00EE00"),
      padding: 0.15,    // inset = 60 -> stage = (60, 60, 480, 280); screen (60..348), camera (348..540)
      cornerRadius: 48,
      shadowRadius: 28,
      shadowOpacity: 0.85
    )
    let topLeftCrop = CameraSourceCrop(x: 0.0, y: 0.0, width: 0.5, height: 0.5)
    let framedSpec = SceneRenderSpec(
      canvasSize: canvas,
      layout: layout,
      cameraTransform: CameraTransform(mirrored: false, bubble: nil, sourceCrop: topLeftCrop),
      composition: framedComp
    )
    let framedImg = try #require(compositor.renderCGImage(screenImage: screen, cameraImage: camera, spec: framedSpec))

    // Backdrop margin is green.
    #expect(try isGreen(pixel(in: framedImg, x: 10, y: 10)))
    // Rounded stage corner (62, 62) is clipped (not blue screen).
    #expect(try pixel(in: framedImg, x: 62, y: 62)[2] < 100)
    // Shadow below stage bottom edge (300, 345) darkens the green backdrop relative to top margin (300, 10).
    let topBackdrop = try pixel(in: framedImg, x: 300, y: 10)
    let shadowBackdrop = try pixel(in: framedImg, x: 300, y: 345)
    #expect(Int(shadowBackdrop[1]) < Int(topBackdrop[1]) - 25)
    // Screen pane center is BLUE, cropped camera pane center is RED.
    #expect(try isBlue(pixel(in: framedImg, x: 204, y: 200)))
    #expect(try isRed(pixel(in: framedImg, x: 444, y: 200)))
  }

  // MARK: - Coordinated Zoomed Camera

  @Test("Coordinated zoomed camera visibly shrinks (.shrink) and repositions (.customZoomed) at zoomProgress 1 vs 0")
  func coordinatedZoomedCameraPixelVerification() throws {
    let compositor = SceneCompositor()
    let canvas = CGSize(width: 600, height: 400)
    let screen = solidImage(r: 1, g: 0, b: 0, size: canvas) // RED screen
    let camera = solidImage(r: 0, g: 1, b: 0, size: CGSize(width: 400, height: 400)) // GREEN camera
    let resting = CameraBubble(size: 0.45, x: 0.95, y: 0.95) // large bottom-right circle (diameter 180)
    let baseLayout = try FrameLayout(canvas: canvas, orientation: .horizontal, screenFraction: 0.65, cameraEnabled: false)

    func renderCoordinated(
      coordination: CameraZoomCoordination,
      zoomProgress: CGFloat
    ) throws -> (image: CGImage, rect: CGRect) {
      let coord = CameraPlacementGeometry.coordinatedBubble(
        resting: resting,
        coordination: coordination,
        zoomProgress: zoomProgress,
        zoomFocus: CGPoint(x: 0.5, y: 0.5),
        overlayStyle: .defaultCircle,
        sourceCrop: .full,
        cameraSourceSize: CGSize(width: 400, height: 400),
        in: canvas
      )
      let overlayRect = CameraPlacementGeometry.overlayFrame(
        for: coord.bubble,
        style: .defaultCircle,
        sourceCrop: .full,
        cameraSourceSize: CGSize(width: 400, height: 400),
        in: canvas
      )
      let layout = baseLayout.withFloatingCamera(overlayRect, in: canvas)
      let transform = CameraTransform(
        mirrored: false,
        bubble: coord.bubble,
        overlayStyle: .defaultCircle,
        zoomCoordination: coordination
      )
      let spec = SceneRenderSpec(
        canvasSize: canvas,
        layout: layout,
        cameraTransform: transform,
        cameraOpacity: coord.opacity
      )
      let img = try #require(compositor.renderCGImage(screenImage: screen, cameraImage: camera, spec: spec))
      return (img, overlayRect)
    }

    // 1. .shrink visibly shrinks green camera pixel area when zoomProgress == 1 vs 0.
    let shrinkCoord = CameraZoomCoordination(mode: .shrink, zoomedSize: 0.18, zoomedOpacity: 1.0)
    let (shrinkRestImg, shrinkRestRect) = try renderCoordinated(coordination: shrinkCoord, zoomProgress: 0)
    let (shrinkZoomImg, shrinkZoomRect) = try renderCoordinated(coordination: shrinkCoord, zoomProgress: 1)

    let fullBounds = CGRect(origin: .zero, size: canvas)
    let restGreenCount = try countGreenPixels(in: shrinkRestImg, region: fullBounds)
    let shrunkGreenCount = try countGreenPixels(in: shrinkZoomImg, region: fullBounds)
    #expect(restGreenCount > 20_000)
    #expect(shrunkGreenCount > 3_000)
    #expect(Double(shrunkGreenCount) < Double(restGreenCount) * 0.30)
    // Center of resting bubble is GREEN at progress 0, while outer interior of resting bubble becomes RED at progress 1.
    #expect(try isGreen(pixel(in: shrinkRestImg, x: Int(shrinkRestRect.midX), y: Int(shrinkRestRect.midY))))
    #expect(try isRed(pixel(in: shrinkZoomImg, x: Int(shrinkRestRect.minX + 20), y: Int(shrinkRestRect.midY))))
    #expect(try isGreen(pixel(in: shrinkZoomImg, x: Int(shrinkZoomRect.midX), y: Int(shrinkZoomRect.midY))))

    // 2. .customZoomed repositions camera from bottom-right to top-left and shrinks it at zoomProgress == 1.
    let customCoord = CameraZoomCoordination(
      mode: .customZoomed,
      zoomedSize: 0.20,
      zoomedX: 0.05,
      zoomedY: 0.05,
      zoomedOpacity: 1.0
    )
    let (customRestImg, customRestRect) = try renderCoordinated(coordination: customCoord, zoomProgress: 0)
    let (customZoomImg, customZoomRect) = try renderCoordinated(coordination: customCoord, zoomProgress: 1)

    // At progress 0: bottom-right is GREEN, top-left destination is RED.
    #expect(try isGreen(pixel(in: customRestImg, x: Int(customRestRect.midX), y: Int(customRestRect.midY))))
    #expect(try isRed(pixel(in: customRestImg, x: Int(customZoomRect.midX), y: Int(customZoomRect.midY))))

    // At progress 1: bottom-right is RED (vacated), top-left destination is GREEN (relocated).
    #expect(try isRed(pixel(in: customZoomImg, x: Int(customRestRect.midX), y: Int(customRestRect.midY))))
    #expect(try isGreen(pixel(in: customZoomImg, x: Int(customZoomRect.midX), y: Int(customZoomRect.midY))))

    let customRestGreen = try countGreenPixels(in: customRestImg, region: fullBounds)
    let customZoomGreen = try countGreenPixels(in: customZoomImg, region: fullBounds)
    #expect(Double(customZoomGreen) < Double(customRestGreen) * 0.35)
  }

  // MARK: - Helpers

  private func sRGBColor(r: CGFloat, g: CGFloat, b: CGFloat) -> CIColor {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    return CIColor(red: r, green: g, blue: b, alpha: 1.0, colorSpace: cs)
      ?? CIColor(red: r, green: g, blue: b, alpha: 1.0)
  }

  private func solidImage(r: CGFloat, g: CGFloat, b: CGFloat, size: CGSize) -> CIImage {
    CIImage(color: sRGBColor(r: r, g: g, b: b)).cropped(to: CGRect(origin: .zero, size: size))
  }

  private func fourQuadrantCameraImage(size: CGSize) -> CIImage {
    let halfW = size.width * 0.5
    let halfH = size.height * 0.5
    // Core Image bottom-left coordinates: top-left = RED, top-right = GREEN, bottom-left = BLUE, bottom-right = YELLOW.
    let tl = CIImage(color: sRGBColor(r: 1, g: 0, b: 0))
      .cropped(to: CGRect(x: 0, y: halfH, width: halfW, height: halfH))
    let tr = CIImage(color: sRGBColor(r: 0, g: 1, b: 0))
      .cropped(to: CGRect(x: halfW, y: halfH, width: halfW, height: halfH))
    let bl = CIImage(color: sRGBColor(r: 0, g: 0, b: 1))
      .cropped(to: CGRect(x: 0, y: 0, width: halfW, height: halfH))
    let br = CIImage(color: sRGBColor(r: 1, g: 1, b: 0))
      .cropped(to: CGRect(x: halfW, y: 0, width: halfW, height: halfH))
    return tl
      .composited(over: tr)
      .composited(over: bl)
      .composited(over: br)
      .cropped(to: CGRect(origin: .zero, size: size))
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

  private func countGreenPixels(in image: CGImage, region: CGRect) throws -> Int {
    let cropped = try #require(image.cropping(to: region))
    let bytes = pixelBytes(of: cropped)
    var count = 0
    for i in stride(from: 0, to: bytes.count, by: 4) {
      if bytes[i + 1] > 200 && bytes[i] < 80 && bytes[i + 2] < 80 {
        count += 1
      }
    }
    return count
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
