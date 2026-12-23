import CoreGraphics
import Foundation
import FrameCore
import Testing

@Test func placementsAcrossDisplays() throws {
  for orientation in [Orientation.vertical, .horizontal] {
    let size =
      orientation == .vertical
      ? CGSize(width: 1081, height: 1921) : CGSize(width: 1921, height: 1081)
    for percentage in stride(from: 30, through: 90, by: 3) {
      let layout = try FrameLayout(
        canvas: size, orientation: orientation,
        screenFraction: CGFloat(percentage) / 100)
      for width in [650, 1512, 2560] {
        let work = CGRect(x: -width, y: 34, width: width, height: 913)
        let toolbar = CGSize(width: 320, height: 54)
        let maxWidth = max(
          min(work.width - 12, 837 * layout.screen.width / layout.screen.height),
          min(work.width - 342, 901 * layout.screen.width / layout.screen.height))
        for center in [CGPoint.zero, CGPoint(x: -4000, y: -2000)] {
          let p = try layout.placement(in: work, toolbar: toolbar, center: center)
          #expect(abs(p.guide.width - maxWidth) < 0.0001)
          #expect(work.contains(p.guide))
          #expect(work.contains(p.toolbar))
          #expect(!p.guide.intersects(p.toolbar))
          #expect(
            abs(p.guide.width / p.guide.height - layout.screen.width / layout.screen.height) < 1e-8)
        }
      }
    }
  }
}

@Test func rejectImpossibleLayouts() throws {
  let size = CGSize(width: 1080, height: 1920)
  #expect(throws: FrameError.invalidSplit) {
    try FrameLayout(canvas: size, orientation: .vertical, screenFraction: .nan)
  }
  let layout = try FrameLayout(canvas: size, orientation: .vertical, screenFraction: 0.5)
  #expect(throws: FrameError.noRoom) {
    try layout.placement(
      in: CGRect(x: 0, y: 0, width: 10, height: 10),
      toolbar: CGSize(width: 320, height: 54))
  }
}

@Test func displayBoundaries() throws {
  let display = CGRect(x: -1512, y: -300, width: 1512, height: 982)
  for scale in [CGFloat(1), 1.5, 2] {
    let pixels = try Coordinates.pixels(display, display: display, scale: scale)
    #expect(pixels == CGRect(x: 0, y: 0, width: 1512 * scale, height: 982 * scale))
  }
  for scale in [CGFloat.nan, .infinity, 0, -1] {
    #expect(throws: FrameError.invalidScale) {
      try Coordinates.pixels(display, display: display, scale: scale)
    }
  }
  #expect(throws: FrameError.outsideDisplay) {
    try Coordinates.pixels(display.offsetBy(dx: 0.5, dy: 0), display: display, scale: 2)
  }
}
