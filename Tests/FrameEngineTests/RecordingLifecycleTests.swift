@preconcurrency import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import FrameCore
@testable import FrameEngine
@preconcurrency import ScreenCaptureKit
import Testing

@Suite("Recording Lifecycle, Controls Policy & Synthetic Recovery")
struct RecordingLifecycleTests {
  private let primary = DisplayDescriptor(
    id: 1,
    name: "Built-in Retina Display",
    bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
    visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
    scale: 2.0,
    isPrimary: true
  )
  private let secondary = DisplayDescriptor(
    id: 2,
    name: "External Studio Display",
    bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
    visibleBounds: CGRect(x: -1920, y: 25, width: 1920, height: 1055),
    scale: 2.0,
    isPrimary: false
  )

  @Test("Picked Entire Screen on single display preserves clean capture without invisible controls")
  func pickedEntireScreenSingleDisplayCleanCapture() {
    let withCountdown = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(withCountdown.showsMenuBarControl)
    #expect(withCountdown.showsFloatingHUDDuringCountdown)
    #expect(!withCountdown.showsFloatingHUDDuringCapture)
    #expect(!withCountdown.runsCameraMonitorDuringCapture)
    #expect(withCountdown.capturesOwnWindowsOnCaptureDisplay)
    #expect(withCountdown.allowsOnDemandHUDReveal)
    #expect(withCountdown.hudPlacement == .menuBarOnlyDuringCapture(countdownDisplay: primary))
    #expect(withCountdown.sourceLabel == "Entire Screen")

    let noCountdown = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 0,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(noCountdown.showsMenuBarControl)
    #expect(!noCountdown.showsFloatingHUDDuringCountdown)
    #expect(!noCountdown.showsFloatingHUDDuringCapture)
    #expect(noCountdown.allowsOnDemandHUDReveal)
  }

