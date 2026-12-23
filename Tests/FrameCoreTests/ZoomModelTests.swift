import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("M4 Click Zoom Model & Bounded Focus")
struct ZoomModelTests {

  @Test("Corner clicks keep zoomed viewport strictly bounded inside [0, 1] x [0, 1] with zero overflow")
  func cornerClicksStayBounded() {
    let corners: [CGPoint] = [
      CGPoint(x: 0, y: 0),
      CGPoint(x: 1, y: 0),
      CGPoint(x: 0, y: 1),
      CGPoint(x: 1, y: 1),
      CGPoint(x: 0.02, y: 0.98),
      CGPoint(x: 0.5, y: 0.5),
    ]
    for scale in [CGFloat(1.2), 1.6, 2.0, 2.5] {
      for corner in corners {
        let vp = ZoomEvaluator.boundedViewport(scale: scale, focus: corner)
        #expect(vp.minX >= -1e-9)
        #expect(vp.minY >= -1e-9)
        #expect(vp.maxX <= 1.0 + 1e-9)
        #expect(vp.maxY <= 1.0 + 1e-9)
        #expect(abs(vp.width - 1.0 / scale) < 1e-6)
        #expect(abs(vp.height - 1.0 / scale) < 1e-6)
      }
    }

    // Center click at 2.0x must center cleanly at (0.25, 0.25, 0.5, 0.5).
    let centerVP = ZoomEvaluator.boundedViewport(scale: 2.0, focus: CGPoint(x: 0.5, y: 0.5))
    #expect(abs(centerVP.minX - 0.25) < 1e-6)
    #expect(abs(centerVP.minY - 0.25) < 1e-6)
    #expect(abs(centerVP.width - 0.5) < 1e-6)
    #expect(abs(centerVP.height - 0.5) < 1e-6)
  }

  @Test("Outside clicks are ignored immediately and create no zoom segments")
  func outsideClicksIgnored() {
    let guide = CGRect(x: 315, y: 36, width: 810, height: 864)
    #expect(ZoomEvaluator.recordClickIfInside(globalTopLeftPoint: CGPoint(x: 314.9, y: 400), guide: guide, timestamp: 1.0) == nil)
    #expect(ZoomEvaluator.recordClickIfInside(globalTopLeftPoint: CGPoint(x: 1125.1, y: 400), guide: guide, timestamp: 1.5) == nil)

    let inside = ZoomEvaluator.recordClickIfInside(globalTopLeftPoint: CGPoint(x: 720, y: 468), guide: guide, timestamp: 2.0)
    #expect(inside != nil)
    #expect(abs((inside?.normalizedX ?? -1) - 0.5) < 1e-6)
    #expect(abs((inside?.normalizedY ?? -1) - 0.5) < 1e-6)
  }

  @Test("Quick repeat clicks coalesce cleanly and fast pointer transitions stay smooth")
  func quickRepeatsAndSmoothReturn() {
    let clicks = [
      ClickEvent(timestamp: 1.0, normalizedX: 0.1, normalizedY: 0.1),
      ClickEvent(timestamp: 1.4, normalizedX: 0.9, normalizedY: 0.9), // quick repeat -> coalesces
      ClickEvent(timestamp: 5.0, normalizedX: 0.5, normalizedY: 0.5), // separate click
    ]
    let segments = ZoomEvaluator.buildSegments(from: clicks, strength: 1.8, holdDuration: 0.8, easeDuration: 0.25, coalesceWindow: 0.75)
    #expect(segments.count == 2)

    let first = segments[0]
    // Before start -> full frame.
    #expect(ZoomEvaluator.normalizedViewport(at: first.startTime - 0.1, segments: segments) == CGRect(x: 0, y: 0, width: 1, height: 1))
    // Mid-ease-in -> strictly between 1.0 and 1.8x.
    let midEase = ZoomEvaluator.normalizedViewport(at: first.startTime + first.easeDuration * 0.5, segments: segments)
    #expect(midEase.width < 0.99 && midEase.width > 1.0 / 1.8)
    // Peak hold -> full strength.
    let midHold = ZoomEvaluator.normalizedViewport(at: (first.startTime + first.endTime) / 2, segments: segments)
    #expect(abs(midHold.width - 1.0 / 1.8) < 1e-5)
    // After end -> smooth return to full frame.
    #expect(ZoomEvaluator.normalizedViewport(at: first.endTime + 0.05, segments: segments) == CGRect(x: 0, y: 0, width: 1, height: 1))

    // Follow-pointer smoothly interpolates focus across rapid clicks inside a segment.
    var followSeg = first
    followSeg.followPointer = true
    let midMove = ZoomEvaluator.normalizedViewport(at: 1.2, segments: [followSeg], clicks: clicks)
    #expect(midMove.midX > 0.25 && midMove.midX < 0.75)
  }

  @Test("Individual zoom segments can be edited, removed, and persisted in ProjectManifest")
  func editRemoveAndPersistZooms() throws {
    let display = DisplayDescriptor(
      id: 1, name: "Retina",
      bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
      visibleBounds: CGRect(x: 0, y: 36, width: 1440, height: 864),
      scale: 2.0, isPrimary: true
    )
    var manifest = ProjectManifest(
      title: "Zoom Edit Test",
      capture: CaptureSnapshot(
        canvas: CGSize(width: 1080, height: 1920), orientation: .vertical, screenFraction: 0.6,
        cameraEnabled: true, display: display,
        guide: CGRect(x: 315, y: 36, width: 810, height: 864),
        sourceRect: CGRect(x: 315, y: 36, width: 810, height: 864),
        captureScale: 2.0, durationSeconds: 10.0
      ),
      tracks: ProjectTracks()
    )

    var segs = [
      ZoomSegment(startTime: 1.0, endTime: 2.5, strength: 1.5, focusX: 0.2, focusY: 0.2),
      ZoomSegment(startTime: 4.0, endTime: 5.5, strength: 2.0, focusX: 0.8, focusY: 0.8),
    ]
    manifest.saveZoomSegments(segs)
    #expect(manifest.loadZoomSegments() == segs)

    // Edit first segment and delete second segment.
    segs[0].strength = 2.2
    segs.remove(at: 1)
    manifest.saveZoomSegments(segs)
    let reloaded = manifest.loadZoomSegments()
    #expect(reloaded.count == 1)
    #expect(abs(reloaded[0].strength - 2.2) < 1e-6)
  }
}
