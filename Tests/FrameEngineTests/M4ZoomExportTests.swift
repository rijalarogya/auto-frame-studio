import CoreGraphics
import CoreImage
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("M4 Screen Zoom Independence (Zero Camera Zoom)")
struct M4ZoomExportTests {

  @Test("Zooming the screen pane toward a corner leaves the camera pane pixel-identical")
  func screenZoomDoesNotZoomCamera() throws {
    let canvas = CGSize(width: 1080, height: 1920)
    let layout = try FrameLayout(canvas: canvas, orientation: .vertical, screenFraction: 0.60, cameraEnabled: true)
    let screenCG = try #require(TestChartRenderer.renderImage(size: layout.screen.size))
    let cameraCG = try #require(TestChartRenderer.renderImage(size: CGSize(width: 640, height: 480), subtitle: "CAM"))

    let screenCI = CIImage(cgImage: screenCG)
    let cameraCI = CIImage(cgImage: cameraCG)
    let compositor = SceneCompositor()

    let normalSpec = SceneRenderSpec(
      canvasSize: canvas,
      layout: layout,
      cameraTransform: CameraTransform(mirrored: true, scale: 1.0),
      screenZoom: .full
    )
    let cornerVP = ZoomEvaluator.boundedViewport(scale: 2.0, focus: CGPoint(x: 0.0, y: 0.0))
    let zoomedSpec = SceneRenderSpec(
      canvasSize: canvas,
      layout: layout,
      cameraTransform: CameraTransform(mirrored: true, scale: 1.0),
      screenZoom: ScreenZoomCrop(normalizedRect: cornerVP)
    )

    let normalImage = try #require(compositor.renderCGImage(screenImage: screenCI, cameraImage: cameraCI, spec: normalSpec))
    let zoomedImage = try #require(compositor.renderCGImage(screenImage: screenCI, cameraImage: cameraCI, spec: zoomedSpec))

    let camRect = try #require(layout.camera)
    let normalCamBytes = pixelBytes(of: try #require(normalImage.cropping(to: camRect)))
    let zoomedCamBytes = pixelBytes(of: try #require(zoomedImage.cropping(to: camRect)))
    // Camera pane must be 100% unchanged when screen zooms.
    #expect(normalCamBytes == zoomedCamBytes)

    // Screen pane must have visibly zoomed (different pixels from unzoomed screen).
    let normalScreenBytes = pixelBytes(of: try #require(normalImage.cropping(to: layout.screen)))
    let zoomedScreenBytes = pixelBytes(of: try #require(zoomedImage.cropping(to: layout.screen)))
    #expect(normalScreenBytes != zoomedScreenBytes)
  }

  @Test("Circle clips the camera, keeps the screen full and stays fixed during zoom")
  func circleComposition() throws {
    let renderer = SceneCompositor()
    let source = CGRect(x: 0, y: 0, width: 320, height: 320)
    let red = CIImage(color: .red).cropped(to: source)
    let green = CIImage(color: .green).cropped(to: source)
    for orientation in [Orientation.vertical, .horizontal] {
      let size = orientation == .vertical ? CGSize(width: 180, height: 320) : CGSize(width: 320, height: 180)
      let bubble = CameraBubble(size: 0.4).moved(by: CGSize(width: -999, height: 999), in: size)
      let layout = try FrameLayout(canvas: size, orientation: orientation, screenFraction: 0.6, bubble: bubble)
      #expect(layout.screen == CGRect(origin: .zero, size: size))
      #expect(layout.camera == CGRect(x: 0, y: size.height - 72, width: 72, height: 72))
      let off = try FrameLayout(canvas: size, orientation: orientation, screenFraction: 0.6,
                                cameraEnabled: false, bubble: bubble)
      #expect(off.camera == nil)
      var transform = CameraTransform()
      transform.bubble = bubble
      let zoom = ScreenZoomCrop(normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
      for crop in [ScreenZoomCrop.full, zoom] {
        let spec = SceneRenderSpec(canvasSize: size, layout: layout, cameraTransform: transform, screenZoom: crop)
        let result = try #require(renderer.renderCGImage(screenImage: red, cameraImage: green, spec: spec))
        func pixel(_ x: CGFloat, _ y: CGFloat) throws -> [UInt8] {
          pixelBytes(of: try #require(result.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))))
        }
        #expect(try pixel(36, size.height - 36)[1] > 230)
        #expect(try pixel(2, size.height - 3)[0] > 230)
        #expect(try pixel(36, 36)[0] > 230)
      }
    }
  }

  @Test("Old camera settings keep split layout and new settings preserve the circle")
  func savedCircle() throws {
    let data = Data(#"{"mirrored":true,"scale":1,"panX":0,"panY":0}"#.utf8)
    var transform = try JSONDecoder().decode(CameraTransform.self, from: data)
    #expect(transform.bubble == nil)
    transform.bubble = CameraBubble(size: 0.5, x: 0.3, y: 0.7)
    let saved = try JSONEncoder().encode(transform)
    #expect(try JSONDecoder().decode(CameraTransform.self, from: saved) == transform)
  }

  private func pixelBytes(of image: CGImage) -> [UInt8] {
    let w = image.width
    let h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(
      data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return data
  }
}

extension M4ZoomExportTests {
  @Test func movingCameraKeepsZoomAndSoloState() throws {
    let size = CGSize(width: 1920, height: 1080)
    let layout = try FrameLayout(canvas: size, orientation: .horizontal, screenFraction: 0.6, bubble: CameraBubble())
    let spec = SceneRenderSpec(canvasSize: size, layout: layout, soloLayer: .screen,
      screenZoom: ScreenZoomCrop(normalizedRect: CGRect(x: 0, y: 0, width: 0.6, height: 0.6)))
    var transform = CameraTransform()
    let initial = CameraBubble(size: 0.25, x: 0, y: 0)
    for i in 0...100 {
      let delta = CGSize(width: 3 * i, height: 2 * i)
      transform.bubble = initial.moved(by: delta, in: size)
      let moved = spec.reframed(transform)
      let camera = try #require(moved.layout.camera)
      #expect(abs(camera.minX - delta.width) < 0.001)
      #expect(abs(camera.minY - delta.height) < 0.001)
      #expect(moved.screenZoom == spec.screenZoom && moved.soloLayer == spec.soloLayer)
    }
  }

  @Test func captionArtworkIsIndependentOfSliderPosition() throws {
    for size in [CGSize(width: 720, height: 1280), CGSize(width: 1280, height: 720)] {
      func strip(_ y: CGFloat) throws -> CGImage {
        let frame = SubtitleOverlayFrame(text: "Test this caption", highlightedWord: "this", verticalPosition: y)
        return try #require(SceneCompositor.captionStrip(frame, canvasSize: size))
      }
      let top = try strip(0.15)
      #expect(top.height < Int(size.height) / 2)
      let bytes = pixelBytes(of: top)
      #expect(bytes.contains(255))
      #expect(bytes == pixelBytes(of: try strip(0.90)))
    }
  }
}
