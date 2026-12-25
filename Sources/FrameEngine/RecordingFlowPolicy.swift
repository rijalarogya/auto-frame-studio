import CoreGraphics
import Foundation
import FrameCore

/// Explicit lifecycle phases for the recorder UI, menu bar, and error/cancel restoration.
public enum RecordingPhase: Equatable, Sendable {
  case idle
  case countdown(remaining: Int)
  case starting
  case recording(paused: Bool)
  case stopping

  public var isActiveSession: Bool {
    self != .idle
  }

  public var isCapturing: Bool {
    if case .recording = self { return true }
    return false
  }

  public var canCancel: Bool {
    switch self {
    case .countdown, .starting: true
    case .idle, .recording, .stopping: false
    }
  }
}

/// Where the floating recording HUD should appear to keep controls reachable
/// while preserving clean capture whenever the stream would otherwise include Studio's windows.
public enum RecordingHUDPlacement: Equatable, Sendable {
  /// Auto Frame toolbar slot strictly outside `guide`. When `avoidGuide` is non-nil,
  /// dragging the floating HUD into the guide rectangle is blocked.
  case autoFrameToolbar(avoidGuide: CGRect?)
  /// Floating top-right corner on `display`. When `avoidDisplayBounds` is non-nil,
  /// dragging the HUD onto that captured display is blocked.
  case displayCorner(display: DisplayDescriptor, avoidDisplayBounds: CGRect?)
  /// Single-display picked Entire Screen clean mode: keep floating countdown visible before
  /// capture starts, hide before frame 1 so the video stays clean, keep menu bar controls live,
  /// and allow on-demand HUD reveal via menu bar or Dock/app reopen.
  case menuBarOnlyDuringCapture(countdownDisplay: DisplayDescriptor)
}

/// Pure, unit-testable plan describing how recording controls, camera HUD, menu bar,
/// and clean-capture boundaries behave for any source, permission path, and display setup.
public struct RecordingPresentationPlan: Equatable, Sendable {
  public let showsMenuBarControl: Bool
  public let showsFloatingHUDDuringCountdown: Bool
  public let showsFloatingHUDDuringCapture: Bool
  public let runsCameraMonitorDuringCountdown: Bool
  public let runsCameraMonitorDuringCapture: Bool
  public let capturesOwnWindowsOnCaptureDisplay: Bool
  public let allowsOnDemandHUDReveal: Bool
  public let hudPlacement: RecordingHUDPlacement
  public let sourceLabel: String

  public init(
    showsMenuBarControl: Bool,
    showsFloatingHUDDuringCountdown: Bool,
    showsFloatingHUDDuringCapture: Bool,
    runsCameraMonitorDuringCountdown: Bool = false,
    runsCameraMonitorDuringCapture: Bool,
    capturesOwnWindowsOnCaptureDisplay: Bool,
    allowsOnDemandHUDReveal: Bool,
    hudPlacement: RecordingHUDPlacement,
    sourceLabel: String
  ) {
    self.showsMenuBarControl = showsMenuBarControl
    self.showsFloatingHUDDuringCountdown = showsFloatingHUDDuringCountdown
    self.showsFloatingHUDDuringCapture = showsFloatingHUDDuringCapture
    self.runsCameraMonitorDuringCountdown = runsCameraMonitorDuringCountdown
    self.runsCameraMonitorDuringCapture = runsCameraMonitorDuringCapture
    self.capturesOwnWindowsOnCaptureDisplay = capturesOwnWindowsOnCaptureDisplay
    self.allowsOnDemandHUDReveal = allowsOnDemandHUDReveal
    self.hudPlacement = hudPlacement
    self.sourceLabel = sourceLabel
  }

