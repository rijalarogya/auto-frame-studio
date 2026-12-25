import AppKit
import AVFoundation
import FrameCore
import FrameEngine
import SwiftUI

enum AppScreen: Equatable {
  case library
  case setup
  case recording
  case editor(URL)
}

@MainActor
@Observable
final class StudioState {
  let preview = LivePreview()
  let picker = SourcePicker()
  var openGuide: (() -> Void)?
  func chooseSource() { picker.present(for: self) }

  var cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
  var micAccess = AVCaptureDevice.authorizationStatus(for: .audio)
  var requestingMedia = false

  func refreshPermissions() {
    cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    micAccess = AVCaptureDevice.authorizationStatus(for: .audio)
  }

  func requestInputs() async {
    guard !requestingMedia else { return }
    requestingMedia = true
    defer { requestingMedia = false }
    refreshPermissions()
    // Recheck switches after each dialog. Never loop if a request returns undecided.
    var asked = Set<AVMediaType>()
    while currentScreen == .setup,
          let kind = CapturePermissions.next(camera: cameraEnabled, microphone: microphoneEnabled,
                                             video: cameraAccess, audio: micAccess),
          asked.insert(kind).inserted {
      _ = await AVCaptureDevice.requestAccess(for: kind)
      refreshPermissions()
    }
  }

  func retryScreenPreview() {
    guard preview.shared == nil else { return }
    preview.retryScreenAccess()
    screenRefresh += 1
  }

