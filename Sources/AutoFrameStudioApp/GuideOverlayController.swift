import AppKit
import AVFoundation
import FrameCore
import SwiftUI

/// Click-through AppKit view that renders the chartreuse Auto Frame outline strictly OUTSIDE
/// the captured guide rectangle so no guide pixels ever enter ScreenCaptureKit output.
private final class GuideOutlineView: NSView {
  var opening: CGRect = .zero
  var outlineWidth: CGFloat = 3
  override var isOpaque: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    NSGraphicsContext.current?.cgContext.clear(dirtyRect)
    guard !opening.isEmpty else { return }
    // Fill outside the exact capture opening. The enclosing window may have
    // been rounded or repositioned by AppKit independently of the crop.
    let ring = NSBezierPath(rect: opening.insetBy(dx: -outlineWidth, dy: -outlineWidth))
    ring.append(NSBezierPath(rect: opening))
    ring.windingRule = .evenOdd
    NSColor(calibratedRed: 0.784, green: 0.914, blue: 0.290, alpha: 0.96).setFill()
    ring.fill()
  }
}

/// Resizable synthetic diagnostic chart view for M2 framing & capture verification.
private final class DiagnosticChartNSView: NSView {
  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    TestChartRenderer.draw(
      in: ctx,
      rect: bounds,
      subtitle: "\(Int(bounds.width.rounded())) × \(Int(bounds.height.rounded())) pt"
    )
  }
}

/// Non-activating borderless HUD panel that can still accept key focus for pickers/sliders
/// without stealing application activation from the window being framed.
private final class AutoFrameHUDPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

/// Manages the click-through floating desktop guide outline, the separate interactive
/// Auto Frame HUD panel (Screens 03 & 05), and the optional diagnostic test chart window.
@MainActor
final class GuideOverlayController {
  private let state: StudioState
  private var outlineWindow: NSWindow?
  private var hudPanel: NSPanel?
  private var hudDisplayID: UInt32?
  private var chartWindow: NSWindow?
  nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
  var onRecordRequested: (() -> Void)?

