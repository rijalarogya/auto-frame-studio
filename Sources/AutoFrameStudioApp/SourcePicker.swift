import AppKit
import FrameCore
import FrameEngine
@preconcurrency import ScreenCaptureKit

@MainActor
final class SourcePicker: NSObject, SCContentSharingPickerObserver {
  private weak var owner: StudioState?
  private var mode: CaptureMode?
  var isPresenting: Bool { mode != nil }

  func present(for state: StudioState) {
    guard mode == nil else { return }
    if #unavailable(macOS 15.2), state.captureMode == .window || state.displays.count > 1 {
      state.statusMessage = "Use macOS 15.2 or later for this picker, or allow screen recording in System Settings."
      return
    }
    owner = state
    mode = state.captureMode
    let picker = SCContentSharingPicker.shared
    var config = SCContentSharingPickerConfiguration()
    config.allowedPickerModes = state.captureMode == .window ? [.singleWindow] : [.singleDisplay]
    config.allowsChangingSelectedContent = false
    if let bundle = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [bundle] }
    picker.defaultConfiguration = config
    picker.add(self)
    picker.isActive = true
    picker.present(using: state.captureMode == .window ? .window : .display)
  }

  private func finish(_ filter: SCContentFilter?, message: String? = nil) {
    let picker = SCContentSharingPicker.shared
    picker.remove(self)
    if filter == nil && owner?.preview.shared == nil { picker.isActive = false }
    defer { mode = nil }
    guard let state = owner, state.currentScreen == .setup, state.captureMode == mode else { return }
    state.statusMessage = message
    guard let filter else { return }
    state.refreshDisplays()
    let target: SharedTarget
    if mode == .window {
      guard #available(macOS 15.2, *), filter.style == .window, let window = filter.includedWindows.first,
            let app = window.owningApplication, app.processID != ProcessInfo.processInfo.processIdentifier else {
        if state.preview.shared == nil { picker.isActive = false }
        state.statusMessage = "Choose a single window from another app."
        return
      }
      guard !window.frame.isEmpty else {
        if state.preview.shared == nil { picker.isActive = false }
        state.statusMessage = "Choose a visible window from another app."
        return
      }
      let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let label = title.isEmpty || title == app.applicationName ? app.applicationName : app.applicationName + " — " + title
      state.selectedWindow = WindowChoice(id: window.windowID, pid: app.processID, name: label, frame: window.frame)
      if let containing = RecordingPresentationPlan.display(containing: window.frame, in: state.displays) {
        state.selectedDisplayID = containing.id
      }
      target = .window(window.windowID, app.processID)
    } else {
      let display: DisplayDescriptor?
      if #available(macOS 15.2, *), let id = filter.includedDisplays.first?.displayID {
        display = state.displays.first { $0.id == id }
      } else {
        display = state.displays.count == 1 ? state.displays.first : nil
      }
      guard filter.style == .display, let display else {
        if state.preview.shared == nil { picker.isActive = false }
        state.statusMessage = "Choose one connected display."
        return
      }
      state.selectedDisplayID = display.id
      target = .display(display.id)
    }
    state.preview.releaseSelection()
    state.preview.shared = SharedCapture(target: target, filter: filter, recorder: state.preview.recorder)
    if mode == .autoFrame && !state.isDesktopGuideVisible {
      state.openGuide?()
    } else if mode != .autoFrame {
      NSApp.activate(ignoringOtherApps: true)
    }
    state.screenRefresh += 1
  }

  nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
    Task { @MainActor in self.finish(nil) }
  }

  nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
    Task { @MainActor in self.finish(filter) }
  }

  nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
    Task { @MainActor in self.finish(nil, message: error.localizedDescription) }
  }
}
