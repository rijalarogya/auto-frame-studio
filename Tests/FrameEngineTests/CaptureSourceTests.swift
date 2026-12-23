import Foundation
import FrameCore
import FrameEngine
import Testing

struct CaptureSourceTests {
  let bounds = CGRect(x: -1512, y: -120, width: 1512, height: 982)
  var display: DisplayDescriptor {
    DisplayDescriptor(id: 7, name: "Fixture", bounds: bounds, visibleBounds: bounds.insetBy(dx: 0, dy: 30), scale: 2, isPrimary: false)
  }

  @Test func sourcesHaveDistinctCoordinateSpaces() throws {
    let whole = CaptureSource.entireScreen
    #expect(try whole.bounds(on: display) == bounds)
    #expect(try whole.localRect(on: display) == CGRect(origin: .zero, size: bounds.size))
    let guide = bounds.insetBy(dx: 200, dy: 120)
    #expect(try CaptureSource.autoFrame(guide).localRect(on: display).origin == CGPoint(x: 200, y: 120))
    let window = CGRect(x: -40, y: 20, width: 600, height: 500)
    let source = CaptureSource.window(WindowChoice(id: 42, pid: 21, name: "Fixture", frame: window))
    #expect(try source.bounds(on: display) == window)
    #expect(try source.localRect(on: display) == CGRect(origin: .zero, size: window.size))
    #expect(throws: FrameError.outsideDisplay) { _ = try CaptureSource.autoFrame(window).bounds(on: display) }
  }

  @Test func cameraOffUsesFullCanvasWithoutChangingSource() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let (pkg, manifest) = try await SyntheticTakeGenerator.createTake(in: url, title: "Camera off",
      orientation: .horizontal, screenFraction: 1, cameraEnabled: false, durationSeconds: 0.8, fps: 30, flashTimes: [])
    let result = try await ExportEngine().export(package: pkg, manifest: manifest)
    let image = try await SyntheticScreenRecorder.extractFrame(from: result.outputURL, at: 0.3)
    #expect(manifest.tracks.cameraRelativePath == nil)
    #expect(image.width == 1920 && image.height == 1080)
    #expect(ChartVerifier.verify(image: image)?.passed == true)
  }

  @Test func cameraOffPreservesNativeAspectAcrossPresets() {
    #expect(ExportResolution.p1080.fittedSize(for: CGSize(width: 1440, height: 900)) == CGSize(width: 1728, height: 1080))
    #expect(ExportResolution.p720.fittedSize(for: CGSize(width: 600, height: 800)) == CGSize(width: 720, height: 960))
    #expect(ExportResolution.p1080.fittedSize(for: CGSize(width: 1920, height: 1080)) == CGSize(width: 1920, height: 1080))
  }

  @Test func automaticZoomTracksRepeatedClicksInOrder() throws {
    let clicks = [
      ClickEvent(timestamp: 1, normalizedX: 0.1, normalizedY: 0.5),
      ClickEvent(timestamp: 2, normalizedX: 0.9, normalizedY: 0.5)
    ]
    let segments = ZoomEvaluator.buildSegments(from: clicks, strength: 2)
    #expect(segments.count == 1)
    func focus(_ time: Double) -> CGFloat {
      ZoomEvaluator.normalizedViewport(at: time, segments: segments, clicks: clicks).midX
    }
    #expect(focus(1.3) == 0.25)
    #expect(abs(focus(1.77) - 0.5) < 0.001)
    #expect(focus(2.1) == 0.75)
    #expect(focus(3.6) == 0.5)
  }
}
