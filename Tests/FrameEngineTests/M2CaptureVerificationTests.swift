import CoreGraphics
import Foundation
import FrameCore
import FrameEngine
import Testing

@Suite("M2 Screen-Only Raw Movie Verification")
struct M2CaptureVerificationTests {

  @Test("Portrait and Landscape screen-only synthetic movies preserve edges, corners, circular center, and zero bands")
  func screenOnlySyntheticMovieInspection() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M2-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let primaryDisplay = DisplayDescriptor(
      id: 1,
      name: "Primary Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )
    let negativeDisplay = DisplayDescriptor(
      id: 2,
      name: "Secondary Left",
      bounds: CGRect(x: -1440, y: 0, width: 1440, height: 900),
      visibleBounds: CGRect(x: -1440, y: 36, width: 1440, height: 864),
      scale: 2.0,
      isPrimary: false
    )

    let cases: [(String, Orientation, CGSize, CGFloat, DisplayDescriptor)] = [
      ("portrait-primary", .vertical, CGSize(width: 1080, height: 1920), 0.60, primaryDisplay),
      ("landscape-secondary", .horizontal, CGSize(width: 1920, height: 1080), 0.65, negativeDisplay),
    ]

    for (name, orientation, canvas, fraction, display) in cases {
      let layout = try FrameLayout(canvas: canvas, orientation: orientation, screenFraction: fraction)
      let geom = try GuideOverlayGeometry.compute(layout: layout, display: display,
        toolbarSize: CGSize(width: 264, height: 348), sizeOption: .centered,
        preferredCenter: CGPoint(x: display.bounds.maxX, y: display.bounds.midY), alignToWindow: true)
      let url = tempDir.appendingPathComponent("\(name).mov")

      _ = try await SyntheticScreenRecorder.recordTestChartMovie(
        layout: layout,
        display: display,
        guide: geom.guide,
        outputURL: url,
        durationSeconds: 0.5,
        fps: 30
      )

      let frame = try await SyntheticScreenRecorder.extractFrame(from: url, at: 0.25)
      let report = try #require(ChartVerifier.verify(image: frame))

      #expect(report.passed, "Chart verification failed for \(name): \(report)")
      #expect(report.topEdgeMatched)
      #expect(report.rightEdgeMatched)
      #expect(report.bottomEdgeMatched)
      #expect(report.leftEdgeMatched)
      #expect(report.cornersIntact)
      #expect(report.noBandsDetected)
      #expect(report.circleRoundnessError <= 4)

      // Verify encoded movie aspect ratio matches layout.screen (zero cropping/stretching).
      let movieAspect = CGFloat(report.width) / CGFloat(report.height)
      let screenAspect = layout.screen.width / layout.screen.height
      #expect(abs(movieAspect - screenAspect) < 0.01)
    }
  }
}
