import AppKit
import CoreGraphics
import Foundation
import FrameCore

public enum ClickMonitorStatus: Equatable, Sendable {
  case inactive
  case monitoring
  case permissionUnavailable
}

/// Mouse-only click event monitor for M4 Click Zoom.
/// Collects ZERO keystrokes, ignores outside clicks immediately via `Coordinates.normalized`,
/// and degrades gracefully if Accessibility/Input Monitoring permission is unavailable.
@MainActor
public final class ClickMonitor {
  public private(set) var status: ClickMonitorStatus = .inactive
  public private(set) var recordedClicks: [ClickEvent] = []

  public private(set) var pointerPath: [ClickEvent] = []
  private var tracking: Task<Void, Never>?
  private var globalMonitor: Any?
  private var localMonitor: Any?
  private var window: WindowChoice?
  private var chartID: CGWindowID?
  private var guide: CGRect = .zero
  private var primaryDisplayHeight: CGFloat = 900
  private var timeProvider: () -> Double? = { nil }
  public var onInsideClick: ((ClickEvent) -> Void)?

  public init() {}

  /// Starts mouse-only monitoring. Never prompts system dialogs automatically;
  /// if global monitoring is unavailable, reports `.permissionUnavailable` so recording still works.
  public func start(
    guide: CGRect,
    primaryDisplayHeight: CGFloat,
    source: CaptureSource? = nil,
    chartID: CGWindowID? = nil,
    followMovement: Bool = false,
    timeProvider: @escaping () -> Double?
  ) {
    stop()
    self.guide = guide
    self.chartID = chartID
    window = nil
    if case .window(let choice) = source { window = choice }
    self.primaryDisplayHeight = primaryDisplayHeight
    self.timeProvider = timeProvider
    self.recordedClicks = []
    pointerPath = []
    if followMovement {
      tracking = Task { @MainActor [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(40))
          guard !Task.isCancelled, let self else { break }
          guard let last = self.recordedClicks.last, let t = self.timeProvider(),
                t >= last.timestamp, t - last.timestamp <= 1.6,
                let point = self.sample(at: NSEvent.mouseLocation, time: t) else { continue }
          self.pointerPath.append(point)
        }
      }
    }

    // Global mouse-down monitor (mouse only — zero keyboard events).
    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.handleMouseDown(screenLocation: NSEvent.mouseLocation)
      }
    }
    // Never zoom on the recorder controls themselves.
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
      MainActor.assumeIsolated {
        if let chartID = self?.chartID, event.windowNumber == Int(chartID) {
          self?.handleMouseDown(screenLocation: NSEvent.mouseLocation)
        }
      }
      return event
    }

    status = (globalMonitor != nil) ? .monitoring : .permissionUnavailable
  }

  public func stop() {
    tracking?.cancel()
    tracking = nil
    if let g = globalMonitor { NSEvent.removeMonitor(g) }
    if let l = localMonitor { NSEvent.removeMonitor(l) }
    globalMonitor = nil
    localMonitor = nil
    status = .inactive
  }

  private func handleMouseDown(screenLocation: CGPoint) {
    guard let t = timeProvider(), let click = sample(at: screenLocation, time: t) else { return }
    recordedClicks.append(click)
    onInsideClick?(click)
  }

  private func sample(at screenLocation: CGPoint, time t: Double) -> ClickEvent? {
    let topLeft = AppKitCoordinateBridge.pointToTopLeft(screenLocation, primaryDisplayHeight: primaryDisplayHeight)
    if let window {
      // Resolve current bounds at the click, since independent windows can move.
      guard NSWindow.windowNumber(at: screenLocation, belowWindowWithWindowNumber: 0) == Int(window.id),
        let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.id) as? [[String: Any]],
        let info = windows.first, info[kCGWindowNumber as String] as? UInt32 == window.id,
        info[kCGWindowOwnerPID as String] as? Int32 == window.pid,
        let dict = info[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: dict) else { return nil }
      return ZoomEvaluator.recordClickIfInside(globalTopLeftPoint: topLeft, guide: frame, timestamp: t)
    }
    return ZoomEvaluator.recordClickIfInside(globalTopLeftPoint: topLeft, guide: guide, timestamp: t)
  }
}
