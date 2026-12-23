import AppKit
import FrameCore

// Synthetic chart only. No camera, screen or microphone permissions needed.
let directory = URL(fileURLWithPath: "Design/Checks", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for (name, orientation, fraction, width, height) in [
  ("Portrait", Orientation.vertical, 0.60, 1080, 1920),
  ("Landscape", Orientation.horizontal, 0.65, 1920, 1080),
] {
  let size = CGSize(width: width, height: height)
  let layout = try FrameLayout(canvas: size, orientation: orientation, screenFraction: fraction)
  let guide = try layout.guide(in: CGRect(x: 0, y: 0, width: 1440, height: 900))
  let image = NSImage(size: size, flipped: true) { bounds in
    func label(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat = 30) {
      let text = NSAttributedString(
        string: s,
        attributes: [
          .font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium),
          .foregroundColor: NSColor.white,
        ])
      text.draw(at: CGPoint(x: x - text.size().width / 2, y: y - text.size().height / 2))
    }
    NSColor(white: 0.11, alpha: 1).setFill()
    bounds.fill()
    let pane = layout.screen
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    ctx.scaleBy(x: pane.width / guide.width, y: pane.height / guide.height)
    let r = CGRect(origin: .zero, size: guide.size)
    NSColor(white: 0.21, alpha: 1).setFill()
    for x in stride(from: 0, to: r.width, by: 60) {
      CGRect(x: x, y: 0, width: 1, height: r.height).fill()
    }
    for y in stride(from: 0, to: r.height, by: 60) {
      CGRect(x: 0, y: y, width: r.width, height: 1).fill()
    }
    let colors: [NSColor] = [.systemOrange, .systemTeal, .systemPink, .systemBlue]
    for (index, edge) in [CGRectEdge.minYEdge, .maxXEdge, .maxYEdge, .minXEdge].enumerated() {
      colors[index].setFill()
      r.divided(atDistance: 9, from: edge).slice.fill()
    }
    for (x, a) in [(45.0, "L"), (r.maxX - 45, "R")] {
      label("T" + a, x: x, y: 45)
      label("B" + a, x: x, y: r.maxY - 45)
    }
    NSColor.white.setStroke()
    let circle = NSBezierPath(
      ovalIn: CGRect(x: r.midX - 160, y: r.midY - 160, width: 320, height: 320))
    circle.lineWidth = 3
    circle.stroke()
    label("Screen", x: r.midX, y: r.midY - 24)
    label("\(Int(pane.width)) × \(Int(pane.height))", x: r.midX, y: r.midY + 24)
    ctx.restoreGState()
    if let camera = layout.camera {
      NSColor(white: 0.18, alpha: 1).setFill()
      camera.fill()
      label("Camera", x: camera.midX, y: camera.midY - 26)
      label("\(Int(camera.width)) × \(Int(camera.height))", x: camera.midX, y: camera.midY + 26)
    }
    return true
  }
  let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
  try bitmap.representation(using: .png, properties: [:])!.write(
    to: directory.appendingPathComponent(name + ".png"))
  print(name, guide.size, "→", layout.screen.size)
}
