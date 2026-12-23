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