  @Test("Picked Entire Screen with secondary display places camera HUD on non-captured display")
  func pickedEntireScreenMultiDisplayRoutesHUDToOtherScreen() {
    let plan = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary, secondary]
    )
    #expect(plan.showsMenuBarControl)
    #expect(plan.showsFloatingHUDDuringCountdown)
    #expect(plan.showsFloatingHUDDuringCapture)
    #expect(plan.runsCameraMonitorDuringCapture)
    #expect(!plan.allowsOnDemandHUDReveal)
    #expect(plan.hudPlacement == .displayCorner(display: secondary, avoidDisplayBounds: primary.bounds))
  }

  @Test("Picked Entire Screen with floating controls opted-in keeps HUD visible throughout")
  func pickedEntireScreenWithFloatingMonitorOptIn() {
    let plan = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: true,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(plan.showsMenuBarControl)
    #expect(plan.showsFloatingHUDDuringCountdown)
    #expect(plan.showsFloatingHUDDuringCapture)
    #expect(plan.runsCameraMonitorDuringCapture)
    #expect(plan.hudPlacement == .displayCorner(display: primary, avoidDisplayBounds: nil))
  }

  @Test("Direct Entire Screen excludes Studio and keeps floating HUD and menu bar visible")
  func directEntireScreenKeepsCleanFloatingHUD() {
    let plan = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: false,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(plan.showsMenuBarControl)
    #expect(plan.showsFloatingHUDDuringCountdown)
    #expect(plan.showsFloatingHUDDuringCapture)
    #expect(plan.runsCameraMonitorDuringCapture)
    #expect(!plan.capturesOwnWindowsOnCaptureDisplay)
    #expect(plan.hudPlacement == .displayCorner(display: primary, avoidDisplayBounds: nil))
  }

  @Test("Window mode (picked and direct) keeps controls visible on the window's display")
  func windowModePickedAndDirectFollowWindowDisplay() {
    let windowOnSecondary = WindowChoice(
      id: 99,
      pid: 4242,
      name: "Safari — Docs",
      frame: CGRect(x: -1500, y: 120, width: 1100, height: 760)
    )
    for isPicked in [true, false] {
      let plan = RecordingPresentationPlan.make(
        source: .window(windowOnSecondary),
        isPicked: isPicked,
        includeFloatingMonitor: false,
        cameraEnabled: true,
        countdownSeconds: 3,
        captureDisplay: primary,
        availableDisplays: [primary, secondary]
      )
      #expect(plan.showsMenuBarControl)
      #expect(plan.showsFloatingHUDDuringCountdown)
      #expect(plan.showsFloatingHUDDuringCapture)
      #expect(plan.runsCameraMonitorDuringCapture)
      #expect(!plan.capturesOwnWindowsOnCaptureDisplay)
      #expect(!plan.allowsOnDemandHUDReveal)
      #expect(plan.hudPlacement == .displayCorner(display: secondary, avoidDisplayBounds: nil))
      #expect(plan.sourceLabel == "Safari — Docs")
    }
  }

  @Test("Auto Frame preserves toolbar HUD outside guide and blocks dragging over picked guide")
  func autoFramePickedVsDirectPreservesGuideAndAvoidsCrop() {
    let guide = CGRect(x: 100, y: 80, width: 640, height: 800)
    let picked = RecordingPresentationPlan.make(
      source: .autoFrame(guide),
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(picked.showsMenuBarControl)
    #expect(picked.showsFloatingHUDDuringCountdown)
    #expect(picked.showsFloatingHUDDuringCapture)
    #expect(picked.runsCameraMonitorDuringCapture)
    #expect(picked.hudPlacement == .autoFrameToolbar(avoidGuide: guide))

    let direct = RecordingPresentationPlan.make(
      source: .autoFrame(guide),
      isPicked: false,
      includeFloatingMonitor: false,
      cameraEnabled: false,
      countdownSeconds: 0,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(direct.showsMenuBarControl)
    #expect(direct.showsFloatingHUDDuringCapture)
    #expect(!direct.runsCameraMonitorDuringCapture)
    #expect(direct.hudPlacement == .autoFrameToolbar(avoidGuide: nil))
  }

  @Test("Window-to-display matching selects the display with largest overlap")
  func windowDisplayOverlapSelection() {
    let straddlingLeft = CGRect(x: -400, y: 100, width: 500, height: 400) // 400px on secondary, 100px on primary
    #expect(RecordingPresentationPlan.display(containing: straddlingLeft, in: [primary, secondary]) == secondary)

    let straddlingRight = CGRect(x: -100, y: 100, width: 500, height: 400) // 100px on secondary, 400px on primary
    #expect(RecordingPresentationPlan.display(containing: straddlingRight, in: [primary, secondary]) == primary)
  }

  @Test("Menu bar titles and phase cancellation flags stay clear through countdown, start, pause, and stop")
  func menuBarFormattingAndPhaseFlags() {
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .idle, elapsedSeconds: 0) == "")
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .countdown(remaining: 3), elapsedSeconds: 0) == "3…")
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .starting, elapsedSeconds: 0) == "Starting…")
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .recording(paused: false), elapsedSeconds: 0) == "REC 00:00")
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .recording(paused: false), elapsedSeconds: 65.9) == "REC 01:05")
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .recording(paused: true), elapsedSeconds: 65.9) == "PAUSED 01:05")
    #expect(RecordingPresentationPlan.menuBarTitle(phase: .stopping, elapsedSeconds: 65.9) == "Saving…")

    #expect(RecordingPhase.countdown(remaining: 2).canCancel)
    #expect(RecordingPhase.starting.canCancel)
    #expect(!RecordingPhase.recording(paused: false).canCancel)
    #expect(!RecordingPhase.stopping.canCancel)
    #expect(!RecordingPhase.idle.canCancel)
  }

  @Test("CaptureSource.configureOutput enables scalesToFit and even dimensions for preview and recording")
  func configureOutputEnablesScalesToFitAndEvenDimensions() throws {
    let previewConfig = SCStreamConfiguration()
    try CaptureSource.configureOutput(
      previewConfig,
      size: CGSize(width: 701, height: 503),
      scale: 2.0,
      preview: true,
      pointer: true,
      clicks: false
    )
    #expect(previewConfig.scalesToFit)
    #expect(previewConfig.preservesAspectRatio)
    #expect(previewConfig.width % 2 == 0)
    #expect(previewConfig.height % 2 == 0)

    let recordConfig = SCStreamConfiguration()
    try CaptureSource.configureOutput(
      recordConfig,
      size: CGSize(width: 701, height: 503),
      scale: 2.0,
      preview: false,
      pointer: true,
      clicks: true
    )
    #expect(recordConfig.scalesToFit)
    #expect(recordConfig.preservesAspectRatio)
    #expect(recordConfig.width == 1402)
    #expect(recordConfig.height == 1006)
    #expect(!recordConfig.showMouseClicks)
    #expect(recordConfig.colorSpaceName == CGColorSpace.sRGB)
  }

  @Test("Static reused stream seeds exact-size cached preview frame and ignores mismatched sizes")
  func staticReusedStreamSeeding() async throws {
    let controller = CaptureSessionController()
    let rect = CGRect(x: 0, y: 0, width: 640, height: 480)
    let display = DisplayDescriptor(id: 1, name: "Fixture", bounds: rect, visibleBounds: rect, scale: 1, isPrimary: true)
    let layout = try FrameLayout(canvas: rect.size, orientation: .horizontal, screenFraction: 1, cameraEnabled: false)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("AutoFrameStudio-StaticSeed-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    let package = ProjectPackage(rootURL: root)
    try package.markRecordingInProgress()
    let config = CaptureSessionConfig(
      projectPackage: package,
      title: "StaticWindow",
      layout: layout,
      canvasSize: rect.size,
      orientation: .horizontal,
      screenFraction: 1,
      display: display,
      guide: rect,
      source: .window(WindowChoice(id: 77, pid: 100, name: "Notes", frame: rect)),
      cameraEnabled: false,
      microphoneEnabled: false
    )

    let streamToken = NSObject()
    let otherToken = NSObject()

    // Mismatched preview buffer size (320x240 vs expected 640x480) must NOT be seeded.
    var smallBuffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &smallBuffer)
    controller.cachePreviewBuffer(try #require(smallBuffer), streamID: ObjectIdentifier(streamToken))
    try controller.beginWriting(config: config, screenSize: (640, 480))
    #expect(!controller.seedInitialScreenFrameIfNeeded(streamID: ObjectIdentifier(streamToken), expectedSize: (640, 480)))

    // Matching size with wrong streamID must NOT be seeded.
    var exactBuffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &exactBuffer)
    controller.cachePreviewBuffer(try #require(exactBuffer), streamID: ObjectIdentifier(streamToken))
    #expect(!controller.seedInitialScreenFrameIfNeeded(streamID: ObjectIdentifier(otherToken), expectedSize: (640, 480)))

    // Matching size and matching streamID seeds frame 1 cleanly and stops into a valid movie.
    #expect(controller.seedInitialScreenFrameIfNeeded(streamID: ObjectIdentifier(streamToken), expectedSize: (640, 480)))
    try await Task.sleep(for: .milliseconds(120))
    let result = try await controller.stop()
    #expect(result.health.capturedFrames == 1)
    let asset = AVURLAsset(url: package.mediaDirectoryURL.appendingPathComponent("screen.mov"))
    let decoded = try await SyntheticScreenRecorder.extractFrame(from: asset.url, at: 0.05)
    #expect(decoded.width == 640 && decoded.height == 480)
  }

  @Test("Aborted or cancelled start cleans up partial package directory and allows clean retry")
  func failedStartCleanupAndRetry() async throws {
    let controller = CaptureSessionController()
    let rect = CGRect(x: 0, y: 0, width: 320, height: 180)
    let display = DisplayDescriptor(id: 1, name: "Fixture", bounds: rect, visibleBounds: rect, scale: 1, isPrimary: true)
    let layout = try FrameLayout(canvas: rect.size, orientation: .horizontal, screenFraction: 1, cameraEnabled: false)

    let failedRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AutoFrameStudio-FailedStart-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: failedRoot) }
    let failedPackage = ProjectPackage(rootURL: failedRoot)
    try failedPackage.markRecordingInProgress()
    let failedConfig = CaptureSessionConfig(
      projectPackage: failedPackage,
      title: "Aborted",
      layout: layout,
      canvasSize: rect.size,
      orientation: .horizontal,
      screenFraction: 1,
      display: display,
      guide: rect,
      cameraEnabled: false,
      microphoneEnabled: false
    )
    try controller.beginWriting(config: failedConfig, screenSize: (320, 180))
    #expect(FileManager.default.fileExists(atPath: failedRoot.path))
    await controller.cancelRecording(removePackageDirectory: true)
    #expect(!FileManager.default.fileExists(atPath: failedRoot.path))

    // Pre-start display mismatch throws cleanly without creating any package directory.
    let mismatchRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AutoFrameStudio-Mismatch-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: mismatchRoot) }
    let mismatchConfig = CaptureSessionConfig(
      projectPackage: ProjectPackage(rootURL: mismatchRoot),
      title: "Mismatch",
      layout: layout,
      canvasSize: rect.size,
      orientation: .horizontal,
      screenFraction: 1,
      display: display,
      guide: rect,
      cameraEnabled: false,
      microphoneEnabled: false
    )
    await #expect(throws: DisplayChangeError.displayDisconnected(1)) {
      try await controller.start(config: mismatchConfig, availableDisplays: [secondary], shared: nil)
    }
    #expect(!FileManager.default.fileExists(atPath: mismatchRoot.path))
  }

  @Test("Picked Entire Screen on single display runs camera monitor during countdown only when countdown > 0 and camera enabled")
  func pickedEntireScreenCountdownCameraMonitorPolicy() {
    let withCountdown = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(withCountdown.runsCameraMonitorDuringCountdown)
    #expect(!withCountdown.runsCameraMonitorDuringCapture)

    let noCountdown = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 0,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(!noCountdown.runsCameraMonitorDuringCountdown)
    #expect(!noCountdown.runsCameraMonitorDuringCapture)

    let cameraDisabled = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: false,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(!cameraDisabled.runsCameraMonitorDuringCountdown)
    #expect(!cameraDisabled.runsCameraMonitorDuringCapture)
  }

  @Test("showsCameraInHUD enforces countdown preview, clean starting frame 1, on-demand recording reveal, and off states for stopping/idle/disabled camera")
  func showsCameraInHUDPhaseAndRevealGating() {
    let cleanSingleWithCountdown = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )

    // Countdown shows camera monitor even on single-display clean picked Entire Screen.
    #expect(cleanSingleWithCountdown.showsCameraInHUD(phase: .countdown(remaining: 3), cameraEnabled: true))
    // Starting hides camera so frame 1 stays 100% clean.
    #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: .starting, cameraEnabled: true))
    // Recording hides camera by default and shows it only when revealed on demand.
    #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: .recording(paused: false), cameraEnabled: true, hudRevealedOnDemand: false))
    #expect(cleanSingleWithCountdown.showsCameraInHUD(phase: .recording(paused: false), cameraEnabled: true, hudRevealedOnDemand: true))
    #expect(cleanSingleWithCountdown.showsCameraInHUD(phase: .recording(paused: true), cameraEnabled: true, hudRevealedOnDemand: true))
    // Stopping and idle never show camera (even if HUD was previously revealed on demand).
    #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: .stopping, cameraEnabled: true, hudRevealedOnDemand: false))
    #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: .stopping, cameraEnabled: true, hudRevealedOnDemand: true))
    #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: .idle, cameraEnabled: true, hudRevealedOnDemand: false))
    #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: .idle, cameraEnabled: true, hudRevealedOnDemand: true))

    // Disabled camera always returns false across every phase and reveal state.
    let allPhases: [RecordingPhase] = [.idle, .countdown(remaining: 3), .starting, .recording(paused: false), .recording(paused: true), .stopping]
    for phase in allPhases {
      #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: phase, cameraEnabled: false, hudRevealedOnDemand: false))
      #expect(!cleanSingleWithCountdown.showsCameraInHUD(phase: phase, cameraEnabled: false, hudRevealedOnDemand: true))
    }

    // Countdown == 0 disables countdown camera preview on single-display clean picked Entire Screen.
    let cleanSingleNoCountdown = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: true,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 0,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(!cleanSingleNoCountdown.showsCameraInHUD(phase: .countdown(remaining: 3), cameraEnabled: true))

    // Direct Entire Screen shows camera through countdown/starting/recording and hides it during stopping/idle.
    let directPlan = RecordingPresentationPlan.make(
      source: .entireScreen,
      isPicked: false,
      includeFloatingMonitor: false,
      cameraEnabled: true,
      countdownSeconds: 3,
      captureDisplay: primary,
      availableDisplays: [primary]
    )
    #expect(directPlan.showsCameraInHUD(phase: .countdown(remaining: 3), cameraEnabled: true))
    #expect(directPlan.showsCameraInHUD(phase: .starting, cameraEnabled: true))
    #expect(directPlan.showsCameraInHUD(phase: .recording(paused: false), cameraEnabled: true))
    #expect(!directPlan.showsCameraInHUD(phase: .stopping, cameraEnabled: true))
    #expect(!directPlan.showsCameraInHUD(phase: .idle, cameraEnabled: true))
  }
}