  init(state: StudioState) {
    self.state = state
    self.state.onGeometryChanged = { [weak self] in
      self?.updateGuideWindows()
    }
    self.screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.state.refreshDisplays()
        self?.updateGuideWindows()
      }
    }
  }

  deinit {
    if let obs = screenObserver {
      NotificationCenter.default.removeObserver(obs)
    }
  }

  private weak var setupWindow: NSWindow?
  var chartWindowID: CGWindowID? {
    guard let chartWindow, chartWindow.isVisible, chartWindow.windowNumber > 0 else { return nil }
    return CGWindowID(chartWindow.windowNumber)
  }

  private func findMainWindow(visibleOnly: Bool) -> NSWindow? {
    NSApp.windows.first { window in
      (!visibleOnly || window.isVisible)
        && window.canBecomeMain
        && window !== chartWindow
        && window !== outlineWindow
        && !(window is NSPanel)
    }
  }

  /// Captures the main Studio window reference without clobbering an existing reference
  /// after the window has already been ordered out.
  func captureSetupWindowReference() {
    if setupWindow == nil {
      setupWindow = findMainWindow(visibleOnly: true) ?? findMainWindow(visibleOnly: false)
    }
  }

  func prepareForRecording(hideSetupWindow: Bool = true) {
    state.setAdjustingScreenFraction(false)
    captureSetupWindowReference()
    guard state.captureMode == .autoFrame else {
      if hideSetupWindow { hideSetup() }
      return
    }
    if !state.isDesktopGuideVisible { showGuide() }
    hudPanel?.orderOut(nil)
  }

  func hideSetup() {
    captureSetupWindowReference()
    setupWindow?.orderOut(nil)
  }

  /// Brings the main Studio window back to the front and activates the app so errors,
  /// cancelled recordings, and the post-recording editor are never stranded behind other apps.
  func restoreSetupWindow() {
    let window = setupWindow ?? findMainWindow(visibleOnly: false)
    setupWindow = nil
    guard let window else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
  }

  func showGuide() {
    state.refreshDisplays()
    guard state.currentGuideGeometry != nil else {
      state.statusMessage = "There isn’t enough space on this display for the recording frame."
      return
    }
    if !state.isDesktopGuideVisible {
      state.isDesktopGuideVisible = true
      hideSetup()
    }
    ensureOutlineWindow()
    ensureHUDPanel()
    updateGuideWindows()
    outlineWindow?.orderFrontRegardless()
    hudPanel?.orderFrontRegardless()
  }

  func frontGuideWindows() {
    guard state.isDesktopGuideVisible else { return }
    outlineWindow?.orderFrontRegardless()
    if state.currentScreen == .setup {
      hudPanel?.orderFrontRegardless()
    }
  }

  /// Restores the Auto Frame desktop guide HUD after cancelling during countdown/startup
  /// without discarding the user's picked display grant.
  func restoreAutoFrameGuideAfterCancel() {
    guard state.captureMode == .autoFrame else {
      restoreSetupWindow()
      return
    }
    if state.isDesktopGuideVisible {
      ensureOutlineWindow()
      ensureHUDPanel()
      updateGuideWindows()
      outlineWindow?.orderFrontRegardless()
      hudPanel?.orderFrontRegardless()
    } else {
      restoreSetupWindow()
    }
  }

  func hideGuide(releasePickedSelection: Bool = false) {
    state.setAdjustingScreenFraction(false)
    if releasePickedSelection, state.currentScreen == .setup, state.preview.shared != nil {
      state.preview.releaseSelection()
      state.screenRefresh += 1
    }
    state.setAdjustingScreenFraction(false)
    state.isDesktopGuideVisible = false
    hudDisplayID = nil
    outlineWindow?.orderOut(nil)
    hudPanel?.orderOut(nil)
    restoreSetupWindow()
  }

  func toggleGuide() {
    if state.isDesktopGuideVisible {
      hideGuide(releasePickedSelection: true)
    } else {
      showGuide()
    }
  }

  func showTestChart(fittedToGuide: Bool = true) {
    state.isTestChartVisible = true
    if chartWindow == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 200, y: 200, width: 810, height: 864),
        styleMask: [.titled, .closable, .resizable, .miniaturizable],
        backing: .buffered,
        defer: false
      )
      w.title = "Auto Frame Test Chart"
      w.isReleasedWhenClosed = false
      w.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1)
      w.contentView = DiagnosticChartNSView(frame: NSRect(x: 0, y: 0, width: 810, height: 864))
      chartWindow = w
    }
    if fittedToGuide, let geom = state.currentGuideGeometry, let primaryHeight = NSScreen.screens.first?.frame.height {
      let appKitGuide = AppKitCoordinateBridge.toAppKit(geom.guide, primaryDisplayHeight: primaryHeight)
      chartWindow?.setContentSize(appKitGuide.size)
      if let frameRect = chartWindow?.frameRect(forContentRect: appKitGuide) {
        chartWindow?.setFrame(frameRect, display: true)
      }
    }
    chartWindow?.makeKeyAndOrderFront(nil)
  }

  func hideTestChart() {
    state.isTestChartVisible = false
    chartWindow?.orderOut(nil)
  }

  func updateGuideWindows() {
    guard state.currentScreen == .setup, state.isDesktopGuideVisible,
      let geom = state.currentGuideGeometry,
      let primaryHeight = NSScreen.screens.first?.frame.height
    else { return }

    let outlineAppKit = AppKitCoordinateBridge.toAppKit(geom.outlineFrame, primaryDisplayHeight: primaryHeight)
    // Only round the transparent window, never the capture opening.
    outlineWindow?.setFrame(outlineAppKit.integral, display: true, animate: false)
    if let window = outlineWindow, let view = window.contentView as? GuideOutlineView {
      let guide = AppKitCoordinateBridge.toAppKit(geom.guide, primaryDisplayHeight: primaryHeight)
      view.opening = view.convert(window.convertFromScreen(guide), from: nil)
      view.outlineWidth = geom.outlineWidth
      view.needsDisplay = true
    }

    // Never move the HUD panel while the user is dragging the slider inside it,
    // and keep it steady on release whenever it stays clear of the updated guide outline.
    if !state.isAdjustingScreenFraction, let panel = hudPanel {
      let currentTopLeft: CGRect? = panel.isVisible
        ? AppKitCoordinateBridge.toTopLeft(panel.frame, primaryDisplayHeight: primaryHeight)
        : nil
      let sameDisplay = (hudDisplayID == geom.display.id)
      var resolvedTopLeft = geom.resolvedToolbarFrame(
        current: currentTopLeft,
        sameDisplay: sameDisplay,
        isAdjusting: false
      )
      let desiredHeight: CGFloat
      if let fittingHeight = panel.contentView?.fittingSize.height, fittingHeight.isFinite {
        desiredHeight = max(geom.toolbar.height, ceil(fittingHeight))
      } else {
        desiredHeight = geom.toolbar.height
      }
      resolvedTopLeft.size = CGSize(width: 244, height: desiredHeight)
      var hudAppKit = AppKitCoordinateBridge.toAppKit(resolvedTopLeft, primaryDisplayHeight: primaryHeight)
      let visibleAppKit = AppKitCoordinateBridge.toAppKit(geom.display.visibleBounds, primaryDisplayHeight: primaryHeight)
      hudAppKit.origin.y = max(visibleAppKit.minY + 8, hudAppKit.origin.y)
      if panel.frame != hudAppKit {
        panel.setFrame(hudAppKit, display: true, animate: false)
      }
      hudDisplayID = geom.display.id
    }
    if let hudNumber = hudPanel?.windowNumber, hudNumber > 0 {
      outlineWindow?.order(.below, relativeTo: hudNumber)
    }
    if chartWindow?.isVisible == true && state.currentScreen == .setup {
      let rect = AppKitCoordinateBridge.toAppKit(geom.guide, primaryDisplayHeight: primaryHeight)
      if let frame = chartWindow?.frameRect(forContentRect: rect) { chartWindow?.setFrame(frame, display: true, animate: false) }
    }
  }

  private func ensureOutlineWindow() {
    guard outlineWindow == nil else { return }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 816, height: 870),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.sharingType = .none // Exclude the outline from screen capture.
    window.contentView = GuideOutlineView(frame: window.contentLayoutRect)
    self.outlineWindow = window
  }

  private func ensureHUDPanel() {
    guard hudPanel == nil else { return }
    let panel = AutoFrameHUDPanel(
      contentRect: NSRect(x: 0, y: 0, width: 244, height: 348),
      styleMask: [.nonactivatingPanel, .borderless],
      backing: .buffered,
      defer: false
    )
    panel.becomesKeyOnlyIfNeeded = true
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.sharingType = .none // Exclude floating HUD from screen capture.
    let host = NSHostingView(
      rootView: GuideHUDView(
        state: state,
        onBack: { [weak self] in self?.hideGuide(releasePickedSelection: true) },
        onRecord: { [weak self] in
          self?.onRecordRequested?()
        }
      )
    )
    host.sizingOptions = []
    panel.contentView = host
    self.hudPanel = panel
  }
}