  func manageScreenAccess() {
    if !CGPreflightScreenCaptureAccess(), CGRequestScreenCaptureAccess() {
      if preview.needsSource { retryScreenPreview() }
      return
    }
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
      NSWorkspace.shared.open(url)
    }
  }

  var previewRefresh = 0
  var screenRefresh = 0
  var cameraID: String? {
    didSet { if cameraID != oldValue { preview.camera.image = nil } }
  }
  var microphoneID: String?
  var cameras: [AVCaptureDevice] = []
  var microphones: [AVCaptureDevice] = []

  func refreshDevices() {
    cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
      mediaType: .video, position: .unspecified).devices
    microphones = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
      mediaType: .audio, position: .unspecified).devices
    if !cameras.contains(where: { $0.uniqueID == cameraID }) {
      cameraID = AVCaptureDevice.default(for: .video)?.uniqueID ?? cameras.first?.uniqueID
    }
    if !microphones.contains(where: { $0.uniqueID == microphoneID }) {
      microphoneID = AVCaptureDevice.default(for: .audio)?.uniqueID ?? microphones.first?.uniqueID
    }
  }

  var selectedWindow: WindowChoice?
  var includeFloatingMonitor = false
  var showsPointer = true
  var showsClicks = true
  var testZoom = 0
  var readyToRecord: Bool {
    !isAdjustingScreenFraction && (preview.screen.ready || preview.displayStandby) && preview.activeRegion == previewRegion
      && previewRegion?.source != nil && (!cameraEnabled || (cameraAccess == .authorized && preview.camera.ready))
      && (!microphoneEnabled || micAccess == .authorized)
  }

  var isAdjustingScreenFraction = false
  private var frozenPreviewRegion: PreviewRegion?

  /// Keeps the floating Auto Frame HUD stationary and defers preview stream restarts
  /// while the user is actively dragging the screen-share slider or composition divider.
  func setAdjustingScreenFraction(_ adjusting: Bool) {
    guard isAdjustingScreenFraction != adjusting else { return }
    frozenPreviewRegion = adjusting ? previewRegion : nil
    isAdjustingScreenFraction = adjusting
    if !adjusting {
      onGeometryChanged?()
    }
  }

  /// Preview region observed by the live ScreenCaptureKit task so continuous slider drags
  /// do not tear down and restart the stream on every tick.
  var streamPreviewRegion: PreviewRegion? {
    isAdjustingScreenFraction ? frozenPreviewRegion : previewRegion
  }

  var previewRegion: PreviewRegion? {
    guard currentScreen == .setup else { return nil }
    let source: CaptureSource?
    switch captureMode {
    case .autoFrame:
      guard let geometry = currentGuideGeometry else { return nil }
      source = .autoFrame(geometry.guide)
    case .entireScreen: source = .entireScreen
    case .window: source = selectedWindow.map(CaptureSource.window)
    }
    return PreviewRegion(display: selectedDisplay, source: source, pointer: showsPointer, clicks: showsClicks)
  }
  var currentScreen: AppScreen = .setup

  // Local project library folder (user-selectable, defaults to ~/Movies/Auto Frame Studio).
  var libraryURL: URL
  var libraryItems: [LibraryItem] = []

  // Orientation & remembered per-orientation framing defaults.
  var orientation: Orientation = .vertical {
    didSet {
      if oldValue != orientation { setAdjustingScreenFraction(false) }
      preferredGuideCenter = nil
      onGeometryChanged?()
    }
  }
  var verticalScreenFraction: CGFloat = 0.60 {
    didSet { onGeometryChanged?() }
  }
  var horizontalScreenFraction: CGFloat = 0.65 {
    didSet { onGeometryChanged?() }
  }
  var nonAutoFrameSplitCameraShare: CGFloat = CompositionSettings.defaultSplitCameraShare {
    didSet {
      let clamped = CompositionSettings.clampSplitCameraShare(nonAutoFrameSplitCameraShare)
      if clamped != nonAutoFrameSplitCameraShare {
        nonAutoFrameSplitCameraShare = clamped
        return
      }
      onGeometryChanged?()
    }
  }

  var activeSplitFractionRange: ClosedRange<CGFloat> {
    if captureMode == .autoFrame {
      return 0.25...0.85
    }
    let lower = 1.0 - CompositionSettings.splitCameraShareRange.upperBound
    let upper = 1.0 - CompositionSettings.splitCameraShareRange.lowerBound
    return lower...upper
  }

  var activeSplitScreenFraction: CGFloat {
    get { screenFraction }
    set { screenFraction = newValue }
  }

  var screenFraction: CGFloat {
    get {
      if captureMode == .autoFrame {
        return orientation == .vertical ? verticalScreenFraction : horizontalScreenFraction
      }
      return 1.0 - nonAutoFrameSplitCameraShare
    }
    set {
      let range = activeSplitFractionRange
      let clamped = min(range.upperBound, max(range.lowerBound, newValue))
      if captureMode == .autoFrame {
        if orientation == .vertical {
          verticalScreenFraction = clamped
        } else {
          horizontalScreenFraction = clamped
        }
      } else {
        nonAutoFrameSplitCameraShare = CompositionSettings.clampSplitCameraShare(1.0 - clamped)
      }
    }
  }

  var captureMode: CaptureMode = .autoFrame {
    didSet {
      if oldValue != captureMode {
        setAdjustingScreenFraction(false)
        preview.releaseSelection()
      }
      onGeometryChanged?()
    }
  }
  var guideSizeOption: GuideSizeOption = .centered {
    didSet { preferredGuideCenter = nil }
  }
  var cameraEnabled: Bool = true {
    didSet {
      UserDefaults.standard.set(!cameraEnabled, forKey: "cameraOff")
      onGeometryChanged?()
    }
  }
  var cameraTransform = CameraTransform()
  var useCircle = true
  var bubble = CameraBubble()
  var showsCircle: Bool { cameraEnabled && captureMode != .autoFrame && useCircle }
  var recordingCamera: CameraTransform {
    var transform = cameraTransform
    transform.restingLayout = showsCircle ? .floating : .splitScreenFirst
    if showsCircle {
      transform.bubble = bubble
      transform.savedFloatingBubble = bubble
    } else {
      transform.bubble = nil
    }
    return transform
  }
  // Remembered independently per orientation, default off for precise framing.
  var verticalZoomOnClick = UserDefaults.standard.bool(forKey: "verticalClickZoom") {
    didSet { UserDefaults.standard.set(verticalZoomOnClick, forKey: "verticalClickZoom") }
  }
  var horizontalZoomOnClick = UserDefaults.standard.bool(forKey: "horizontalClickZoom") {
    didSet { UserDefaults.standard.set(horizontalZoomOnClick, forKey: "horizontalClickZoom") }
  }
  var zoomOnClick: Bool {
    get { orientation == .vertical ? verticalZoomOnClick : horizontalZoomOnClick }
    set {
      if orientation == .vertical {
        verticalZoomOnClick = newValue
      } else {
        horizontalZoomOnClick = newValue
      }
    }
  }
  var zoomStrength: CGFloat = 1.6

  // Audio & countdown settings.
  var microphoneEnabled: Bool = true
  var systemAudioEnabled: Bool = false
  var countdownSeconds: Int = 3

  // Live capture state.
  var isRecording: Bool = false
  var isPaused: Bool = false
  var countdownRemaining: Int? = nil
  var recordingElapsedSeconds: Double = 0

  // Display selection & guide positioning.
  var displays: [DisplayDescriptor] = []
  var selectedDisplayID: UInt32 = 0 {
    didSet {
      guard oldValue != selectedDisplayID else { return }
      setAdjustingScreenFraction(false)
      preferredGuideCenter = nil
      onGeometryChanged?()
    }
  }
  var preferredGuideCenter: CGPoint? = nil {
    didSet { onGeometryChanged?() }
  }
  var isDesktopGuideVisible: Bool = false
  var isTestChartVisible: Bool = false
  var statusMessage: String? = nil

  var onGeometryChanged: (() -> Void)?

  init() {
    let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
    cameraEnabled = !UserDefaults.standard.bool(forKey: "cameraOff")
    self.libraryURL = movies.appendingPathComponent("Auto Frame Studio", isDirectory: true)
    refreshDisplays()
    if !CommandLine.arguments.contains("--check-recording-window") { refreshLibrary() }
  }

  var matchesSource: Bool { !cameraEnabled && captureMode != .autoFrame }

  var canvasSize: CGSize {
    if matchesSource {
      let size = captureMode == .window ? selectedWindow?.frame.size : selectedDisplay.bounds.size
      return ExportResolution.p1080.fittedSize(for: size ?? selectedDisplay.bounds.size)
    }
    return orientation == .vertical
      ? CGSize(width: 1080, height: 1920)
      : CGSize(width: 1920, height: 1080)
  }

  var aspectLabel: String {
    if matchesSource { return "\(Int(canvasSize.width)) × \(Int(canvasSize.height))" }
    return orientation == .vertical ? "9:16 · 1080 × 1920" : "16:9 · 1920 × 1080"
  }

  var selectedDisplay: DisplayDescriptor {
    if let match = displays.first(where: { $0.id == selectedDisplayID }) {
      return match
    }
    if let first = displays.first {
      return first
    }
    return DisplayDescriptor(
      id: 0,
      name: "Default Display",
      bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
      visibleBounds: CGRect(x: 0, y: 36, width: 1440, height: 864),
      scale: 2.0,
      isPrimary: true
    )
  }

  var currentLayout: FrameLayout? {
    try? FrameLayout(
      canvas: canvasSize,
      orientation: orientation,
      screenFraction: screenFraction,
      cameraEnabled: cameraEnabled, bubble: recordingCamera.bubble
    )
  }

  var currentGuideGeometry: GuideOverlayGeometry? {
    guard let layout = currentLayout else { return nil }
    return try? GuideOverlayGeometry.compute(
      layout: layout,
      display: selectedDisplay,
      toolbarSize: CGSize(width: 264, height: 348),
      sizeOption: guideSizeOption,
      preferredCenter: preferredGuideCenter,
      alignToWindow: true
    )
  }

  func refreshDisplays() {
    let screens = NSScreen.screens
    guard let primary = screens.first else { return }
    let primaryHeight = primary.frame.height
    var descriptors: [DisplayDescriptor] = []
    for (idx, screen) in screens.enumerated() {
      let idNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      let displayID = idNumber?.uint32Value ?? UInt32(idx)
      let bounds = AppKitCoordinateBridge.toTopLeft(screen.frame, primaryDisplayHeight: primaryHeight)
      let visible = AppKitCoordinateBridge.toTopLeft(screen.visibleFrame, primaryDisplayHeight: primaryHeight)
      descriptors.append(
        DisplayDescriptor(
          id: displayID,
          name: screen.localizedName,
          bounds: bounds,
          visibleBounds: visible,
          scale: screen.backingScaleFactor,
          isPrimary: idx == 0
        )
      )
    }
    self.displays = descriptors
    if !descriptors.contains(where: { $0.id == selectedDisplayID }), let first = descriptors.first {
      selectedDisplayID = first.id
    }
    onGeometryChanged?()
  }

  func refreshLibrary() {
    let packages = ProjectPackage.listProjects(in: libraryURL)
    var loaded: [LibraryItem] = []
    for pkg in packages {
      if let manifest = try? pkg.loadManifest() {
        loaded.append(LibraryItem(package: pkg, manifest: manifest, isInterrupted: pkg.isInterruptedRecording))
      }
    }
    self.libraryItems = loaded
  }

  func chooseLibraryFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.prompt = "Select Library Folder"
    if panel.runModal() == .OK, let url = panel.url {
      libraryURL = url
      refreshLibrary()
    }
  }

  @discardableResult
  func trashProjects(_ packages: [ProjectPackage]) -> LibraryTrashResult {
    let result = ProjectPackage.trashProjects(packages, in: libraryURL)
    refreshLibrary()
    return result
  }
}