  public func showsCameraInHUD(
    phase: RecordingPhase,
    cameraEnabled: Bool,
    hudRevealedOnDemand: Bool = false
  ) -> Bool {
    guard cameraEnabled else { return false }
    switch phase {
    case .idle, .stopping:
      return false
    case .countdown:
      return showsFloatingHUDDuringCountdown && runsCameraMonitorDuringCountdown
    case .starting:
      return showsFloatingHUDDuringCapture && runsCameraMonitorDuringCapture
    case .recording:
      return (showsFloatingHUDDuringCapture || hudRevealedOnDemand)
        && (runsCameraMonitorDuringCapture || hudRevealedOnDemand)
    }
  }

  public static func make(
    source: CaptureSource,
    isPicked: Bool,
    includeFloatingMonitor: Bool,
    cameraEnabled: Bool,
    countdownSeconds: Int,
    captureDisplay: DisplayDescriptor,
    availableDisplays: [DisplayDescriptor]
  ) -> Self {
    let sourceLabel = label(for: source)
    let hasCountdown = countdownSeconds > 0

    switch source {
    case .autoFrame(let guide):
      // In Auto Frame, the outline and HUD live outside `guide`, so picked display streams
      // cropped to `guide` still produce clean capture as long as dragging avoids `guide`.
      let showsCountdownHUD = true
      return Self(
        showsMenuBarControl: true,
        showsFloatingHUDDuringCountdown: showsCountdownHUD,
        showsFloatingHUDDuringCapture: true,
        runsCameraMonitorDuringCountdown: cameraEnabled && showsCountdownHUD,
        runsCameraMonitorDuringCapture: cameraEnabled,
        capturesOwnWindowsOnCaptureDisplay: isPicked,
        allowsOnDemandHUDReveal: false,
        hudPlacement: .autoFrameToolbar(avoidGuide: isPicked ? guide : nil),
        sourceLabel: sourceLabel
      )

    case .window(let choice):
      // Single-window capture (both picked and direct) only captures that independent window;
      // Studio's own floating HUD and camera monitor are never recorded.
      let targetDisplay = display(containing: choice.frame, in: availableDisplays) ?? captureDisplay
      let showsCountdownHUD = true
      return Self(
        showsMenuBarControl: true,
        showsFloatingHUDDuringCountdown: showsCountdownHUD,
        showsFloatingHUDDuringCapture: true,
        runsCameraMonitorDuringCountdown: cameraEnabled && showsCountdownHUD,
        runsCameraMonitorDuringCapture: cameraEnabled,
        capturesOwnWindowsOnCaptureDisplay: false,
        allowsOnDemandHUDReveal: false,
        hudPlacement: .displayCorner(display: targetDisplay, avoidDisplayBounds: nil),
        sourceLabel: sourceLabel
      )

    case .entireScreen:
      guard isPicked else {
        // Direct display capture excludes Auto Frame Studio via SCContentFilter.
        let showsCountdownHUD = true
        return Self(
          showsMenuBarControl: true,
          showsFloatingHUDDuringCountdown: showsCountdownHUD,
          showsFloatingHUDDuringCapture: true,
          runsCameraMonitorDuringCountdown: cameraEnabled && showsCountdownHUD,
          runsCameraMonitorDuringCapture: cameraEnabled,
          capturesOwnWindowsOnCaptureDisplay: false,
          allowsOnDemandHUDReveal: false,
          hudPlacement: .displayCorner(display: captureDisplay, avoidDisplayBounds: nil),
          sourceLabel: sourceLabel
        )
      }

      if includeFloatingMonitor {
        // User explicitly chose to keep floating controls visible on the captured display.
        let showsCountdownHUD = true
        return Self(
          showsMenuBarControl: true,
          showsFloatingHUDDuringCountdown: showsCountdownHUD,
          showsFloatingHUDDuringCapture: true,
          runsCameraMonitorDuringCountdown: cameraEnabled && showsCountdownHUD,
          runsCameraMonitorDuringCapture: cameraEnabled,
          capturesOwnWindowsOnCaptureDisplay: true,
          allowsOnDemandHUDReveal: false,
          hudPlacement: .displayCorner(display: captureDisplay, avoidDisplayBounds: nil),
          sourceLabel: sourceLabel
        )
      }

      // Clean picked Entire Screen: if a secondary display is attached, keep the full floating
      // camera HUD + Stop controls on that non-captured display while keeping the recorded screen clean.
      if let secondary = secondaryDisplay(excluding: captureDisplay.id, in: availableDisplays) {
        let showsCountdownHUD = true
        return Self(
          showsMenuBarControl: true,
          showsFloatingHUDDuringCountdown: showsCountdownHUD,
          showsFloatingHUDDuringCapture: true,
          runsCameraMonitorDuringCountdown: cameraEnabled && showsCountdownHUD,
          runsCameraMonitorDuringCapture: cameraEnabled,
          capturesOwnWindowsOnCaptureDisplay: true,
          allowsOnDemandHUDReveal: false,
          hudPlacement: .displayCorner(display: secondary, avoidDisplayBounds: captureDisplay.bounds),
          sourceLabel: sourceLabel
        )
      }

      // Single-display clean picked Entire Screen: never leave Studio windows over the captured screen
      // during capture, keep countdown obvious before frame 1, keep prominent menu bar controls active
      // from click through stop, and allow instant on-demand HUD reveal via menu bar or Dock reopen.
      let showsCountdownHUD = hasCountdown
      return Self(
        showsMenuBarControl: true,
        showsFloatingHUDDuringCountdown: showsCountdownHUD,
        showsFloatingHUDDuringCapture: false,
        runsCameraMonitorDuringCountdown: cameraEnabled && showsCountdownHUD,
        runsCameraMonitorDuringCapture: false,
        capturesOwnWindowsOnCaptureDisplay: true,
        allowsOnDemandHUDReveal: true,
        hudPlacement: .menuBarOnlyDuringCapture(countdownDisplay: captureDisplay),
        sourceLabel: sourceLabel
      )
    }
  }