private struct GuideHUDView: View {
  @Bindable var state: StudioState
  let onBack: () -> Void
  let onRecord: () -> Void
  @State private var dragOrigin: CGPoint?

  private var moveFrame: some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .onChanged { event in
        if dragOrigin == nil, let guide = state.currentGuideGeometry?.guide {
          dragOrigin = CGPoint(x: guide.midX, y: guide.midY)
          state.setAdjustingScreenFraction(true)
        }
        guard let origin = dragOrigin else { return }
        state.preferredGuideCenter = CGPoint(x: origin.x + event.translation.width,
                                             y: origin.y + event.translation.height)
      }
      .onEnded { _ in
        if let guide = state.currentGuideGeometry?.guide {
          state.preferredGuideCenter = CGPoint(x: guide.midX, y: guide.midY)
        }
        dragOrigin = nil
        state.setAdjustingScreenFraction(false)
      }
  }

  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Label("Move frame", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
          .font(.headline)
          .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
          .contentShape(Rectangle())
          .gesture(moveFrame)
          .help("Drag to move the green frame")
        Button {
          state.guideSizeOption = .centered
          state.preferredGuideCenter = nil
        } label: {
          Image(systemName: "scope").frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Center frame").accessibilityLabel("Center frame")
        Button(action: onBack) { Image(systemName: "xmark") }
          .buttonStyle(.plain).help("Back to setup")
      }
      Group {
        if (state.cameraEnabled && state.cameraAccess != .authorized) ||
           (state.microphoneEnabled && state.micAccess != .authorized) {
          VStack(spacing: 6) {
            Text(state.cameraEnabled && state.cameraAccess != .authorized
                 ? "Camera access needed" : "Microphone access needed")
              .font(.caption)
            Button("Back to setup", action: onBack)
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          }
        } else if state.preview.screen.denied || state.preview.screen.error != nil {
          VStack(spacing: 6) {
            if let message = state.statusMessage {
              Text(message).font(.caption).lineLimit(3).multilineTextAlignment(.center)
            }
            Button("Choose display", action: state.chooseSource)
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          }.frame(maxWidth: .infinity)
        } else {
          CompositionPreview(state: state, compact: true)
        }
      }
        .padding(5)
        .frame(height: 108)
        .background(AppTheme.windowBackground, in: RoundedRectangle(cornerRadius: 8))
      HStack(spacing: 4) {
        hudOrientation(.vertical, "9:16", "rectangle.portrait")
        hudOrientation(.horizontal, "16:9", "rectangle")
      }
      .padding(3)
      .background(AppTheme.windowBackground, in: RoundedRectangle(cornerRadius: 8))
      HStack {
        Text("Frame size")
        Spacer()
        Picker("Frame size", selection: $state.guideSizeOption) {
          ForEach(GuideSizeOption.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .labelsHidden().controlSize(.small).frame(width: 122)
      }
      if state.cameraEnabled {
        HStack(spacing: 8) {
          Slider(
            value: $state.screenFraction,
            in: 0.25...0.85,
            onEditingChanged: { editing in
              state.setAdjustingScreenFraction(editing)
            }
          )
          .accessibilityLabel("Screen share")
          Text("\(Int((state.screenFraction * 100).rounded()))%")
            .monospacedDigit()
            .frame(width: 34, alignment: .trailing)
        }
      }
      HStack {
        Text("Zoom on click")
        Spacer()
        Toggle("Zoom on click", isOn: $state.zoomOnClick).toggleStyle(StudioSwitch(label: false)).controlSize(.small)
      }
      if let message = state.statusMessage, !(state.preview.screen.denied || state.preview.screen.error != nil) {
        Text(message)
          .font(.caption)
          .foregroundStyle(AppTheme.warning)
          .lineLimit(3)
          .multilineTextAlignment(.center)
      }
      Button(action: onRecord) {
        Label("Record", systemImage: "record.circle.fill").frame(maxWidth: .infinity)
      }
      .buttonStyle(AccentButtonStyle(compact: true))
      .disabled(!state.readyToRecord)
      .opacity(state.readyToRecord ? 1 : 0.5)
    }
    .padding(14)
    .frame(width: 244)
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(AppTheme.textPrimary)
    .tint(AppTheme.accent)
    .preferredColorScheme(.dark)
    .background(AppTheme.sidebarBackground, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.border))
    .onDisappear { state.setAdjustingScreenFraction(false) }
  }

  private func hudOrientation(_ value: Orientation, _ label: String, _ icon: String) -> some View {
    let selected = state.orientation == value
    return Button {
      state.orientation = value
    } label: {
      Label(label, systemImage: icon)
        .frame(maxWidth: .infinity, minHeight: 24)
        .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
        .background(selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
