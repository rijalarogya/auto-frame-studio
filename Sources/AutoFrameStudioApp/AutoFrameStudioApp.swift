import AppKit
import AVFoundation
import FrameCore
import FrameEngine
import SwiftUI

@MainActor
private final class StudioAppDelegate: NSObject, NSApplicationDelegate {
  // SwiftUI's single Window scene otherwise quits when orderOut hides Setup.
  // A floating NSPanel and a menu bar item do not count as main windows.
  weak var studio: StudioState?

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    studio?.currentScreen != .recording && studio?.isDesktopGuideVisible != true
  }

  var onReopen: (() -> Bool)?
  var onStopRecording: (() -> Void)?
  var onTogglePause: (() -> Void)?
  var onCancelStarting: (() -> Void)?
  var onShowControls: (() -> Void)?

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if onReopen?() == true {
      return false
    }
    return true
  }
}

@main
struct AutoFrameStudioApp: App {
  init() {
    // Diagnostic mode exits before constructing any preview view or requesting access.
    if CommandLine.arguments.contains("--check-access") {
      func status(_ kind: AVMediaType) -> String {
        switch AVCaptureDevice.authorizationStatus(for: kind) {
        case .authorized: "granted"
        case .notDetermined: "not requested"
        case .restricted: "restricted"
        case .denied: "denied"
        @unknown default: "unknown"
        }
      }
      print("Screen preflight: \(CGPreflightScreenCaptureAccess()), camera: \(status(.video)), microphone: \(status(.audio))")
      exit(0)
    }
  }

  @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var appDelegate
  @State private var state = StudioState()
  @State private var overlayController: GuideOverlayController?

  var body: some Scene {
    Window("Auto Frame Studio", id: "studio") {
      if CommandLine.arguments.contains("--check-recording-window") {
        Text("Checking recording controls…").padding().task {
          try? await Task.sleep(for: .milliseconds(400))
          guard let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) else { exit(2) }
          let overlay = GuideOverlayController(state: state)
          state.captureMode = .entireScreen
          state.currentScreen = .recording
          appDelegate.studio = state
          overlay.prepareForRecording()
          guard !window.isVisible else { exit(3) }
          // Use an independent callback because hiding a scene can cancel its view task.
          DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            overlay.restoreSetupWindow()
            guard window.isVisible else { exit(4) }
            print("Recording window survived and restored")
            exit(0)
          }
        }
      } else {
        RootStudioView(state: state, overlayController: $overlayController, appDelegate: appDelegate)
          .frame(minWidth: 860, minHeight: 580)
          .preferredColorScheme(.dark)
      }
    }
    .windowStyle(.titleBar)
    .commands {
      CommandGroup(after: .toolbar) {
        Button("Test chart") { overlayController?.showTestChart() }
          .disabled(state.currentScreen != .setup)
      }
      CommandMenu("Recording") {
        Button("Screen Recording Access…") { state.manageScreenAccess() }
          .disabled(state.currentScreen != .setup || state.requestingMedia)
        Divider()

        Button(state.isPaused ? "Resume Recording" : "Pause Recording") {
          appDelegate.onTogglePause?()
        }
        .disabled(!state.isRecording)

        Button("Stop Recording") {
          appDelegate.onStopRecording?()
        }
        .disabled(!state.isRecording)

        Divider()

        Button("Cancel Starting") {
          appDelegate.onCancelStarting?()
        }
        .disabled(state.currentScreen != .recording || state.isRecording)

        Button("Show Recording Controls") {
          appDelegate.onShowControls?()
        }
        .disabled(state.currentScreen != .recording)
      }
    }
  }
}

private struct CameraRequest: Equatable {
  let screen: AppScreen
  let enabled: Bool
  let access: AVAuthorizationStatus
  let cameraID: String?
  let refresh: Int
}

private struct ScreenRequest: Equatable {
  let region: PreviewRegion?
  let refresh: Int
}

@MainActor
@Observable
private final class RecordingHUDModel {
  var phase: RecordingPhase = .idle
  var sourceLabel: String = ""
  var isMenuBarOnlyDuringCapture = false
  var canHideToMenuBar = false
}

private struct RootStudioView: View {
  @Bindable var state: StudioState
  @Binding var overlayController: GuideOverlayController?
  let appDelegate: StudioAppDelegate

  private var captureController: CaptureSessionController { state.preview.recorder }
  @State private var clickMonitor = ClickMonitor()
  @State private var recordingMenu = RecordingMenu()
  @State private var hudModel = RecordingHUDModel()
  @State private var recordingHUDPanel: NSPanel?
  @State private var recordingTimer: Timer?
  @State private var recordingTask: Task<Void, Never>?
  @State private var activePlan: RecordingPresentationPlan?
  @State private var hudRevealedOnDemand = false
  @State private var lastMenuSecond = -1
  @State private var activeProjectPackage: ProjectPackage?
  @State private var recordingNotice: String?