  /// Finds the display with the largest overlap with `rect` (or containing its center).
  public static func display(
    containing rect: CGRect,
    in displays: [DisplayDescriptor]
  ) -> DisplayDescriptor? {
    guard !displays.isEmpty else { return nil }
    var bestDisplay: DisplayDescriptor?
    var bestArea: CGFloat = 0
    for candidate in displays {
      let overlap = candidate.bounds.intersection(rect)
      if !overlap.isNull && !overlap.isEmpty {
        let area = overlap.width * overlap.height
        if area > bestArea {
          bestArea = area
          bestDisplay = candidate
        }
      }
    }
    if let bestDisplay { return bestDisplay }
    let center = CGPoint(x: rect.midX, y: rect.midY)
    return displays.first(where: { $0.bounds.contains(center) })
  }

  /// Picks a non-captured display for clean multi-display controls (preferring primary if available).
  public static func secondaryDisplay(
    excluding captureDisplayID: CGDirectDisplayID,
    in displays: [DisplayDescriptor]
  ) -> DisplayDescriptor? {
    let others = displays.filter { $0.id != captureDisplayID }
    return others.first(where: \.isPrimary) ?? others.first
  }

  public static func label(for source: CaptureSource) -> String {
    switch source {
    case .autoFrame: "Auto Frame"
    case .entireScreen: "Entire Screen"
    case .window(let choice):
      choice.name.isEmpty ? "Window" : choice.name
    }
  }

  /// Formats the menu bar status text so recording state is unmistakable at a glance.
  public static func menuBarTitle(phase: RecordingPhase, elapsedSeconds: Double) -> String {
    let total = max(0, Int(elapsedSeconds.rounded(.down)))
    let clock = String(format: "%02d:%02d", total / 60, total % 60)
    switch phase {
    case .idle: return ""
    case .countdown(let remaining): return "\(max(1, remaining))…"
    case .starting: return "Starting…"
    case .recording(let paused): return paused ? "PAUSED \(clock)" : "REC \(clock)"
    case .stopping: return "Saving…"
    }
  }
}
