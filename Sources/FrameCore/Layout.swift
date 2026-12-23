import CoreGraphics
import Foundation

public enum Orientation: Sendable { case vertical, horizontal }
public enum FrameError: Error, Equatable {
  case invalidCanvas, invalidSplit, invalidArea, invalidScale, outsideDisplay, noRoom
}

extension CGRect {
  fileprivate var usable: Bool {
    size.width > 0 && size.height > 0 && [minX, minY, maxX, maxY].allSatisfy(\.isFinite)
  }
}

/// Top-left origin. Panes use output pixels. Desktop rectangles use logical points.
public struct FrameLayout: Sendable {
  public let screen: CGRect
  public let camera: CGRect?

  public init(
    canvas: CGSize, orientation: Orientation, screenFraction: CGFloat,
    cameraEnabled: Bool = true
  ) throws {
    let full = CGRect(origin: .zero, size: canvas)
    guard full.usable, canvas.width.rounded() == canvas.width,
      canvas.height.rounded() == canvas.height
    else { throw FrameError.invalidCanvas }
    guard cameraEnabled else {
      screen = full
      camera = nil
      return
    }
    let length = orientation == .vertical ? full.height : full.width
    let split = (length * screenFraction).rounded()
    guard split > 0 && split < length else { throw FrameError.invalidSplit }
    let panes = full.divided(
      atDistance: split, from: orientation == .vertical ? .minYEdge : .minXEdge)
    screen = panes.slice
    camera = panes.remainder
  }

  /// Largest centered guide in a rectangle already clear of controls.
  public func guide(in available: CGRect) throws -> CGRect {
    guard available.usable else { throw FrameError.invalidArea }
    let scale = min(available.width / screen.width, available.height / screen.height)
    let w = min(available.width, screen.width * scale)
    let h = min(available.height, screen.height * scale)
    return CGRect(
      x: available.minX + (available.width - w) / 2,
      y: available.minY + (available.height - h) / 2, width: w, height: h)
  }

  /// Work area excludes Dock and menu bar. Clearance includes the entire outline.
  public func placement(
    in work: CGRect, toolbar: CGSize, clearance: CGFloat = 6,
    gap: CGFloat = 10, center: CGPoint? = nil
  ) throws -> Placement {
    guard work.usable, CGRect(origin: .zero, size: toolbar).usable,
      clearance.isFinite, clearance >= 0, gap.isFinite, gap >= 0
    else {
      throw FrameError.invalidArea
    }
    let safe = work.insetBy(dx: clearance, dy: clearance)
    guard safe.usable, safe.width >= toolbar.width, safe.height >= toolbar.height else {
      throw FrameError.noRoom
    }
    let target = center ?? CGPoint(x: safe.midX, y: safe.midY)
    guard target.x.isFinite && target.y.isFinite else { throw FrameError.invalidArea }
    func clamp(_ value: CGFloat, _ minValue: CGFloat, _ maxValue: CGFloat) -> CGFloat {
      min(maxValue, max(minValue, value))
    }
    var best: Placement?
    var distance = CGFloat.infinity
    for side in [CGRectEdge.minYEdge, .maxXEdge, .minXEdge] {
      let above = side == .minYEdge
      let reserved = (above ? toolbar.height : toolbar.width) + gap
      let room = safe.divided(atDistance: reserved, from: side).remainder
      guard room.usable else { continue }
      var frame = try guide(in: room)
      frame.origin = CGPoint(
        x: clamp(target.x - frame.width / 2, room.minX, room.maxX - frame.width),
        y: clamp(target.y - frame.height / 2, room.minY, room.maxY - frame.height))
      let delta = hypot(target.x - frame.midX, target.y - frame.midY)
      if let previous = best?.guide,
        previous.width > frame.width || (previous.width == frame.width && delta >= distance)
      {
        continue
      }
      let x =
        above
        ? clamp(frame.midX - toolbar.width / 2, safe.minX, safe.maxX - toolbar.width)
        : (side == .maxXEdge ? frame.maxX + gap : frame.minX - gap - toolbar.width)
      let y =
        above ? frame.minY - gap - toolbar.height : min(frame.minY, safe.maxY - toolbar.height)
      best = Placement(guide: frame, toolbar: CGRect(origin: CGPoint(x: x, y: y), size: toolbar))
      distance = delta
    }
    guard let best else { throw FrameError.noRoom }
    return best
  }
}

public struct Placement: Sendable {
  public let guide: CGRect
  public let toolbar: CGRect
}

public enum Coordinates {
  public static func normalized(_ point: CGPoint, in guide: CGRect) -> CGPoint? {
    guard guide.usable, point.x >= guide.minX, point.x <= guide.maxX,
      point.y >= guide.minY, point.y <= guide.maxY
    else { return nil }
    return CGPoint(
      x: min(1, (point.x - guide.minX) / guide.width),
      y: min(1, (point.y - guide.minY) / guide.height))
  }

  public static func pixels(_ guide: CGRect, display: CGRect, scale: CGFloat) throws -> CGRect {
    guard guide.usable, display.usable else { throw FrameError.invalidArea }
    guard scale.isFinite && scale > 0 else { throw FrameError.invalidScale }
    guard display.contains(guide) else { throw FrameError.outsideDisplay }
    return CGRect(
      x: (guide.minX - display.minX) * scale, y: (guide.minY - display.minY) * scale,
      width: guide.width * scale, height: guide.height * scale)
  }
}