  var body: some View {
    ZStack {
      switch state.currentScreen {
      case .library:
        RecordingsLibraryView(
          libraryURL: state.libraryURL,
          items: state.libraryItems,
          onBackToSetup: { state.currentScreen = .setup },
          onNewRecording: { state.currentScreen = .setup },
          onOpenProject: { pkg in state.currentScreen = .editor(pkg.rootURL) },
          onDeleteProjects: { packages in state.trashProjects(packages) },
          onChooseLibraryFolder: { state.chooseLibraryFolder() },
          onRefresh: { state.refreshLibrary() }
        )

      case .setup:
        SetupView(
          state: state,
          onToggleGuide: { ensureOverlay().toggleGuide() },
          onStartRecording: { beginRecordingFlow() },
          onOpenLibrary: {
            state.preview.releaseSelection()
            state.refreshLibrary()
            state.currentScreen = .library
          }
        )
        .onAppear { state.refreshDevices() }
        .task(id: [state.cameraEnabled, state.microphoneEnabled]) { await state.requestInputs() }

      case .recording:
        VStack(spacing: 18) {
          if let remaining = state.countdownRemaining {
            Text("\(remaining)")
              .font(.system(size: 72, weight: .bold).monospacedDigit())
              .foregroundStyle(AppTheme.accent)
            Text("Starting \(hudModel.sourceLabel.isEmpty ? "recording" : hudModel.sourceLabel)")
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(AppTheme.textSecondary)
            Button("Cancel") { cancelStartingRecording() }
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          } else if hudModel.phase == .stopping {
            ProgressView()
            Text("Finishing recording…")
              .font(.system(size: 13))
              .foregroundStyle(AppTheme.textSecondary)
          } else if !state.isRecording {
            ProgressView()
            Text("Starting capture…")
              .font(.system(size: 13))
              .foregroundStyle(AppTheme.textSecondary)
            Button("Cancel") { cancelStartingRecording() }
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          } else {
            RecordingHUDView(
              elapsedSeconds: state.recordingElapsedSeconds,
              isPaused: state.isPaused,
              onTogglePause: { togglePause() },
              onStop: { stopRecording() }
            )
            Text("Recording in progress. Use the floating controls, ● REC in the menu bar, or Stop to finish.")
              .font(.system(size: 12))
              .foregroundStyle(AppTheme.textMuted)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.windowBackground)

      case .editor(let url):
        EditorView(
          package: ProjectPackage(rootURL: url),
          onBackToLibrary: {
            state.preview.releaseSelection()
            state.refreshLibrary()
            state.currentScreen = .library
          }
        )
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
      if state.currentScreen == .setup { state.refreshDevices() }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
      if state.currentScreen == .setup { state.refreshDevices() }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      if state.currentScreen == .recording {
        if hudModel.phase != .stopping && hudModel.phase != .idle {
          revealRecordingControlsOnDemand()
        }
        return
      }
      guard state.currentScreen == .setup else { return }
      state.refreshPermissions()
      if !state.picker.isPresenting && state.preview.accessChanged() { state.screenRefresh += 1 }
    }
    .task(id: CameraRequest(screen: state.currentScreen, enabled: state.cameraEnabled, access: state.cameraAccess, cameraID: state.cameraID, refresh: state.previewRefresh)) {
      await state.preview.showCamera(enabled: (state.currentScreen == .setup || state.currentScreen == .recording) && state.cameraEnabled,
                                     recording: state.currentScreen == .recording, deviceID: state.cameraID)
    }
    .task(id: ScreenRequest(region: state.streamPreviewRegion, refresh: state.screenRefresh)) {
      await state.preview.showScreen(state.streamPreviewRegion)
    }
    .onDisappear {
      if state.currentScreen != .recording && !state.isDesktopGuideVisible {
        state.preview.releaseSelection()
        state.preview.stopCamera()
      }
    }
    .alert("Recording stopped", isPresented: Binding(get: { recordingNotice != nil }, set: { if !$0 { recordingNotice = nil } })) {
      Button("OK") { recordingNotice = nil }
    } message: { Text(recordingNotice ?? "") }
    .onAppear {
      let overlay = ensureOverlay()
      overlay.captureSetupWindowReference()
      state.openGuide = { [weak overlay] in overlay?.showGuide() }
      overlay.onRecordRequested = { beginRecordingFlow() }
      appDelegate.studio = state
      appDelegate.onReopen = {
        if state.currentScreen == .recording {
          revealRecordingControlsOnDemand()
          return true
        }
        if state.currentScreen == .setup && state.isDesktopGuideVisible {
          overlayController?.frontGuideWindows()
          return true
        }
        return false
      }
      appDelegate.onStopRecording = { stopRecording() }
      appDelegate.onTogglePause = { togglePause() }
      appDelegate.onCancelStarting = { cancelStartingRecording() }
      appDelegate.onShowControls = { revealRecordingControlsOnDemand() }
    }
  }

  @discardableResult
  private func ensureOverlay() -> GuideOverlayController {
    if let existing = overlayController {
      return existing
    }
    let controller = GuideOverlayController(state: state)
    overlayController = controller
    return controller
  }

  private func beginRecordingFlow() {
    guard state.currentScreen == .setup, !state.isRecording, hudModel.phase == .idle else { return }
    state.refreshDisplays()
    guard state.readyToRecord, let layout = state.currentLayout, let region = state.previewRegion,
      let source = region.source, let guide = try? source.bounds(on: region.display) else {
      state.statusMessage = "The source changed. Wait for the preview to refresh, then start again."
      state.screenRefresh += 1
      return
    }

    let isPicked = state.preview.shared != nil
    let plan = RecordingPresentationPlan.make(
      source: source,
      isPicked: isPicked,
      includeFloatingMonitor: state.includeFloatingMonitor,
      cameraEnabled: state.cameraEnabled,
      countdownSeconds: state.countdownSeconds,
      captureDisplay: region.display,
      availableDisplays: state.displays
    )
    let shared = state.preview.takeSelection()
    let canvas = state.canvasSize
    let recordingCamera = state.recordingCamera
    let overlay = ensureOverlay()
    overlay.captureSetupWindowReference()
    let startedFromDesktopGuide = state.captureMode == .autoFrame && state.isDesktopGuideVisible

    activePlan = plan
    hudRevealedOnDemand = false
    lastMenuSecond = -1
    recordingNotice = nil
    state.statusMessage = nil

    if plan.runsCameraMonitorDuringCountdown || plan.runsCameraMonitorDuringCapture {
      state.preview.startMonitor()
    } else {
      state.preview.stopMonitor()
    }

    let initialPhase: RecordingPhase = state.countdownSeconds > 0
      ? .countdown(remaining: state.countdownSeconds)
      : .starting
    hudModel.sourceLabel = plan.sourceLabel
    hudModel.isMenuBarOnlyDuringCapture = !plan.showsFloatingHUDDuringCapture
    hudModel.canHideToMenuBar = false
    hudModel.phase = initialPhase
    state.countdownRemaining = state.countdownSeconds > 0 ? state.countdownSeconds : nil

    // Present menu bar and floating controls BEFORE hiding Setup so the app never vanishes into a zero-UI gap.
    state.currentScreen = .recording
    if plan.showsFloatingHUDDuringCountdown || plan.showsFloatingHUDDuringCapture {
      showFloatingRecordingHUD(plan: plan, reposition: true)
    } else {
      hideFloatingRecordingHUD()
    }
    updateRecordingMenu(plan: plan)
    overlay.prepareForRecording(hideSetupWindow: true)

    recordingTask = Task { @MainActor in
      do {
        if state.countdownSeconds > 0 {
          for tick in stride(from: state.countdownSeconds, through: 1, by: -1) {
            try Task.checkCancellation()
            state.countdownRemaining = tick
            hudModel.phase = .countdown(remaining: tick)
            updateRecordingMenu(plan: plan)
            try await Task.sleep(for: .seconds(1))
          }
        }
        try Task.checkCancellation()
        state.countdownRemaining = nil
        hudModel.phase = .starting
        updateRecordingMenu(plan: plan)

        if !plan.showsFloatingHUDDuringCapture && !hudRevealedOnDemand {
          if !plan.runsCameraMonitorDuringCapture {
            state.preview.stopMonitor()
          }
          hideFloatingRecordingHUD()
          updateRecordingMenu(plan: plan)
          // Let WindowServer composite the hidden Setup/countdown HUD before frame 1 for clean capture.
          try await Task.sleep(for: .milliseconds(50))
        } else {
          if !plan.runsCameraMonitorDuringCapture && !hudRevealedOnDemand {
            state.preview.stopMonitor()
          }
          resizeFloatingRecordingHUD(plan: plan, reposition: false)
        }
        try Task.checkCancellation()

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let title = "Take \(formatter.string(from: Date()))"
        let pkgURL = state.libraryURL.appendingPathComponent("\(title).afstudio", isDirectory: true)
        let pkg = ProjectPackage(rootURL: pkgURL)
        activeProjectPackage = pkg

        let cfg = CaptureSessionConfig(
          projectPackage: pkg,
          title: title,
          layout: layout,
          canvasSize: canvas,
          orientation: canvas.width >= canvas.height ? .horizontal : .vertical,
          screenFraction: state.cameraEnabled ? state.screenFraction : 1,
          display: region.display,
          guide: guide,
          source: source,
          showsPointer: region.pointer,
          showsClicks: region.clicks,
          fps: 30,
          cameraEnabled: state.cameraEnabled,
          cameraTransform: recordingCamera,
          cameraDeviceID: state.cameraID,
          microphoneEnabled: state.microphoneEnabled,
          microphoneDeviceID: state.microphoneID,
          systemAudioEnabled: state.systemAudioEnabled,
          chartWindowID: overlay.chartWindowID
        )

        state.refreshDisplays()
        try await captureController.start(config: cfg, availableDisplays: state.displays, shared: shared)
        if Task.isCancelled {
          await captureController.cancelRecording(removePackageDirectory: true)
          throw CancellationError()
        }

        state.isRecording = true
        state.isPaused = false
        state.recordingElapsedSeconds = 0
        hudModel.phase = .recording(paused: false)
        lastMenuSecond = 0
        if plan.showsFloatingHUDDuringCapture || hudRevealedOnDemand {
          showFloatingRecordingHUD(plan: plan, reposition: recordingHUDPanel == nil)
        }
        updateRecordingMenu(plan: plan)

        let recorder = captureController
        if state.zoomOnClick || state.showsClicks, let primaryH = NSScreen.screens.first?.frame.height {
          let studioState = state
          clickMonitor.start(guide: guide, primaryDisplayHeight: primaryH, source: source, chartID: overlay.chartWindowID, followMovement: state.zoomOnClick) { [weak studioState] in
            guard let studioState, studioState.isRecording, !studioState.isPaused else { return nil }
            return recorder.elapsedSeconds
          }
        }

        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
          Task { @MainActor in
            guard state.isRecording else { return }
            if let reason = recorder.interruptionMessage {
              recordingNotice = "Recording interrupted: " + reason
              stopRecording()
            } else if !source.isWindow,
              (try? DisplayChangeValidator.verifyUnchanged(expected: region.display, availableDisplays: state.displays)) == nil {
              recordingNotice = "The recording display changed. Recording stopped."
              stopRecording()
            } else {
              let elapsed = recorder.elapsedSeconds
              state.recordingElapsedSeconds = elapsed
              let wholeSecond = max(0, Int(elapsed.rounded(.down)))
              if wholeSecond != lastMenuSecond {
                lastMenuSecond = wholeSecond
                updateRecordingMenu(plan: plan)
              }
            }
          }
        }
        recordingTask = nil
      } catch is CancellationError {
        restoreAfterAbort(
          shared: shared,
          isPicked: isPicked,
          overlay: overlay,
          returnToDesktopGuide: startedFromDesktopGuide,
          errorMessage: nil
        )
      } catch {
        restoreAfterAbort(
          shared: shared,
          isPicked: isPicked,
          overlay: overlay,
          returnToDesktopGuide: false,
          errorMessage: "Recording could not start: \(error.localizedDescription)"
        )
      }
    }
  }

  private func restoreAfterAbort(
    shared: SharedCapture?,
    isPicked: Bool,
    overlay: GuideOverlayController,
    returnToDesktopGuide: Bool,
    errorMessage: String?
  ) {
    recordingTask = nil
    recordingTimer?.invalidate()
    recordingTimer = nil
    recordingMenu.hide()
    hideFloatingRecordingHUD()
    state.preview.stopMonitor()
    clickMonitor.stop()
    state.countdownRemaining = nil
    state.isRecording = false
    state.isPaused = false
    state.recordingElapsedSeconds = 0
    activeProjectPackage = nil
    activePlan = nil
    hudRevealedOnDemand = false
    lastMenuSecond = -1
    hudModel.phase = .idle
    hudModel.canHideToMenuBar = false

    if let shared {
      state.preview.restoreSelection(shared, picked: isPicked)
    }

    state.statusMessage = errorMessage
    state.currentScreen = .setup

    if returnToDesktopGuide && errorMessage == nil {
      overlay.restoreAutoFrameGuideAfterCancel()
    } else {
      overlay.hideGuide(releasePickedSelection: false)
    }
  }

  private func cancelStartingRecording() {
    guard hudModel.phase.canCancel else { return }
    recordingTask?.cancel()
  }

  private func revealRecordingControlsOnDemand() {
    guard state.currentScreen == .recording, let plan = activePlan,
      hudModel.phase != .idle, hudModel.phase != .stopping else { return }
    if recordingHUDPanel?.isVisible == true {
      recordingHUDPanel?.orderFrontRegardless()
      return
    }
    if plan.allowsOnDemandHUDReveal {
      hudRevealedOnDemand = true
      hudModel.canHideToMenuBar = true
      if state.cameraEnabled {
        state.preview.startMonitor()
      }
      showFloatingRecordingHUD(plan: plan, reposition: recordingHUDPanel == nil)
      updateRecordingMenu(plan: plan)
    } else {
      showFloatingRecordingHUD(plan: plan, reposition: recordingHUDPanel == nil)
      recordingHUDPanel?.orderFrontRegardless()
      updateRecordingMenu(plan: plan)
    }
  }

  private func hideFloatingControlsToMenuBar() {
    guard let plan = activePlan, plan.allowsOnDemandHUDReveal else { return }
    hudRevealedOnDemand = false
    hudModel.canHideToMenuBar = false
    state.preview.stopMonitor()
    hideFloatingRecordingHUD()
    updateRecordingMenu(plan: plan)
  }

  private func togglePause() {
    guard state.isRecording, hudModel.phase.isCapturing else { return }
    if state.isPaused {
      captureController.resume()
      state.isPaused = false
    } else {
      captureController.pause()
      state.isPaused = true
    }
    hudModel.phase = .recording(paused: state.isPaused)
    if let plan = activePlan {
      updateRecordingMenu(plan: plan)
    }
  }

  private func stopRecording() {
    guard state.isRecording, hudModel.phase != .stopping else { return }
    hudModel.phase = .stopping
    recordingTimer?.invalidate()
    recordingTimer = nil
    recordingTask = nil
    if let plan = activePlan {
      updateRecordingMenu(plan: plan)
      if recordingHUDPanel != nil {
        resizeFloatingRecordingHUD(plan: plan, reposition: false)
      }
    }
    state.preview.stopMonitor()
    let recordedClicks = (state.zoomOnClick || state.showsClicks) ? clickMonitor.recordedClicks : []
    let pointerPath = clickMonitor.pointerPath
    let highlightClicks = state.showsClicks
    clickMonitor.stop()
    state.isRecording = false
    state.isPaused = false

    let pkg = activeProjectPackage
    activeProjectPackage = nil
    let zoomStrength = state.zoomStrength
    let zoomEnabled = state.zoomOnClick

    Task { @MainActor in
      defer {
        hideFloatingRecordingHUD()
        recordingMenu.hide()
        hudModel.phase = .idle
        hudModel.canHideToMenuBar = false
        activePlan = nil
        hudRevealedOnDemand = false
        lastMenuSecond = -1
      }
      do {
        let result = try await captureController.stop()
        if let pkg {
          var manifest = result.manifest
          if !recordedClicks.isEmpty {
            manifest.highlightClicks = highlightClicks
            manifest.pointerPath = pointerPath
            manifest.saveClicks(recordedClicks)
            manifest.saveZoomSegments(
              zoomEnabled ? ZoomEvaluator.buildSegments(
                from: recordedClicks,
                strength: zoomStrength,
                clipDuration: manifest.capture.durationSeconds
              ) : []
            )
            try pkg.saveManifest(manifest)
          }
          state.refreshLibrary()
          state.currentScreen = .editor(pkg.rootURL)
        } else {
          state.currentScreen = .setup
        }
        overlayController?.hideGuide(releasePickedSelection: false)
      } catch {
        state.currentScreen = .setup
        state.statusMessage = "Stop failed: \(error.localizedDescription)"
        overlayController?.hideGuide(releasePickedSelection: false)
      }
    }
  }

  private func updateRecordingMenu(plan: RecordingPresentationPlan) {
    guard plan.showsMenuBarControl else { return }
    recordingMenu.update(
      phase: hudModel.phase,
      elapsedSeconds: state.recordingElapsedSeconds,
      sourceLabel: plan.sourceLabel,
      hudVisible: recordingHUDPanel?.isVisible == true,
      canHideHUD: plan.allowsOnDemandHUDReveal && hudRevealedOnDemand,
      callbacks: RecordingMenu.Callbacks(
        onPause: { togglePause() },
        onStop: { stopRecording() },
        onCancel: { cancelStartingRecording() },
        onShowControls: { revealRecordingControlsOnDemand() },
        onHideControls: { hideFloatingControlsToMenuBar() }
      )
    )
  }

  private func showsCameraInHUD(plan: RecordingPresentationPlan) -> Bool {
    plan.showsCameraInHUD(
      phase: hudModel.phase,
      cameraEnabled: state.cameraEnabled,
      hudRevealedOnDemand: hudRevealedOnDemand
    )
  }

  private func preferredHUDSize(plan: RecordingPresentationPlan) -> NSSize {
    let width: CGFloat = 264
    let withCamera = showsCameraInHUD(plan: plan)
    switch hudModel.phase {
    case .countdown:
      if withCamera {
        return NSSize(width: width, height: plan.allowsOnDemandHUDReveal ? 268 : 236)
      }
      return NSSize(width: width, height: plan.allowsOnDemandHUDReveal ? 142 : 108)
    case .starting:
      let showStartingCamera = withCamera || (state.cameraEnabled && hudRevealedOnDemand)
      return NSSize(width: width, height: showStartingCamera ? 216 : 96)
    case .recording:
      let bannerHeight: CGFloat = hudModel.canHideToMenuBar ? 30 : 0
      return NSSize(width: width, height: (withCamera ? 210 : 76) + bannerHeight)
    case .stopping, .idle:
      return NSSize(width: width, height: 72)
    }
  }

  private func showFloatingRecordingHUD(plan: RecordingPresentationPlan, reposition: Bool) {
    if recordingHUDPanel == nil {
      let size = preferredHUDSize(plan: plan)
      let panel = MonitorPanel(
        contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
        styleMask: [.nonactivatingPanel, .borderless],
        backing: .buffered,
        defer: false
      )
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      panel.hidesOnDeactivate = false
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = true
      panel.level = .floating
      panel.sharingType = .none
      panel.isMovableByWindowBackground = true
      recordingHUDPanel = panel
      let host = NSHostingView(
        rootView: FloatingControls(
          state: state,
          model: hudModel,
          onTogglePause: { togglePause() },
          onStop: { stopRecording() },
          onCancel: { cancelStartingRecording() },
          onHideToMenuBar: { hideFloatingControlsToMenuBar() }
        )
      )
      host.sizingOptions = []
      panel.contentView = host
    }
    resizeFloatingRecordingHUD(plan: plan, reposition: reposition)
    recordingHUDPanel?.orderFrontRegardless()
  }

  private func resizeFloatingRecordingHUD(plan: RecordingPresentationPlan, reposition: Bool) {
    guard let panel = recordingHUDPanel as? MonitorPanel else { return }
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    let size = preferredHUDSize(plan: plan)

    switch plan.hudPlacement {
    case .autoFrameToolbar(let avoidGuide):
      let avoidRect = avoidGuide.map { AppKitCoordinateBridge.toAppKit($0, primaryDisplayHeight: primaryHeight) }
      panel.avoid = avoidRect
      panel.isMovableByWindowBackground = (avoidRect == nil)
    case .displayCorner(_, let avoidDisplayBounds):
      let avoidRect = avoidDisplayBounds.map { AppKitCoordinateBridge.toAppKit($0, primaryDisplayHeight: primaryHeight) }
      panel.avoid = avoidRect
      panel.isMovableByWindowBackground = (avoidRect == nil)
    case .menuBarOnlyDuringCapture:
      panel.avoid = nil
      panel.isMovableByWindowBackground = true
    }

    if reposition {
      var origin = panel.frame.origin
      var clampBounds: CGRect?
      switch plan.hudPlacement {
      case .autoFrameToolbar:
        if let geom = state.currentGuideGeometry, primaryHeight > 0 {
          let rect = AppKitCoordinateBridge.toAppKit(geom.toolbar, primaryDisplayHeight: primaryHeight)
          origin = NSPoint(x: rect.minX, y: rect.maxY - size.height)
          clampBounds = AppKitCoordinateBridge.toAppKit(state.selectedDisplay.visibleBounds, primaryDisplayHeight: primaryHeight)
        }
      case .displayCorner(let display, _):
        if primaryHeight > 0 {
          let rect = AppKitCoordinateBridge.toAppKit(display.visibleBounds, primaryDisplayHeight: primaryHeight)
          origin = NSPoint(x: rect.maxX - size.width - 14, y: rect.maxY - size.height - 12)
          clampBounds = rect
        }
      case .menuBarOnlyDuringCapture(let display):
        if primaryHeight > 0 {
          let rect = AppKitCoordinateBridge.toAppKit(display.visibleBounds, primaryDisplayHeight: primaryHeight)
          origin = NSPoint(x: rect.maxX - size.width - 14, y: rect.maxY - size.height - 12)
          clampBounds = rect
        }
      }
      if let clampBounds {
        origin.x = min(max(clampBounds.minX + 8, origin.x), max(clampBounds.minX + 8, clampBounds.maxX - size.width - 8))
        origin.y = min(max(clampBounds.minY + 8, origin.y), max(clampBounds.minY + 8, clampBounds.maxY - size.height - 8))
      }
      panel.setFrame(NSRect(origin: origin, size: size), display: true)
    } else {
      let old = panel.frame
      var origin = NSPoint(x: old.maxX - size.width, y: old.maxY - size.height)
      if let screen = panel.screen ?? NSScreen.main {
        let visible = screen.visibleFrame
        origin.x = min(max(visible.minX + 8, origin.x), max(visible.minX + 8, visible.maxX - size.width - 8))
        origin.y = min(max(visible.minY + 8, origin.y), max(visible.minY + 8, visible.maxY - size.height - 8))
      }
      let proposed = NSRect(origin: origin, size: size)
      if panel.avoid?.insetBy(dx: -4, dy: -4).intersects(proposed) == true {
        panel.setContentSize(size)
      } else {
        panel.setFrame(proposed, display: true)
      }
    }
  }

  private func hideFloatingRecordingHUD() {
    recordingHUDPanel?.orderOut(nil)
    recordingHUDPanel?.contentView = nil
    recordingHUDPanel = nil
  }
}


private struct FloatingControls: View {
  @Bindable var state: StudioState
  @Bindable var model: RecordingHUDModel
  let onTogglePause: () -> Void
  let onStop: () -> Void
  let onCancel: () -> Void
  let onHideToMenuBar: () -> Void

  var body: some View {
    VStack(spacing: 6) {
      if shouldShowCamera, let image = state.preview.camera.image {
        if state.showsCircle {
          FramedCamera(image: image, state: state, circular: true)
            .frame(width: 132, height: 132)
            .clipShape(Circle())
            .overlay {
              Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
            }
            .overlay(MonitorHandle().help("Drag to move"))
        } else {
          let pane = state.currentLayout?.camera?.size ?? CGSize(width: 16, height: 9)
          let ratio = pane.width / max(1, pane.height)
          FramedCamera(image: image, state: state, circular: false)
            .frame(width: min(244, 132 * ratio), height: min(132, 244 / ratio))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(MonitorHandle().help("Drag to move"))
        }
      }

      switch model.phase {
      case .countdown(let remaining):
        VStack(spacing: 8) {
          HStack(spacing: 8) {
            Circle().fill(AppTheme.danger).frame(width: 8, height: 8)
            Text(model.sourceLabel.isEmpty ? "Recording" : model.sourceLabel)
              .font(.system(size: 12, weight: .semibold))
              .lineLimit(1)
              .truncationMode(.tail)
            Spacer(minLength: 4)
            Button("Cancel", action: onCancel)
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          }
          HStack(spacing: 10) {
            Text("\(remaining)")
              .font(.system(size: 32, weight: .bold).monospacedDigit())
              .foregroundStyle(AppTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
              Text(model.isMenuBarOnlyDuringCapture ? "Clean screen capture" : "Starting recording…")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
              if model.isMenuBarOnlyDuringCapture {
                Text("Stop from ● REC in menu bar or Dock")
                  .font(.system(size: 11))
                  .foregroundStyle(AppTheme.textSecondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            Spacer(minLength: 0)
          }
        }
        .padding(12)
        .frame(width: 248)
        .background(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(AppTheme.sidebarBackground)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
            .overlay(MonitorHandle())
        )

      case .starting:
        HStack(spacing: 10) {
          ProgressView().controlSize(.small)
          Text("Starting capture…")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 4)
          Button("Cancel", action: onCancel)
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 248)
        .background(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(AppTheme.sidebarBackground)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
            .overlay(MonitorHandle())
        )

      case .recording:
        VStack(spacing: 4) {
          if model.canHideToMenuBar {
            HStack(spacing: 6) {
              Circle().fill(AppTheme.warning).frame(width: 7, height: 7)
              Text("Visible in recording")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
              Spacer(minLength: 4)
              Button(action: onHideToMenuBar) {
                Label("Hide", systemImage: "eye.slash")
                  .font(.system(size: 11, weight: .semibold))
              }
              .buttonStyle(.plain)
              .foregroundStyle(AppTheme.accent)
              .help("Hide controls back to ● REC in the menu bar for clean capture")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(width: 240)
            .background(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
            )
          }
          RecordingHUDView(
            elapsedSeconds: state.recordingElapsedSeconds,
            isPaused: state.isPaused,
            onTogglePause: onTogglePause,
            onStop: onStop
          )
          .background(MonitorHandle())
        }

      case .stopping, .idle:
        HStack(spacing: 10) {
          ProgressView().controlSize(.small)
          Text("Finishing take…")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(AppTheme.sidebarBackground)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
        )
      }
    }
    .preferredColorScheme(.dark)
  }

  private var shouldShowCamera: Bool {
    guard state.cameraEnabled else { return false }
    switch model.phase {
    case .countdown:
      return true
    case .starting, .recording:
      return !model.isMenuBarOnlyDuringCapture || model.canHideToMenuBar
    case .stopping, .idle:
      return false
    }
  }
}

// Always-reachable menu bar indicator and controls across countdown, startup, active capture, and stop.
// Uses a persistent NSMenu updated in place so 1-second timer updates never dismiss an open menu.
@MainActor
private final class RecordingMenu: NSObject {
  struct Callbacks {
    let onPause: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void
    let onShowControls: () -> Void
    let onHideControls: () -> Void
  }

  private var item: NSStatusItem?
  private var menu: NSMenu?
  private var headerItem: NSMenuItem?
  private var stopItem: NSMenuItem?
  private var pauseItem: NSMenuItem?
  private var cancelItem: NSMenuItem?
  private var controlsSeparator: NSMenuItem?
  private var controlsItem: NSMenuItem?
  private var showingHideControls = false
  private var callbacks: Callbacks?

  private func ensureStatusItem() -> NSStatusItem {
    if let item { return item }
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let persistentMenu = NSMenu()
    persistentMenu.autoenablesItems = false

    let header = NSMenuItem(title: "Auto Frame Studio", action: nil, keyEquivalent: "")
    header.isEnabled = false
    persistentMenu.addItem(header)
    persistentMenu.addItem(.separator())

    let stop = NSMenuItem(title: "Stop Recording", action: #selector(finish), keyEquivalent: "")
    stop.target = self
    persistentMenu.addItem(stop)

    let pause = NSMenuItem(title: "Pause Recording", action: #selector(togglePause), keyEquivalent: "")
    pause.target = self
    persistentMenu.addItem(pause)

    let cancel = NSMenuItem(title: "Cancel Recording", action: #selector(cancelAction), keyEquivalent: "")
    cancel.target = self
    persistentMenu.addItem(cancel)

    let sep = NSMenuItem.separator()
    persistentMenu.addItem(sep)

    let controls = NSMenuItem(title: "Show Floating Controls", action: #selector(toggleControlsVisibility), keyEquivalent: "")
    controls.target = self
    persistentMenu.addItem(controls)

    status.menu = persistentMenu
    self.item = status
    self.menu = persistentMenu
    self.headerItem = header
    self.stopItem = stop
    self.pauseItem = pause
    self.cancelItem = cancel
    self.controlsSeparator = sep
    self.controlsItem = controls
    return status
  }

  func update(
    phase: RecordingPhase,
    elapsedSeconds: Double,
    sourceLabel: String,
    hudVisible: Bool,
    canHideHUD: Bool,
    callbacks: Callbacks
  ) {
    self.callbacks = callbacks
    let status = ensureStatusItem()

    if let button = status.button {
      let symbolName: String
      let tint: NSColor
      switch phase {
      case .countdown, .starting, .recording(paused: false):
        symbolName = "record.circle.fill"
        tint = .systemRed
      case .recording(paused: true):
        symbolName = "pause.circle.fill"
        tint = .systemOrange
      case .stopping, .idle:
        symbolName = "stop.circle.fill"
        tint = .secondaryLabelColor
      }
      let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        .applying(.init(paletteColors: [tint]))
      let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Auto Frame Studio recording controls")?
        .withSymbolConfiguration(config)
      image?.isTemplate = false
      button.image = image
      button.imagePosition = .imageLeading

      let title = RecordingPresentationPlan.menuBarTitle(phase: phase, elapsedSeconds: elapsedSeconds)
      button.attributedTitle = NSAttributedString(
        string: title.isEmpty ? "" : " " + title,
        attributes: [
          .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
          .foregroundColor: NSColor.labelColor,
        ]
      )
      button.toolTip = "Auto Frame Studio — \(sourceLabel)"
    }

    switch phase {
    case .countdown(let remaining):
      headerItem?.title = "Starting \(sourceLabel) in \(remaining)…"
      stopItem?.isHidden = true
      pauseItem?.isHidden = true
      cancelItem?.isHidden = false
      cancelItem?.isEnabled = true
      controlsSeparator?.isHidden = hudVisible
      controlsItem?.isHidden = hudVisible
      controlsItem?.title = "Show Floating Controls"
      controlsItem?.isEnabled = true
      showingHideControls = false

    case .starting:
      headerItem?.title = "Starting \(sourceLabel)…"
      stopItem?.isHidden = true
      pauseItem?.isHidden = true
      cancelItem?.isHidden = false
      cancelItem?.isEnabled = true
      controlsSeparator?.isHidden = hudVisible
      controlsItem?.isHidden = hudVisible
      controlsItem?.title = "Show Floating Controls"
      controlsItem?.isEnabled = true
      showingHideControls = false

    case .recording(let paused):
      let clock = RecordingPresentationPlan.menuBarTitle(phase: phase, elapsedSeconds: elapsedSeconds)
      headerItem?.title = "\(paused ? "Paused" : "Recording") \(sourceLabel) · \(clock)"
      stopItem?.isHidden = false
      stopItem?.isEnabled = true
      pauseItem?.isHidden = false
      pauseItem?.isEnabled = true
      pauseItem?.title = paused ? "Resume Recording" : "Pause Recording"
      cancelItem?.isHidden = true
      controlsSeparator?.isHidden = false
      controlsItem?.isHidden = false
      controlsItem?.isEnabled = true
      if !hudVisible {
        controlsItem?.title = "Show Floating Controls"
        showingHideControls = false
      } else if canHideHUD {
        controlsItem?.title = "Hide Floating Controls (Clean Screen)"
        showingHideControls = true
      } else {
        controlsItem?.title = "Bring Controls to Front"
        showingHideControls = false
      }

    case .stopping:
      headerItem?.title = "Finishing \(sourceLabel)…"
      stopItem?.isHidden = true
      pauseItem?.isHidden = true
      cancelItem?.isHidden = true
      controlsSeparator?.isHidden = true
      controlsItem?.isHidden = true
      showingHideControls = false

    case .idle:
      headerItem?.title = "Auto Frame Studio"
      stopItem?.isHidden = true
      pauseItem?.isHidden = true
      cancelItem?.isHidden = true
      controlsSeparator?.isHidden = true
      controlsItem?.isHidden = true
      showingHideControls = false
    }
  }

  @objc private func togglePause() { callbacks?.onPause() }
  @objc private func finish() { callbacks?.onStop() }
  @objc private func cancelAction() { callbacks?.onCancel() }
  @objc private func toggleControlsVisibility() {
    if showingHideControls {
      callbacks?.onHideControls()
    } else {
      callbacks?.onShowControls()
    }
  }

  func hide() {
    if let item { NSStatusBar.system.removeStatusItem(item) }
    item = nil
    menu = nil
    headerItem = nil
    stopItem = nil
    pauseItem = nil
    cancelItem = nil
    controlsSeparator = nil
    controlsItem = nil
    showingHideControls = false
    callbacks = nil
  }
}

private final class MonitorPanel: NSPanel {
  var avoid: CGRect?
}

private struct MonitorHandle: NSViewRepresentable {
  final class Handle: NSView {
    private var offset = CGPoint.zero
    override func mouseDown(with event: NSEvent) { offset = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
      guard let window = window as? MonitorPanel else { return }
      let point = NSEvent.mouseLocation
      var frame = window.frame
      frame.origin = CGPoint(x: point.x - offset.x, y: point.y - offset.y)
      if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
        frame = window.constrainFrameRect(frame, to: screen)
        frame.origin.y = max(screen.visibleFrame.minY, frame.minY)
      }
      guard window.avoid?.insetBy(dx: -4, dy: -4).intersects(frame) != true else { return }
      window.setFrameOrigin(frame.origin)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  }
  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ nsView: Handle, context: Context) {}
}
