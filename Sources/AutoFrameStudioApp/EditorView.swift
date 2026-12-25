import AppKit
import AVKit
import CoreMedia
import FrameCore
import FrameEngine
import SwiftUI
import UniformTypeIdentifiers

enum EditorInspectorTab: String, CaseIterable {
  case camera = "Camera"
  case composition = "Composition"
  case zoom = "Zoom"
  case subtitles = "Subtitles"
  case audio = "Audio"

  var icon: String {
    switch self {
    case .camera: "video"
    case .composition: "aspectratio"
    case .zoom: "magnifyingglass"
    case .subtitles: "captions.bubble"
    case .audio: "waveform"
    }
  }
}

private struct EditorDocumentState: Equatable, Sendable {
  var timeline: EditTimeline
  var zooms: [ZoomSegment]
  var zoomsEnabled: Bool
  var subtitles: SubtitleTrack
  var cameraTransform: CameraTransform
  var cameraOverrides: CameraOverrideTrack
  var composition: CompositionSettings
  var audioMix: AudioMixSettings
  var aspectPolicy: AspectOverridePolicy
}

/// Screens 07–13: Non-destructive timeline editor, live composited AVPlayer preview,
/// Layout/Camera, Click Zoom, Local Subtitles/SRT, Audio Mix, and Export modal (Screens 14–16).
struct EditorView: View {
  let package: ProjectPackage
  let onBackToLibrary: () -> Void

  @State private var manifest: ProjectManifest?
  @State private var history: UndoHistory<EditorDocumentState>?
  @State private var selectedTab: EditorInspectorTab = .camera
  @State private var hoveredTab: EditorInspectorTab?
  @State private var selectedLayer = MediaLayer.screen
  @State private var cameraScopeIsSegment: Bool = false
  @State private var previewZoomedPosition: Bool = false
  @State private var selectedCameraOverlay: Bool = false
  @State private var liveDragBubble: CameraBubble?
  @State private var cameraSourceFrame: CGImage?
  @State private var screenNaturalSize: CGSize = CGSize(width: 1920, height: 1080)
  @State private var cameraNaturalSize: CGSize = CGSize(width: 1280, height: 720)
  @State private var cameraFrameTask: Task<Void, Never>?
  @State private var previewZoom: (@Sendable (Double) -> ZoomFrameState)?
  @State private var captionPages = SubtitleTrack()
  @State private var selectedZoomID: UUID?
  private enum TimelineTarget: Equatable { case clip, zoom(UUID), cue(UUID) }
  @State private var deleteTarget: TimelineTarget?
  @State private var timelineKeys = TimelineKeyView()
  @State private var captionDrag = CaptionDrag()
  @State private var playheadSeconds: Double = 0
  @State private var isPlaying: Bool = false
  @State private var player = AVPlayer()
  @State private var originalVideoComposition: AVVideoComposition?
  @State private var cameraRefresh: Task<Void, Never>?
  @State private var pendingVisualRefresh: Bool = false
  @State private var previewTask: Task<Void, Never>?
  @State private var editorError: String?
  @State private var timeObserver: Any?

  // Subtitles UI state.
  @State private var subtitleSubTab: Int = 0 // 0 = Transcript, 1 = Style
  @State private var transcriptionStatus: String = ""
  @State private var isTranscribing: Bool = false
  @State private var needsSpeechModelDownload: Bool = false
  @State private var removeFillerWords: Bool = true
  @State private var sliderDragActive: Bool = false
  @State private var sliderUndoCommitted: Bool = false

  // Export & background auto-export state.
  @State private var showingExportSheet: Bool = false
  @State private var exportRequest = ExportRequest()
  @State private var exportStage: ExportModalStage = .settings
  @State private var exportFileName: String = ""
  @State private var burnInSubtitles: Bool = true
  @State private var saveSeparateSRT: Bool = false
  @State private var exportTask: Task<Void, Never>?
  @State private var backgroundAutoExportStatus: String?

  @State private var cinema = false
  @State private var enteredFullScreen = false
  @State private var playbackWindow: NSWindow?

  private func toggleCinema() {
    if cinema {
      if enteredFullScreen, playbackWindow?.styleMask.contains(.fullScreen) == true {
        playbackWindow?.toggleFullScreen(nil)
      }
      cinema = false
      enteredFullScreen = false
    } else if let window = NSApp.keyWindow ?? NSApp.mainWindow {
      selectedCameraOverlay = false
      playbackWindow = window
      enteredFullScreen = !window.styleMask.contains(.fullScreen)
      cinema = true
      if enteredFullScreen { window.toggleFullScreen(nil) }
    }
  }

  private func isAutoFrameTake(_ manifest: ProjectManifest) -> Bool {
    manifest.capture.resolvedCaptureMode == .autoFrame
  }

  private func visibleInspectorTabs(for manifest: ProjectManifest) -> [EditorInspectorTab] {
    if isAutoFrameTake(manifest) {
      return EditorInspectorTab.allCases.filter { $0 != .composition }
    }
    return EditorInspectorTab.allCases
  }

  private func hasLegacyAutoFrameOverrides(manifest: ProjectManifest, doc: EditorDocumentState) -> Bool {
    guard isAutoFrameTake(manifest) else { return false }
    return !doc.composition.isIdentity
      || doc.cameraTransform.bubble != nil
      || doc.cameraTransform.restingLayout == .floating
      || doc.cameraOverrides.overrides.contains {
        $0.transform.bubble != nil || $0.transform.restingLayout == .floating
      }
  }

  private let exportEngine = ExportEngine()

  var body: some View {
    VStack(spacing: 0) {
      if !cinema {
        topBar
        Divider().overlay(AppTheme.border)
      }

      if let manifest, let doc = history?.current {
        HStack(spacing: 0) {
          if !cinema {
            leftRail(manifest: manifest)
            Divider().overlay(AppTheme.border)
          }
          VStack(spacing: 0) {
            previewArea(manifest: manifest, doc: doc)
            if !cinema {
              Divider().overlay(AppTheme.border)
              timelineArea(doc: doc)
            }
          }
          if !cinema {
            Divider().overlay(AppTheme.border)
            inspectorArea(manifest: manifest, doc: doc)
          }
        }
      } else {
        ProgressView("Loading project…")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(AppTheme.windowBackground)
    .onAppear { loadProject() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
      if let window = note.object as? NSWindow, window === playbackWindow {
        cinema = false
        enteredFullScreen = false
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
      guard isPlaying, previewTask == nil, let item = note.object as? AVPlayerItem, item === player.currentItem else { return }
      isPlaying = false
      seek(to: 0)
    }
    .alert("Project issue", isPresented: Binding(get: { editorError != nil }, set: { if !$0 { editorError = nil } })) {
      Button("OK") { if manifest == nil { onBackToLibrary() } }
    } message: { Text(editorError ?? "") }
    .onDisappear {
      previewTask?.cancel()
      cameraRefresh?.cancel()
      pendingVisualRefresh = false
      cameraFrameTask?.cancel()
      exportTask?.cancel()
      player.pause()
      if let obs = timeObserver {
        player.removeTimeObserver(obs)
        timeObserver = nil
      }
    }
    .sheet(isPresented: $showingExportSheet) {
      if let manifest {
        ExportSheetView(
          manifest: manifest,
          request: $exportRequest,
          stage: $exportStage,
          fileName: $exportFileName,
          burnInSubtitles: $burnInSubtitles,
          saveSeparateSRT: $saveSeparateSRT,
          onStartExport: { startExport(forceRender: false) },
          onCancelExport: {
            exportTask?.cancel()
            exportStage = .settings
          },
          onClose: {
            exportTask?.cancel()
            showingExportSheet = false
          },
          onBackToLibrary: {
            exportTask?.cancel()
            showingExportSheet = false
            onBackToLibrary()
          }
        )
      }
    }
  }

  // MARK: - Top Bar

  private var topBar: some View {
    HStack(spacing: 12) {
      Button(action: onBackToLibrary) {
        Label("Recordings", systemImage: "chevron.left")
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))

      if let title = manifest?.title {
        Text(title).lineLimit(1).truncationMode(.middle)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
      }

      Spacer()

      if let bgStatus = backgroundAutoExportStatus {
        Text(bgStatus)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(AppTheme.accent)
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(Capsule().fill(AppTheme.accentMuted))
      }

      HStack(spacing: 6) {
        Button {
          performUndo()
        } label: {
          Image(systemName: "arrow.uturn.backward")
            .frame(minWidth: 18, minHeight: 16)
        }
        .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        .disabled(!(history?.canUndo ?? false))
        .keyboardShortcut("z", modifiers: .command)
        .help("Undo")
        .accessibilityLabel("Undo")

        Button {
          performRedo()
        } label: {
          Image(systemName: "arrow.uturn.forward")
            .frame(minWidth: 18, minHeight: 16)
        }
        .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        .disabled(!(history?.canRedo ?? false))
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .help("Redo")
        .accessibilityLabel("Redo")
      }

      Button {
        exportStage = .settings
        showingExportSheet = true
      } label: {
        Label("Export", systemImage: "square.and.arrow.up")
      }
      .buttonStyle(AccentButtonStyle(compact: true))
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(AppTheme.sidebarBackground)
  }

  // MARK: - Left Rail

  private func leftRail(manifest: ProjectManifest) -> some View {
    VStack(spacing: 8) {
      ForEach(visibleInspectorTabs(for: manifest), id: \.self) { tab in
        let selected = selectedTab == tab
        let hovered = hoveredTab == tab
        Button {
          selectedTab = tab
        } label: {
          VStack(spacing: 5) {
            Image(systemName: tab.icon)
              .font(.system(size: 16))
            Text(tab.rawValue)
              .font(.system(size: 10, weight: .medium))
              .lineLimit(1)
              .minimumScaleFactor(0.9)
          }
          .foregroundStyle(selected ? AppTheme.accent : (hovered ? AppTheme.textPrimary : AppTheme.textSecondary))
          .frame(width: 72, height: 54)
          .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(selected ? AppTheme.accentMuted : (hovered ? AppTheme.surface : Color.clear))
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(StudioRectButtonStyle(cornerRadius: 10, pressedFill: Color.white.opacity(0.10)))
        .contentShape(Rectangle())
        .onHover { isHovering in
          hoveredTab = isHovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(tab.rawValue)
      }
      Spacer()
    }
    .padding(.vertical, 14)
    .padding(.horizontal, 8)
    .background(AppTheme.sidebarBackground)
  }

  // MARK: - Center Preview

  private func previewArea(manifest: ProjectManifest, doc: EditorDocumentState) -> some View {
    let effectiveCanvas = doc.composition.effectiveCanvasSize(original: manifest.capture.canvasSize)
    let activeClip = activeCameraClip(in: doc)
    let activeCameraHidden = activeClip?.hidden == true
    let resolvedCam = doc.cameraOverrides.resolvedTransform(
      atOutputTime: playheadSeconds,
      timeline: doc.timeline,
      global: doc.cameraTransform
    )
    let screenHidden = doc.timeline.layers.clips(.screen, in: doc.timeline).clip(at: playheadSeconds)?.hidden == true
    let zoom = doc.zoomsEnabled ? (previewZoom?(playheadSeconds) ?? .resting) : .resting
    let effectiveZoomedLayout = resolvedCam.zoomCoordination.resolvedZoomedLayout(resting: resolvedCam.resolvedRestingLayout)
    let editingCustomZoomTarget = doc.zoomsEnabled
      && resolvedCam.resolvedRestingLayout == .floating
      && effectiveZoomedLayout == .floating
      && resolvedCam.zoomCoordination.mode == .customZoomed
      && (previewZoomedPosition || zoom.progress >= 0.5)

    let overlayInfo: (bubble: CameraBubble, canvasRect: CGRect?)? = {
      guard !cinema, manifest.capture.cameraEnabled, !activeCameraHidden else { return nil }
      if doc.composition.isBalancedV2 {
        let stage = StageLayoutSolver.solve(
          canvasSize: effectiveCanvas,
          stageRect: doc.composition.stageRect(in: effectiveCanvas),
          screenSourceSize: screenNaturalSize,
          cameraSourceSize: cameraNaturalSize,
          camera: resolvedCam,
          cameraEnabled: true,
          screenHidden: screenHidden,
          composition: doc.composition,
          zoomState: zoom,
          zoomsEnabled: doc.zoomsEnabled,
          previewZoomTarget: previewZoomedPosition && editingCustomZoomTarget
        )
        guard stage.isInteractiveFloatingTarget else { return nil }
        if let dragged = liveDragBubble {
          return (dragged, nil)
        }
        let baseBubble = resolvedCam.bubble ?? resolvedCam.savedFloatingBubble ?? CameraBubble()
        let activeBubble: CameraBubble
        if effectiveZoomedLayout == .floating {
          let p: CGFloat = !doc.zoomsEnabled ? 0 : (previewZoomedPosition && editingCustomZoomTarget ? 1 : zoom.progress)
          activeBubble = CameraPlacementGeometry.coordinatedBubble(
            resting: baseBubble,
            coordination: resolvedCam.zoomCoordination,
            zoomProgress: p,
            zoomFocus: zoom.focusPoint,
            overlayStyle: resolvedCam.overlayStyle,
            sourceCrop: resolvedCam.sourceCrop,
            cameraSourceSize: cameraNaturalSize,
            in: effectiveCanvas
          ).bubble
        } else {
          activeBubble = baseBubble
        }
        return (activeBubble, stage.cameraRect)
      } else {
        guard let bubble = liveDragBubble ?? CameraPlacementGeometry.visibleOverlay(
          camera: resolvedCam,
          zoom: zoom,
          screenHidden: screenHidden,
          previewZoomTarget: previewZoomedPosition && editingCustomZoomTarget,
          cameraSourceSize: cameraNaturalSize,
          in: effectiveCanvas
        )?.bubble else { return nil }
        return (bubble, nil)
      }
    }()

    return VStack(spacing: 12) {
      GeometryReader { geo in
        let videoRect = CameraPlacementGeometry.fittedVideoRect(canvasSize: effectiveCanvas, in: geo.size)
        ZStack(alignment: .topLeading) {
          Color.clear
            .contentShape(Rectangle())
            .onTapGesture { selectedCameraOverlay = false }

          if videoRect.width > 1, videoRect.height > 1 {
            AVPlayerViewRepresentable(player: player)
              .overlay {
                if let frame = LocalTranscriber.overlayFrame(from: captionPages, at: playheadSeconds) {
                  LiveCaption(frame: frame, canvas: effectiveCanvas, drag: captionDrag)
                    .allowsHitTesting(false)
                }
              }
              .frame(width: videoRect.width, height: videoRect.height)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
              .position(x: videoRect.midX, y: videoRect.midY)
          }

          if let overlay = overlayInfo {
            CameraEditorOverlay(
              canvasSize: effectiveCanvas,
              bubble: overlay.bubble,
              overlayStyle: resolvedCam.overlayStyle,
              sourceCrop: resolvedCam.sourceCrop,
              cameraSourceSize: cameraNaturalSize,
              explicitCanvasRect: overlay.canvasRect,
              isSelected: selectedCameraOverlay,
              isCustomZoomPreview: previewZoomedPosition && editingCustomZoomTarget,
              onSelect: {
                if isPlaying { togglePlayback() }
                selectedCameraOverlay = true
              },
              onDeselect: {
                selectedCameraOverlay = false
              },
              onDragChanged: { nextBubble in
                liveDragBubble = nextBubble
                scheduleVisualRefresh()
              },
              onDragEnded: { finalBubble in
                liveDragBubble = nil
                commitBubblePlacement(finalBubble, doc: doc, editingZoomTarget: editingCustomZoomTarget)
              },
              onNudge: { delta, isRepeat in
                nudgeActiveBubble(delta: delta, isRepeat: isRepeat, doc: doc, editingZoomTarget: editingCustomZoomTarget)
              }
            )
          }
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      if cinema {
        HStack(spacing: 16) {
          Button(action: togglePlayback) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 36, height: 32)
          }.keyboardShortcut(.space, modifiers: [])
          Slider(value: Binding(get: { playheadSeconds }, set: { seek(to: $0) }),
                 in: 0...max(0.01, doc.timeline.outputDuration)).tint(AppTheme.accent)
          Text(formatTimecode(playheadSeconds)).monospacedDigit()
          Button(action: toggleCinema) {
            Label("Exit (Esc)", systemImage: "arrow.down.right.and.arrow.up.left")
              .font(.system(size: 12, weight: .medium))
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
          }.keyboardShortcut(.cancelAction).help("Exit full screen")
        }.buttonStyle(.borderless).frame(maxWidth: 760)
      } else {
        ViewThatFits(in: .horizontal) {
          transport(manifest, doc).fixedSize(horizontal: true, vertical: false)
          transport(manifest, doc).labelStyle(.iconOnly)
        }.frame(maxWidth: .infinity)
      }
    }
    .padding(cinema ? 8 : 16)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(cinema ? Color.black : Color.clear)
  }

  private func transport(_ manifest: ProjectManifest, _ doc: EditorDocumentState) -> some View {
    let timeline = doc.timeline
    let linked = timeline.layers.linked
    let clips = timeline.layers.clips(selectedLayer, in: timeline)
    let clip = clips.clip(at: playheadSeconds)
    let audio = selectedLayer == .camera ? manifest.tracks.microphoneRelativePath != nil :
      manifest.tracks.systemAudioRelativePath != nil || (!manifest.capture.cameraEnabled && manifest.tracks.microphoneRelativePath != nil)
    return HStack(spacing: 10) {
      Button(action: togglePlayback) {
        Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 16, height: 16)
      }.help("Play or pause")
      Button(action: toggleCinema) {
        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 16, height: 16)
      }.help("Full-screen preview").keyboardShortcut("f", modifiers: [.command, .shift])
      Text("\(formatTimecode(playheadSeconds)) / \(formatTimecode(timeline.outputDuration))")
        .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(AppTheme.textSecondary)
      Spacer(minLength: 2)
      if manifest.capture.cameraEnabled {
        Button { updateDoc { $0.timeline.layers.linked.toggle() } } label: {
          Label(linked ? "Linked" : "Unlinked", systemImage: linked ? "link" : "link.badge.plus")
            .foregroundStyle(linked ? AppTheme.accent : AppTheme.textPrimary)
        }
        .help(linked ? "Unlink to edit the selected layer independently" : "Link cuts across screen, camera and audio")
        .keyboardShortcut("l", modifiers: .command)
      }
      if let clip {
        Button { splitAtPlayhead() } label: { Label("Split", systemImage: "scissors") }
          .help("Split at playhead")
          .keyboardShortcut("b", modifiers: .command)
          .disabled(playheadSeconds < clip.start + 0.05 || playheadSeconds > clip.end - 0.05)
        if audio {
          Button { updateDoc { $0.timeline.layers.toggleMute(clip) } } label: {
            Image(systemName: clip.audioSilent ? "speaker.slash.fill" : "speaker.wave.2")
              .frame(minWidth: 18, minHeight: 16)
          }
          .help((clip.audioSilent ? "Unmute " : "Mute ") + (manifest.capture.cameraEnabled ? selectedLayer.pairedAudio : "clip audio"))
        }
        if linked {
          Button { removeRange(clip.start, clip.end) } label: { Label("Delete", systemImage: "trash") }
            .disabled(clips.count == 1)
            .help("Delete this interval from all layers (Delete)")
          Menu {
            Button("Trim start to playhead") { removeRange(clip.start, playheadSeconds) }
              .disabled(playheadSeconds - clip.start < 0.05 || clip.end - playheadSeconds < 0.05)
            Button("Trim end to playhead") { removeRange(playheadSeconds, clip.end) }
              .disabled(playheadSeconds - clip.start < 0.05 || clip.end - playheadSeconds < 0.05)
          } label: {
            Image(systemName: "ellipsis")
              .frame(width: 24, height: 16)
              .contentShape(Rectangle())
          }
            .menuIndicator(.hidden).fixedSize().contentShape(Rectangle()).help("Trim linked clips")
        } else {
          Button {
            updateDoc { $0.timeline.layers.toggleLift(clip, in: timeline) }
          } label: { Label(clip.hidden ? "Restore" : "Hide", systemImage: clip.hidden ? "eye" : "eye.slash") }
            .disabled(!timeline.layers.canLift(clip, in: timeline))
            .help("Hide or restore this layer and its audio without moving other clips")
          Menu {
            Button("Trim start to playhead") { trimLayer(clip, start: true) }
            Button("Trim end to playhead") { trimLayer(clip, start: false) }
          } label: {
            Image(systemName: "ellipsis")
              .frame(width: 24, height: 16)
              .contentShape(Rectangle())
          }
          .menuIndicator(.hidden).fixedSize().contentShape(Rectangle()).help("Trim " + selectedLayer.rawValue)
          .disabled(clip.hidden || !timeline.layers.canLift(clip, in: timeline) ||
            playheadSeconds - clip.start < 0.05 || clip.end - playheadSeconds < 0.05)
        }
      }
    }
    .buttonStyle(StudioSecondaryButtonStyle(compact: true))
    .lineLimit(1)
  }

  private func layerRow(_ layer: MediaLayer, doc: EditorDocumentState) -> some View {
    let timeline = doc.timeline
    let total = max(0.001, timeline.outputDuration)
    let clips = timeline.layers.clips(layer, in: timeline)
    let activeID = clips.clip(at: playheadSeconds)?.id
    let base = layer == .screen ? Color(red: 0.20, green: 0.38, blue: 0.50) : Color(red: 0.19, green: 0.43, blue: 0.38)
    return timelineRow(label: layer.rawValue) { width in
      ZStack(alignment: .leading) {
        Color.clear
        ForEach(clips) { clip in
          let w = max(1, width * clip.duration / total - 1)
          let active = clip.id == activeID
          let highlight = active && (selectedLayer == layer || timeline.layers.linked)
          RoundedRectangle(cornerRadius: 4)
            .fill(clip.hidden ? AppTheme.surface : base.opacity(highlight ? 1 : 0.68))
            .overlay {
              if w > 34 {
                HStack(spacing: 5) {
                  if layer == .camera, doc.cameraOverrides.override(for: clip) != nil {
                    Circle().fill(AppTheme.accent).frame(width: 5, height: 5)
                  }
                  if clip.hidden { Image(systemName: "eye.slash") }
                  if clip.audioSilent { Image(systemName: "speaker.slash") }
                  if w > 62 { Text(String(format: "%.1fs", clip.duration)) }
                }
                .foregroundStyle(.white).font(.system(size: 10, weight: .medium).monospacedDigit())
              }
            }
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(highlight ? AppTheme.accent : .clear,
              lineWidth: selectedLayer == layer ? 2 : 1))
            .frame(width: w, height: 24).offset(x: width * clip.start / total)
        }
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { value in
        selectedCameraOverlay = false
        selectedLayer = layer
        deleteTarget = .clip
        selectedZoomID = nil
        if isPlaying { togglePlayback() }
        seek(to: min(total - 0.001, max(0, value.location.x / width * total)))
      }.onEnded { _ in timelineKeys.focus() })
      .help(layer == .screen ? "Screen and system audio" : "Camera, microphone and captions")
    }
  }

  private func mappedCaptions(_ doc: EditorDocumentState) -> SubtitleTrack {
    doc.subtitles.paged().mapped(through: doc.timeline, voiceLayer: manifest?.capture.cameraEnabled == true ? .camera : .screen)
  }

  // MARK: - Bottom Multi-Track Timeline

  private func timelineArea(doc: EditorDocumentState) -> some View {
    let totalDur = max(0.1, doc.timeline.outputDuration)
    let mappedZooms = doc.timeline.mappedZoomSegments(from: doc.zooms)
    let mappedSubs = captionPages

    return VStack(alignment: .leading, spacing: 4) {
      // Scrubbing slider synced with playhead.
      HStack(spacing: 10) {
        Text(doc.timeline.layers.linked ? "Playhead" : "Editing " + selectedLayer.rawValue.lowercased())
          .foregroundStyle(doc.timeline.layers.linked ? AppTheme.textMuted : AppTheme.accent)
          .font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
          .frame(width: 64, alignment: .leading)
        Slider(
          value: Binding(
            get: { min(totalDur, max(0, playheadSeconds)) },
            set: { seek(to: $0) }
          ),
          in: 0...totalDur
        )
        .tint(AppTheme.accent)
      }

      layerRow(.screen, doc: doc)
      if manifest?.capture.cameraEnabled == true { layerRow(.camera, doc: doc) }

      if !mappedZooms.isEmpty {
        timelineRow(label: "Zoom") { width in
          ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5).fill(AppTheme.surface.opacity(0.45)).frame(height: 22)
            ForEach(Array(mappedZooms.enumerated()), id: \.offset) { _, zoom in
              let x = (zoom.startTime / totalDur) * width
              let w = max(6, (zoom.duration / totalDur) * width - 1)
              RoundedRectangle(cornerRadius: 4)
                .fill(selectedZoomID == zoom.id ? AppTheme.accent : AppTheme.accent.opacity(0.55))
                .overlay(
                  Text(String(format: "%.1f×", zoom.strength))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppTheme.accentForeground)
                )
                .frame(width: w, height: 22)
                .clipped()
                .opacity(doc.zoomsEnabled ? 1.0 : 0.38)
                .contentShape(Rectangle())
                .onTapGesture {
                  selectedCameraOverlay = false
                  deleteTarget = .zoom(zoom.id)
                  timelineKeys.focus()
                  selectedZoomID = zoom.id
                  seek(to: zoom.startTime)
                  selectedTab = .zoom
                }
                .offset(x: x)
            }
          }
        }

      }
      if !mappedSubs.cues.isEmpty {
        timelineRow(label: "Subtitles") { width in
          ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5).fill(AppTheme.surface.opacity(0.45)).frame(height: 22)
            ForEach(Array(mappedSubs.cues.enumerated()), id: \.offset) { _, cue in
              let x = (cue.startTime / totalDur) * width
              let w = max(6, (cue.duration / totalDur) * width - 1)
              RoundedRectangle(cornerRadius: 4)
                .fill(Color.white.opacity(0.18))
                .overlay(
                  Text(cue.text)
                    .font(.system(size: 9))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                )
                .frame(width: w, height: 22)
                .clipped()
                .contentShape(Rectangle())
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(
                  deleteTarget == .cue(cue.id) ? AppTheme.accent : .clear))
                .onTapGesture {
                  selectedCameraOverlay = false
                  deleteTarget = .cue(cue.id)
                  selectedZoomID = nil
                  timelineKeys.focus()
                  selectedTab = .subtitles
                  seek(to: cue.startTime)
                }
                .offset(x: x)
            }
          }
        }
      }
    }
    .overlay(alignment: .topLeading) {
      GeometryReader { geo in
        Rectangle().fill(Color.white.opacity(0.85)).frame(width: 1)
          .offset(x: 74 + (geo.size.width - 74) * min(1, playheadSeconds / totalDur))
      }
      .padding(.top, 20).allowsHitTesting(false)
    }
    .padding(.horizontal, 14).padding(.vertical, 10)
    .background(AppTheme.sidebarBackground)
    .background(TimelineResponder(view: timelineKeys, remove: deleteSelection))
  }

  private func deleteSelection() -> Bool {
    guard !cinema, !showingExportSheet, editorError == nil,
          let target = deleteTarget, let doc = history?.current else { return false }
    switch target {
    case .clip:
      guard let clip = doc.timeline.linkedDeletionTarget(layer: selectedLayer, at: playheadSeconds)
      else { return false }
      removeRange(clip.start, clip.end)
    case .zoom(let id):
      updateDoc { $0.zooms.removeAll { $0.id == id } }
      selectedZoomID = nil
    case .cue(let id):
      updateDoc { $0.subtitles.cues.removeAll { $0.id == id } }
    }
    deleteTarget = nil
    return true
  }

  private func timelineRow<Content: View>(label: String, @ViewBuilder content: @escaping (CGFloat) -> Content) -> some View {
    HStack(spacing: 10) {
      Text(label)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(AppTheme.textSecondary)
        .frame(width: 64, alignment: .leading)
      GeometryReader { geo in
        content(max(100, geo.size.width))
      }
      .frame(height: 24).clipped()
    }
  }

  // MARK: - Right Inspector

  private func inspectorArea(manifest: ProjectManifest, doc: EditorDocumentState) -> some View {
    let autoFrame = isAutoFrameTake(manifest)
    let activeTab: EditorInspectorTab = (autoFrame && selectedTab == .composition)
      ? (manifest.capture.cameraEnabled ? .camera : .zoom)
      : selectedTab

    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(activeTab.rawValue)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)

        switch activeTab {
        case .camera:
          let activeClip = activeCameraClip(in: doc)
          let activeOverride = activeClip.flatMap { doc.cameraOverrides.override(for: $0) }
          let effectiveTransform = cameraScopeIsSegment ? (activeOverride?.transform ?? doc.cameraTransform) : doc.cameraTransform
          let clips = doc.timeline.layers.clips(.camera, in: doc.timeline)
          let rangeLabel = activeClip.map { "\(formatTimecode($0.start)) – \(formatTimecode($0.end))" } ?? ""
          let effectiveCanvas = doc.composition.effectiveCanvasSize(original: manifest.capture.canvasSize)
          CameraInspectorView(
            cameraEnabled: manifest.capture.cameraEnabled,
            isAutoFrame: autoFrame,
            hasLegacyAutoFrameOverrides: hasLegacyAutoFrameOverrides(manifest: manifest, doc: doc),
            scopeIsSegment: cameraScopeIsSegment,
            hasSegmentOverride: activeOverride != nil,
            activeClipRangeLabel: rangeLabel,
            hasMultipleClips: clips.count > 1,
            canvasSize: effectiveCanvas,
            isHiddenBackground: doc.composition.background.isHidden,
            splitCameraShare: doc.composition.resolvedSplitCameraShare,
            transform: effectiveTransform,
            sourceImage: cameraSourceFrame,
            sourceSize: cameraNaturalSize,
            previewZoomedPosition: previewZoomedPosition,
            onRestoreAutoFrameLayout: {
              restoreAutoFrameLayout()
            },
            onSetScope: { isSegment in
              cameraScopeIsSegment = isSegment
              scheduleVisualRefresh()
            },
            onResetSegmentOverride: {
              guard let clip = activeClip else { return }
              updateDoc { $0.cameraOverrides.removeOverride(for: clip) }
            },
            onSelectRestingLayout: { newLayout in
              selectRestingLayout(newLayout, manifest: manifest, doc: doc)
            },
            onChangeSplitCameraShare: { share in
              updateDoc(coalesce: true) { state in
                state.composition.layoutVersion = max(state.composition.layoutVersion ?? 2, 2)
                state.composition.splitCameraShare = share
              }
            },
            onChangeTransform: { coalesce, mutate in
              updateCameraTransform(coalesce: coalesce, manifest: manifest, doc: doc, mutate)
            },
            onSliderEditing: handleSliderEditing,
            onRequestSourceFrame: { loadCameraSourceFrame(manifest: manifest, doc: doc) },
            onTogglePreviewZoomedPosition: { enabled in
              previewZoomedPosition = enabled
              scheduleVisualRefresh()
            }
          )
        case .composition:
          CompositionInspectorView(
            originalCanvasSize: manifest.capture.canvasSize,
            composition: doc.composition,
            packageURL: package.rootURL,
            onImportImage: { url in
              try CompositionRenderer.importBackgroundImage(from: url, into: package)
            },
            onChangeComposition: { coalesce, mutate in
              updateDoc(coalesce: coalesce) { mutate(&$0.composition) }
            },
            onSelectAspectPreset: { preset in
              selectAspectPreset(preset, manifest: manifest)
            },
            onSliderEditing: handleSliderEditing
          )
        case .zoom:
          zoomInspector(doc: doc)
        case .subtitles:
          subtitlesInspector(manifest: manifest, doc: doc)
        case .audio:
          audioInspector(doc: doc)
        }
      }
      .padding(18)
    }
    .frame(minWidth: 260, idealWidth: 280, maxWidth: 296)
    .background(AppTheme.sidebarBackground)
  }

  private func zoomInspector(doc: EditorDocumentState) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Toggle(
        "Apply zooms",
        isOn: Binding(
          get: { doc.zoomsEnabled },
          set: { enabled in
            if !enabled && previewZoomedPosition {
              previewZoomedPosition = false
            }
            updateDoc { $0.zoomsEnabled = enabled }
          }
        )
      )
      .toggleStyle(StudioSwitch())
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(AppTheme.textPrimary)

      if !doc.zoomsEnabled && !doc.zooms.isEmpty {
        Text("Zooms are paused. Existing zoom segments stay on your timeline.")
          .font(.system(size: 11))
          .foregroundStyle(AppTheme.textSecondary)
      }

      Button {
        let srcTime = doc.timeline.sourceTime(forOutputTime: playheadSeconds) ?? 0
        let seg = ZoomSegment(startTime: srcTime, endTime: min(doc.timeline.sourceDuration, srcTime + 1.4), strength: 1.6, focusX: 0.5, focusY: 0.5)
        updateDoc { $0.zooms.append(seg) }
        selectedZoomID = seg.id
      } label: {
        Label("Add zoom at playhead", systemImage: "plus")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))

      if doc.zooms.isEmpty {
        Text("No click zooms yet. Clicks recorded with Zoom on click enabled appear here and can be adjusted or deleted individually.")
          .font(.system(size: 12))
          .foregroundStyle(AppTheme.textSecondary)
      } else {
        ForEach(doc.zooms) { seg in
          let isSelected = selectedZoomID == seg.id
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Text("\(formatTimecode(seg.startTime)) – \(formatTimecode(seg.endTime))")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
              Spacer()
              Text(String(format: "%.1f×", seg.strength))
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(AppTheme.accent)
            }

            if isSelected {
              Slider(
                value: Binding(
                  get: { seg.strength },
                  set: { newVal in
                    updateDoc(coalesce: true) { state in
                      if let idx = state.zooms.firstIndex(where: { $0.id == seg.id }) {
                        state.zooms[idx].strength = newVal
                      }
                    }
                  }
                ),
                in: 1.1...2.6,
                onEditingChanged: handleSliderEditing
              )
              .tint(AppTheme.accent)

              HStack {
                Text("Ease")
                Slider(
                  value: Binding(get: { seg.easeDuration }, set: { value in
                    updateDoc(coalesce: true) { state in
                      if let i = state.zooms.firstIndex(where: { $0.id == seg.id }) {
                        state.zooms[i].easeDuration = value
                      }
                    }
                  }),
                  in: 0.05...max(0.06, min(1.5, seg.duration / 2)),
                  onEditingChanged: handleSliderEditing
                )
                Text(String(format: "%.2fs", seg.easeDuration)).monospacedDigit()
              }.font(.callout)

              HStack(spacing: 4) {
                zoomModePill(title: "Follow cursor", selected: seg.followPointer) {
                  if !seg.followPointer {
                    updateDoc { state in
                      if let idx = state.zooms.firstIndex(where: { $0.id == seg.id }) {
                        state.zooms[idx].followPointer = true
                      }
                    }
                  }
                }
                zoomModePill(title: "Fixed", selected: !seg.followPointer) {
                  if seg.followPointer {
                    updateDoc { state in
                      if let idx = state.zooms.firstIndex(where: { $0.id == seg.id }) {
                        state.zooms[idx].followPointer = false
                      }
                    }
                  }
                }
              }
              .padding(3)
              .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .fill(AppTheme.windowBackground.opacity(0.6))
                  .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
              )

              Button("Remove zoom", role: .destructive) {
                updateDoc { $0.zooms.removeAll { $0.id == seg.id } }
                selectedZoomID = nil
              }
              .buttonStyle(StudioSecondaryButtonStyle(compact: true))
            }
          }
          .padding(10)
          .background(
            RoundedRectangle(cornerRadius: 8)
              .fill(isSelected ? AppTheme.surfaceHover : AppTheme.surface)
              .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? AppTheme.accent : AppTheme.border, lineWidth: 1))
          )
          .contentShape(Rectangle())
          .onTapGesture { selectedZoomID = seg.id }
        }
      }
    }
  }

  private func zoomModePill(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(selected ? AppTheme.accentForeground : AppTheme.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? AppTheme.accent : Color.clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func subtitleColor(_ name: String, _ hex: String, set: @escaping (inout SubtitleStyle, String) -> Void) -> some View {
    SubtitleColorButton(name: name, hex: hex) { value in
      updateDoc { set(&$0.subtitles.style, value) }
    }
  }

  private func opacityControl(_ name: String, _ opacity: Double, set: @escaping (inout SubtitleStyle, Double) -> Void) -> some View {
    VStack(spacing: 4) {
      HStack { Text(name); Spacer(); Text(opacity, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
      Slider(value: Binding(get: { opacity }, set: { value in
        updateDoc(coalesce: true) { set(&$0.subtitles.style, value) }
      }), in: 0...1, onEditingChanged: handleSliderEditing).tint(AppTheme.accent)
    }
  }

  private func subtitlesInspector(manifest: ProjectManifest, doc: EditorDocumentState) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Picker("Mode", selection: $subtitleSubTab) {
        Text("Transcript").tag(0)
        Text("Style").tag(1)
      }
      .pickerStyle(.segmented)
      .labelsHidden()

      if subtitleSubTab == 0 {
        VStack(alignment: .leading, spacing: 8) {
          Toggle("Remove filler words", isOn: $removeFillerWords)
            .toggleStyle(StudioSwitch())
            .tint(AppTheme.accent)
            .controlSize(.small)

          Button {
            generateLocalSubtitles(manifest: manifest, allowModelDownload: false)
          } label: {
            Label(isTranscribing ? "Transcribing locally…" : "Generate local subtitles", systemImage: "waveform.badge.mic")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(AccentButtonStyle(compact: true))
          .disabled(isTranscribing)

          if needsSpeechModelDownload {
            Button {
              generateLocalSubtitles(manifest: manifest, allowModelDownload: true)
            } label: {
              Label("Download speech model & transcribe", systemImage: "arrow.down.circle")
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))
            .disabled(isTranscribing)
          }

          HStack(spacing: 8) {
            Button {
              importSRT()
            } label: {
              Text("Import SRT")
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))

            Button {
              exportSRT(doc: doc, title: manifest.title)
            } label: {
              Text("Export SRT")
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))
            .disabled(doc.subtitles.cues.isEmpty)
          }

          if !transcriptionStatus.isEmpty {
            Text(transcriptionStatus)
              .font(.system(size: 11))
              .foregroundStyle(AppTheme.textSecondary)
          }
        }

        Divider().overlay(AppTheme.border)

        Button {
          let srcT = doc.timeline.sourceTime(forOutputTime: playheadSeconds) ?? 0
          let cue = SubtitleCue(startTime: srcT, endTime: min(doc.timeline.sourceDuration, srcT + 1.5), text: "New subtitle")
          updateDoc { $0.subtitles.cues.append(cue) }
        } label: {
          Label("Add subtitle cue", systemImage: "plus")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(StudioSecondaryButtonStyle(compact: true))

        ForEach(doc.subtitles.cues) { cue in
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text("\(formatTimecode(cue.startTime)) – \(formatTimecode(cue.endTime))")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
              Spacer()
              Button {
                updateDoc { _ = $0.subtitles.splitCue(id: cue.id, at: (cue.startTime + cue.endTime) / 2) }
              } label: {
                Text("Split")
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(AppTheme.accent)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 4)
                  .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(AppTheme.accentMuted))
                  .contentShape(Rectangle())
              }
              .buttonStyle(StudioRectButtonStyle(cornerRadius: 6, pressedFill: AppTheme.accent.opacity(0.25)))
              .contentShape(Rectangle())

              Button {
                updateDoc { $0.subtitles.cues.removeAll { $0.id == cue.id } }
              } label: {
                Text("Delete")
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(AppTheme.danger)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 4)
                  .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(AppTheme.dangerMuted))
                  .contentShape(Rectangle())
              }
              .buttonStyle(StudioRectButtonStyle(cornerRadius: 6, pressedFill: AppTheme.danger.opacity(0.30)))
              .contentShape(Rectangle())
            }
            TextField(
              "Caption text",
              text: Binding(
                get: { cue.text },
                set: { newText in
                  updateDoc { state in
                    if let idx = state.subtitles.cues.firstIndex(where: { $0.id == cue.id }) {
                      state.subtitles.cues[idx].text = newText
                    }
                  }
                }
              )
            )
            .textFieldStyle(.roundedBorder)
          }
          .padding(8)
          .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.surface))
        }
      } else {
        VStack(alignment: .leading, spacing: 12) {
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text("Font size")
              Spacer()
              Text("\(Int(doc.subtitles.style.fontSize)) px").monospacedDigit()
            }
            .font(.system(size: 12))
            .foregroundStyle(AppTheme.textSecondary)
            Slider(
              value: Binding(
                get: { doc.subtitles.style.fontSize },
                set: { v in updateDoc(coalesce: true) { $0.subtitles.style.fontSize = v } }
              ),
              in: 22...76,
              onEditingChanged: handleSliderEditing
            )
            .tint(AppTheme.accent)
          }

          CaptionPositionSlider(position: doc.subtitles.style.verticalPosition, drag: captionDrag) { value in
            updateDoc { $0.subtitles.style.verticalPosition = value }
          }

          let style = doc.subtitles.style
          subtitleColor("Text color", style.textColorHex) { $0.textColorHex = $1 }
          opacityControl("Text opacity", style.textOpacity ?? 1) { $0.textOpacity = $1 }
          Toggle("Highlight spoken word", isOn: Binding(
            get: { doc.subtitles.style.highlightSpokenWord },
            set: { v in updateDoc { $0.subtitles.style.highlightSpokenWord = v } }
          ))
          .toggleStyle(StudioSwitch())
          .tint(AppTheme.accent)

          if style.highlightSpokenWord {
            subtitleColor("Highlight color", style.highlightColorHex) { $0.highlightColorHex = $1 }
          }
          if style.showBackground {
            subtitleColor("Pill color", style.backgroundColorHex ?? "#0D0E11") { $0.backgroundColorHex = $1 }
            opacityControl("Pill opacity", style.backgroundOpacity ?? 0.78) { $0.backgroundOpacity = $1 }
          }
          Toggle("Background pill", isOn: Binding(
            get: { doc.subtitles.style.showBackground },
            set: { v in updateDoc { $0.subtitles.style.showBackground = v } }
          ))
          .toggleStyle(StudioSwitch())
          .tint(AppTheme.accent)
        }
      }
    }
  }

  private func audioInspector(doc: EditorDocumentState) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Microphone")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)

      Toggle("Mute microphone", isOn: Binding(
        get: { doc.audioMix.micMuted },
        set: { v in updateDoc { $0.audioMix.micMuted = v } }
      ))
      .toggleStyle(StudioSwitch())
      .tint(AppTheme.accent)

      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Volume")
          Spacer()
          Text("\(Int((doc.audioMix.micVolume * 100).rounded()))%").monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)
        Slider(
          value: Binding(
            get: { min(1, Double(doc.audioMix.micVolume)) },
            set: { v in updateDoc(coalesce: true) { $0.audioMix.micVolume = Float(v) } }
          ),
          in: 0...1,
          onEditingChanged: handleSliderEditing
        )
        .tint(AppTheme.accent)
      }

      Divider().overlay(AppTheme.border)

      Text("System audio")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)

      Toggle("Mute system audio", isOn: Binding(
        get: { doc.audioMix.systemMuted },
        set: { v in updateDoc { $0.audioMix.systemMuted = v } }
      ))
      .toggleStyle(StudioSwitch())
      .tint(AppTheme.accent)

      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Volume")
          Spacer()
          Text("\(Int((doc.audioMix.systemVolume * 100).rounded()))%").monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)
        Slider(
          value: Binding(
            get: { min(1, Double(doc.audioMix.systemVolume)) },
            set: { v in updateDoc(coalesce: true) { $0.audioMix.systemVolume = Float(v) } }
          ),
          in: 0...1,
          onEditingChanged: handleSliderEditing
        )
        .tint(AppTheme.accent)
      }

      Toggle("Reduce system audio by 65%", isOn: Binding(
        get: { doc.audioMix.duckSystemDuringSpeech },
        set: { v in updateDoc { $0.audioMix.duckSystemDuringSpeech = v } }
      ))
      .toggleStyle(StudioSwitch())
      .tint(AppTheme.accent)
    }
  }

  // MARK: - Actions & Persistence

  private func loadProject() {
    let loaded: ProjectManifest
    do { loaded = try package.loadManifest() }
    catch { editorError = error.localizedDescription; return }
    let doc = EditorDocumentState(
      timeline: loaded.loadTimeline(),
      zooms: loaded.loadZoomSegments(),
      zoomsEnabled: loaded.resolvedZoomsEnabled,
      subtitles: loaded.loadSubtitles().paged(),
      cameraTransform: loaded.cameraTransform,
      cameraOverrides: loaded.loadCameraOverrides(),
      composition: loaded.loadComposition(),
      audioMix: loaded.audioMix,
      aspectPolicy: loaded.aspectPolicy
    )
    self.manifest = loaded
    self.history = UndoHistory(initial: doc)
    if loaded.capture.cameraEnabled {
      selectedTab = .camera
    } else {
      selectedTab = isAutoFrameTake(loaded) ? .zoom : .composition
    }
    selectedLayer = .screen
    screenNaturalSize = loaded.capture.canvasSize
    self.exportFileName = loaded.title
    loadCameraMetadata(manifest: loaded)

    if timeObserver == nil {
      timeObserver = player.addPeriodicTimeObserver(
        forInterval: CMTime(value: 1, timescale: 30),
        queue: .main
      ) { time in
        MainActor.assumeIsolated {
          let sec = CMTimeGetSeconds(time)
          // A paused seek is rounded to media ticks and may land on the
          // opposite side of a cut. Keep the exact editor position instead.
          if self.isPlaying && self.previewTask == nil && sec.isFinite {
            self.playheadSeconds = sec
          }
        }
      }
    }

    rebuildPreviewPlayer()
    // Automatically prepare default 1080p30 MP4 in the background if none exists for this revision.
    if !loaded.exports.contains(where: { $0.revision == loaded.revision && $0.presetName == ExportRequest().presetName && FileManager.default.fileExists(atPath: package.rootURL.appendingPathComponent($0.relativePath).path) }) {
      startBackgroundAutoExport()
    }
  }

  private func handleSliderEditing(_ editing: Bool) {
    sliderDragActive = editing
    if !editing {
      sliderUndoCommitted = false
      if let m = manifest {
        do { try package.saveManifest(m) } catch { editorError = "Could not save changes: " + error.localizedDescription }
      }
    }
  }

  private func updateDoc(coalesce: Bool = false, splitOnly: Bool = false, _ mutate: (inout EditorDocumentState) -> Void) {
    guard var h = history, var m = manifest else { return }
    let hBefore = h.current
    var next = hBefore
    mutate(&next)
    guard next != h.current else { return }
    if coalesce && (!sliderDragActive || sliderUndoCommitted) {
      h.replaceCurrent(next)
    } else {
      h.commit(next)
      if coalesce && sliderDragActive {
        sliderUndoCommitted = true
      }
    }
    let sameTracks = next.timeline == hBefore.timeline
      && next.zooms == hBefore.zooms
      && next.zoomsEnabled == hBefore.zoomsEnabled
      && next.audioMix == hBefore.audioMix
    let captionsOnly = sameTracks && next.cameraTransform == hBefore.cameraTransform &&
      next.cameraOverrides == hBefore.cameraOverrides && next.composition == hBefore.composition &&
      next.aspectPolicy == hBefore.aspectPolicy
    let visualOnly = sameTracks && next.subtitles == hBefore.subtitles
    let prevCanvas = hBefore.composition.effectiveCanvasSize(original: m.capture.canvasSize)
    let nextCanvas = next.composition.effectiveCanvasSize(original: m.capture.canvasSize)
    let canvasSizeChanged = prevCanvas != nextCanvas
    history = h

    // Cancel stale background export immediately when user edits.
    exportTask?.cancel()
    backgroundAutoExportStatus = nil

    m.cameraTransform = next.cameraTransform
    m.audioMix = next.audioMix
    m.aspectPolicy = next.aspectPolicy
    m.zoomsEnabled = next.zoomsEnabled
    if next.cameraOverrides != hBefore.cameraOverrides {
      m.saveCameraOverrides(next.cameraOverrides)
    }
    if next.composition != hBefore.composition {
      m.saveComposition(next.composition)
    }
    if visualOnly {
      m.bumpRevision()
    } else {
      if !captionsOnly {
        m.saveTimeline(next.timeline)
        m.saveZoomSegments(next.zooms)
      }
      m.saveSubtitles(next.subtitles)
    }
    if !(coalesce && sliderDragActive) {
      do { try package.saveManifest(m) } catch { editorError = "Could not save changes: " + error.localizedDescription }
    }
    manifest = m
    // Blade marks change selection boundaries only. Replacing the player
    // item here interrupts playback and can reset the playhead between cuts.
    if splitOnly { return }
    if visualOnly, !canvasSizeChanged, originalVideoComposition != nil {
      scheduleVisualRefresh()
      return
    }
    if captionsOnly {
      if next.subtitles.cues == hBefore.subtitles.cues { captionPages.style = next.subtitles.style }
      else { captionPages = mappedCaptions(next) }
      return
    }
    playheadSeconds = min(playheadSeconds, max(0, next.timeline.outputDuration - 0.001))
    rebuildPreviewPlayer()
  }

  private func performUndo() {
    guard var h = history, let prev = h.undo() else { return }
    history = h
    applyRestoredDoc(prev)
  }

  private func performRedo() {
    guard var h = history, let next = h.redo() else { return }
    history = h
    applyRestoredDoc(next)
  }

  private func applyRestoredDoc(_ doc: EditorDocumentState) {
    guard var m = manifest else { return }
    exportTask?.cancel()
    backgroundAutoExportStatus = nil
    previewZoomedPosition = false
    liveDragBubble = nil
    if isAutoFrameTake(m) && selectedTab == .composition {
      selectedTab = m.capture.cameraEnabled ? .camera : .zoom
    }
    m.cameraTransform = doc.cameraTransform
    m.audioMix = doc.audioMix
    m.aspectPolicy = doc.aspectPolicy
    m.zoomsEnabled = doc.zoomsEnabled
    m.saveCameraOverrides(doc.cameraOverrides)
    m.saveComposition(doc.composition)
    m.saveTimeline(doc.timeline)
    m.saveZoomSegments(doc.zooms)
    m.saveSubtitles(doc.subtitles)
    do { try package.saveManifest(m) } catch { editorError = "Could not save changes: " + error.localizedDescription }
    manifest = m
    playheadSeconds = min(playheadSeconds, max(0, m.loadTimeline().outputDuration - 0.001))
    rebuildPreviewPlayer()
  }

  private func activeCameraClip(in doc: EditorDocumentState) -> LayerClip? {
    doc.timeline.layers.clips(.camera, in: doc.timeline).clip(at: playheadSeconds)
  }

  private func restoreAutoFrameLayout() {
    previewZoomedPosition = false
    selectedCameraOverlay = false
    liveDragBubble = nil
    updateDoc { state in
      state.composition = .default
      state.cameraTransform.bubble = nil
      state.cameraTransform.restingLayout = nil
      state.cameraTransform.savedFloatingBubble = nil
      for idx in state.cameraOverrides.overrides.indices {
        state.cameraOverrides.overrides[idx].transform.bubble = nil
        state.cameraOverrides.overrides[idx].transform.restingLayout = nil
        state.cameraOverrides.overrides[idx].transform.savedFloatingBubble = nil
      }
    }
  }

  private func selectRestingLayout(_ newLayout: CameraRestingLayout, manifest: ProjectManifest, doc: EditorDocumentState) {
    if newLayout != .floating {
      previewZoomedPosition = false
      selectedCameraOverlay = false
      liveDragBubble = nil
    }
    let applyLayout: (inout CameraTransform) -> Void = { cam in
      switch newLayout {
      case .floating:
        cam.bubble = cam.savedFloatingBubble ?? CameraBubble()
        cam.restingLayout = .floating
      case .splitScreenFirst, .splitCameraFirst:
        if cam.resolvedRestingLayout == .floating {
          cam.savedFloatingBubble = cam.bubble ?? cam.savedFloatingBubble ?? CameraBubble()
        }
        cam.bubble = nil
        cam.restingLayout = newLayout
      }
    }

    if cameraScopeIsSegment, let clip = activeCameraClip(in: doc) {
      updateDoc { state in
        if !isAutoFrameTake(manifest) {
          state.composition.layoutVersion = max(state.composition.layoutVersion ?? 2, 2)
        }
        var cam = state.cameraOverrides.override(for: clip)?.transform ?? state.cameraTransform
        applyLayout(&cam)
        state.cameraOverrides.setOverride(cam, for: clip)
      }
    } else {
      updateDoc { state in
        if !isAutoFrameTake(manifest) {
          state.composition.layoutVersion = max(state.composition.layoutVersion ?? 2, 2)
        }
        applyLayout(&state.cameraTransform)
      }
    }
  }

  private func selectAspectPreset(_ preset: CanvasAspectPreset, manifest: ProjectManifest) {
    updateDoc { state in
      state.composition.layoutVersion = max(state.composition.layoutVersion ?? 2, 2)
      state.composition.aspectPreset = preset
      let newCanvas = state.composition.effectiveCanvasSize(original: manifest.capture.canvasSize)
      if newCanvas.height > newCanvas.width, state.cameraTransform.resolvedRestingLayout == .floating {
        let stageRect = state.composition.stageRect(in: newCanvas)
        let floatingScreen = FloatingStageGeometry.solve(
          canvasSize: newCanvas,
          stageRect: stageRect,
          screenSourceSize: screenNaturalSize
        ).screenRect
        let currentBubble = state.cameraTransform.bubble ?? state.cameraTransform.savedFloatingBubble ?? CameraBubble()
        state.cameraTransform.bubble = FloatingStageGeometry.suggestedPortraitBubble(
          from: currentBubble,
          canvasSize: newCanvas,
          screenRect: floatingScreen,
          style: state.cameraTransform.overlayStyle,
          sourceCrop: state.cameraTransform.sourceCrop,
          cameraSourceSize: cameraNaturalSize
        )
      }
    }
  }

  private func updateCameraTransform(
    coalesce: Bool,
    manifest: ProjectManifest,
    doc: EditorDocumentState,
    _ mutate: (inout CameraTransform) -> Void
  ) {
    let shouldOptIntoV2: (CameraTransform) -> Bool = { cam in
      !isAutoFrameTake(manifest) && (
        cam.zoomCoordination.zoomedLayout != nil
          || cam.overlayStyle.splitShape != nil
          || cam.restingLayout != nil
      )
    }

    if cameraScopeIsSegment, let clip = activeCameraClip(in: doc) {
      updateDoc(coalesce: coalesce) { state in
        var cam = state.cameraOverrides.override(for: clip)?.transform ?? state.cameraTransform
        mutate(&cam)
        if shouldOptIntoV2(cam) {
          state.composition.layoutVersion = max(state.composition.layoutVersion ?? 2, 2)
        }
        state.cameraOverrides.setOverride(cam, for: clip)
      }
    } else {
      updateDoc(coalesce: coalesce) { state in
        mutate(&state.cameraTransform)
        if shouldOptIntoV2(state.cameraTransform) {
          state.composition.layoutVersion = max(state.composition.layoutVersion ?? 2, 2)
        }
      }
    }
  }

  private func commitBubblePlacement(_ bubble: CameraBubble, doc: EditorDocumentState, editingZoomTarget: Bool) {
    let activeClip = activeCameraClip(in: doc)
    let useSegment = cameraScopeIsSegment || (activeClip.flatMap { doc.cameraOverrides.override(for: $0) } != nil)
    let applyMutation: (inout CameraTransform) -> Void = { cam in
      if editingZoomTarget {
        cam.zoomCoordination.zoomedX = bubble.x
        cam.zoomCoordination.zoomedY = bubble.y
      } else if cam.resolvedRestingLayout == .floating {
        var next = cam.bubble ?? cam.savedFloatingBubble ?? bubble
        next.x = bubble.x
        next.y = bubble.y
        cam.bubble = next
      } else {
        var next = cam.savedFloatingBubble ?? bubble
        next.x = bubble.x
        next.y = bubble.y
        cam.savedFloatingBubble = next
      }
    }
    if useSegment, let clip = activeClip {
      updateDoc { state in
        var cam = state.cameraOverrides.override(for: clip)?.transform ?? state.cameraTransform
        applyMutation(&cam)
        state.cameraOverrides.setOverride(cam, for: clip)
      }
    } else {
      updateDoc { applyMutation(&$0.cameraTransform) }
    }
  }

  private func nudgeActiveBubble(delta: CGSize, isRepeat: Bool, doc: EditorDocumentState, editingZoomTarget: Bool) {
    guard let m = manifest else { return }
    let effectiveCanvas = doc.composition.effectiveCanvasSize(original: m.capture.canvasSize)
    let activeClip = activeCameraClip(in: doc)
    let useSegment = cameraScopeIsSegment || (activeClip.flatMap { doc.cameraOverrides.override(for: $0) } != nil)
    let applyMutation: (inout CameraTransform) -> Void = { cam in
      let resting = cam.bubble ?? cam.savedFloatingBubble
      guard let resting else { return }
      let baseBubble = editingZoomTarget
        ? CameraBubble(
          size: cam.zoomCoordination.zoomedSize,
          x: cam.zoomCoordination.zoomedX ?? resting.x,
          y: cam.zoomCoordination.zoomedY ?? resting.y
        )
        : resting
      let overlaySize = CameraPlacementGeometry.overlaySize(
        for: baseBubble,
        style: cam.overlayStyle,
        sourceCrop: cam.sourceCrop,
        cameraSourceSize: cameraNaturalSize,
        in: effectiveCanvas
      )
      let nudged = CameraPlacementGeometry.nudgedBubble(
        baseBubble,
        deltaCanvasPixels: delta,
        overlaySizeInCanvas: overlaySize,
        in: effectiveCanvas
      )
      if editingZoomTarget {
        cam.zoomCoordination.zoomedX = nudged.x
        cam.zoomCoordination.zoomedY = nudged.y
      } else if cam.resolvedRestingLayout == .floating {
        cam.bubble = nudged
      } else {
        cam.savedFloatingBubble = nudged
      }
    }
    if useSegment, let clip = activeClip {
      updateDoc(coalesce: isRepeat) { state in
        var cam = state.cameraOverrides.override(for: clip)?.transform ?? state.cameraTransform
        applyMutation(&cam)
        state.cameraOverrides.setOverride(cam, for: clip)
      }
    } else {
      updateDoc(coalesce: isRepeat) { applyMutation(&$0.cameraTransform) }
    }
  }

  private func loadCameraMetadata(manifest: ProjectManifest) {
    if let screenURL = package.resolveRelative(manifest.tracks.screenRelativePath),
      FileManager.default.fileExists(atPath: screenURL.path)
    {
      let fallbackSize = manifest.capture.canvasSize
      Task {
        let asset = AVURLAsset(url: screenURL)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return }
        let natural = (try? await track.load(.naturalSize)) ?? fallbackSize
        let xform = (try? await track.load(.preferredTransform)) ?? .identity
        let size = natural.applying(xform)
        let resolved = CGSize(width: abs(size.width), height: abs(size.height))
        if resolved.width > 0 && resolved.height > 0 {
          await MainActor.run { self.screenNaturalSize = resolved }
        }
      }
    }

    guard manifest.capture.cameraEnabled,
      let camURL = package.resolveRelative(manifest.tracks.cameraRelativePath),
      FileManager.default.fileExists(atPath: camURL.path)
    else { return }
    Task {
      let asset = AVURLAsset(url: camURL)
      guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return }
      let natural = (try? await track.load(.naturalSize)) ?? CGSize(width: 1280, height: 720)
      let xform = (try? await track.load(.preferredTransform)) ?? .identity
      let size = natural.applying(xform)
      let resolved = CGSize(width: abs(size.width), height: abs(size.height))
      if resolved.width > 0 && resolved.height > 0 {
        await MainActor.run { self.cameraNaturalSize = resolved }
      }
    }
  }

  private func loadCameraSourceFrame(manifest: ProjectManifest, doc: EditorDocumentState) {
    guard manifest.capture.cameraEnabled,
      let camURL = package.resolveRelative(manifest.tracks.cameraRelativePath),
      FileManager.default.fileExists(atPath: camURL.path)
    else { return }
    let srcTime = doc.timeline.sourceTime(forOutputTime: playheadSeconds) ?? 0
    cameraFrameTask?.cancel()
    cameraFrameTask = Task {
      let asset = AVURLAsset(url: camURL)
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 1280, height: 720)
      generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
      generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)
      let time = CMTime(seconds: max(0, srcTime), preferredTimescale: 600)
      if let result = try? await generator.image(at: time), !Task.isCancelled {
        await MainActor.run {
          self.cameraSourceFrame = result.image
        }
      }
    }
  }

  private func splitAtPlayhead() {
    deleteTarget = .clip
    timelineKeys.focus()
    updateDoc(splitOnly: true) { state in
      let timeline = state.timeline
      state.timeline.layers.split(selectedLayer, at: playheadSeconds, in: timeline)
    }
  }

  private func trimLayer(_ clip: LayerClip, start: Bool) {
    updateDoc { state in
      let timeline = state.timeline
      var edits = timeline.layers
      guard edits.split(clip.layer, at: playheadSeconds, in: timeline) else { return }
      let target = start ? clip.start : playheadSeconds
      if let part = edits.clips(clip.layer, in: timeline).first(where: { abs($0.start - target) < 0.00001 }) {
        edits.toggleLift(part, in: timeline)
        state.timeline.layers = edits
      }
    }
  }

  private func removeRange(_ start: Double, _ end: Double) {
    playheadSeconds = start
    updateDoc { _ = $0.timeline.rippleDelete(outputStart: start, outputEnd: end) }
  }

  private func makeCallbacks(manifest: ProjectManifest, doc: EditorDocumentState, burnSubtitles: Bool) -> FrameEvaluationCallbacks {
    let cmRanges = doc.timeline.continuousRanges.map {
      CMTimeRange(
        start: CMTime(seconds: $0.start, preferredTimescale: 600),
        duration: CMTime(seconds: $0.duration, preferredTimescale: 600)
      )
    }
    let gaps = doc.timeline.layers.clips(.screen, in: doc.timeline).filter(\.hidden)
    let mappedZooms = doc.timeline.mappedZoomSegments(from: doc.zooms)
    let mappedClicks = doc.timeline.mappedClicks(from: manifest.loadClicks()).filter { click in
      !gaps.contains { $0.start <= click.timestamp && click.timestamp < $0.end }
    }
    let motion = doc.timeline.mappedClicks(from: manifest.pointerPath ?? []).filter { sample in
      !gaps.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
    }.sorted { $0.timestamp < $1.timestamp }
    let mappedSubs = burnSubtitles ? mappedCaptions(doc) : SubtitleTrack()
    let zoomsEnabled = doc.zoomsEnabled
    return FrameEvaluationCallbacks(
      sourceRanges: cmRanges,
      screenZoomAtOutputTime: { t in
        let click = manifest.highlightClicks == true ? mappedClicks.last(where: { $0.timestamp <= t && t - $0.timestamp < 0.38 }) : nil
        let rect = zoomsEnabled
          ? ZoomEvaluator.normalizedViewport(at: t, segments: mappedZooms, clicks: mappedClicks, pointerPath: motion)
          : CGRect(x: 0, y: 0, width: 1, height: 1)
        return ScreenZoomCrop(
          normalizedRect: rect,
          highlight: click?.normalizedPoint,
          intensity: click.map { 1 - (t - $0.timestamp) / 0.38 } ?? 0
        )
      },
      subtitleAtOutputTime: { t in
        burnSubtitles ? LocalTranscriber.overlayFrame(from: mappedSubs, at: t) : nil
      },
      zoomStateAtOutputTime: { t in
        zoomsEnabled
          ? ZoomEvaluator.evaluate(at: t, segments: mappedZooms, clicks: mappedClicks, pointerPath: motion)
          : .resting
      }
    )
  }

  // Coalesce visual edits (camera drag, overrides, composition styling) and reuse the loaded tracks.
  // Always derive from originalVideoComposition so successive updates never wrap previous instructions.
  private func scheduleVisualRefresh() {
    if cameraRefresh != nil {
      pendingVisualRefresh = true
      return
    }
    pendingVisualRefresh = false
    cameraRefresh = Task { @MainActor in
      do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
      cameraRefresh = nil
      applyVisualRefresh()
      if pendingVisualRefresh {
        pendingVisualRefresh = false
        scheduleVisualRefresh()
      }
    }
  }

  private func applyVisualRefresh() {
    guard let item = player.currentItem,
          let doc = history?.current,
          let m = manifest,
          let base = originalVideoComposition,
          let instruction = base.instructions.first as? AutoFrameCompositionInstruction,
          let updated = base.mutableCopy() as? AVMutableVideoComposition else {
      rebuildPreviewPlayer()
      return
    }
    let renderSize = base.renderSize
    let timeline = doc.timeline
    let globalCam = doc.cameraTransform
    let overrides = doc.cameraOverrides
    let composition = doc.composition
    let aspectPolicy = doc.aspectPolicy
    let zoomsEnabled = doc.zoomsEnabled
    let hasCamera = m.capture.cameraEnabled && instruction.cameraTrackID != nil
    let splitLayout = try? FrameLayout(
      canvas: renderSize,
      orientation: m.capture.orientation,
      screenFraction: m.capture.screenFraction,
      cameraEnabled: hasCamera,
      bubble: nil
    )
    let fullCanvasLayout = try? FrameLayout(
      canvas: renderSize,
      orientation: m.capture.orientation,
      screenFraction: m.capture.screenFraction,
      cameraEnabled: false
    )
    let evaluateZoom = previewZoom
    let screenNatSize = screenNaturalSize
    let camNatSize = cameraNaturalSize
    let forcedBubble = liveDragBubble
    let forcedZoomPreview = previewZoomedPosition
    let pkgRootURL = package.rootURL

    updated.instructions = [AutoFrameCompositionInstruction(
      timeRange: instruction.timeRange,
      screenTrackID: instruction.screenTrackID,
      cameraTrackID: instruction.cameraTrackID,
      specProvider: { time in
        let baseSpec = instruction.specProvider(time)
        let hideScreen = baseSpec.soloLayer == .camera
        let hideCamera = baseSpec.soloLayer == .screen
        var cam = overrides.resolvedTransform(atOutputTime: time, timeline: timeline, global: globalCam)
        let effectiveZoom: ZoomFrameState = (zoomsEnabled && !hideScreen)
          ? (evaluateZoom?(time) ?? .resting)
          : .resting
        var camOpacity = 1.0
        let frameLayout: FrameLayout

        if composition.isBalancedV2 {
          if let dragged = forcedBubble {
            let zoomedLayout = cam.zoomCoordination.resolvedZoomedLayout(resting: cam.resolvedRestingLayout)
            let isEditingCustomZoom = zoomsEnabled
              && cam.resolvedRestingLayout == .floating
              && zoomedLayout == .floating
              && cam.zoomCoordination.mode == .customZoomed
              && (forcedZoomPreview || effectiveZoom.progress >= 0.5)
            if isEditingCustomZoom {
              cam.zoomCoordination.zoomedX = dragged.x
              cam.zoomCoordination.zoomedY = dragged.y
            } else if cam.resolvedRestingLayout == .floating {
              cam.bubble = dragged
            } else {
              cam.savedFloatingBubble = dragged
            }
          }

          let stage = StageLayoutSolver.solve(
            canvasSize: renderSize,
            stageRect: composition.stageRect(in: renderSize),
            screenSourceSize: screenNatSize,
            cameraSourceSize: camNatSize,
            camera: cam,
            cameraEnabled: hasCamera && !hideCamera,
            screenHidden: hideScreen,
            composition: composition,
            zoomState: effectiveZoom,
            zoomsEnabled: zoomsEnabled,
            previewZoomTarget: forcedZoomPreview
          )
          // SceneCompositor evaluates StageLayoutSolver directly for balanced v2 compositions;
          // pass neutral opacity 1.0 so stage.cameraOpacity is never squared in live preview.
          camOpacity = 1.0
          if let camRect = stage.cameraRect, let full = fullCanvasLayout, stage.cameraIsFloating {
            frameLayout = full.withFloatingCamera(camRect, in: renderSize)
          } else if hasCamera, let split = splitLayout {
            frameLayout = split
          } else if let full = fullCanvasLayout {
            frameLayout = full
          } else {
            frameLayout = baseSpec.layout
          }
        } else if hasCamera, let full = fullCanvasLayout,
           let coord = CameraPlacementGeometry.visibleOverlay(
             camera: cam, zoom: effectiveZoom, screenHidden: hideScreen,
             previewZoomTarget: forcedZoomPreview, cameraSourceSize: camNatSize, in: renderSize
           ) {
          let bubble = forcedBubble ?? coord.bubble
          cam.bubble = bubble
          camOpacity = coord.opacity
          let rect = CameraPlacementGeometry.overlayFrame(
            for: bubble, style: cam.overlayStyle, sourceCrop: cam.sourceCrop,
            cameraSourceSize: camNatSize, in: renderSize
          )
          frameLayout = full.withFloatingCamera(rect, in: renderSize)
        } else if hasCamera, let split = splitLayout {
          frameLayout = split
        } else if let full = fullCanvasLayout {
          frameLayout = full
        } else {
          frameLayout = baseSpec.layout
        }

        return baseSpec.updatingVisuals(
          layout: frameLayout,
          cameraTransform: cam,
          composition: composition,
          aspectPolicy: aspectPolicy,
          cameraOpacity: camOpacity,
          packageRootURL: pkgRootURL,
          zoomState: effectiveZoom,
          zoomsEnabled: zoomsEnabled,
          previewZoomTarget: forcedZoomPreview
        )
      }
    )]
    item.videoComposition = updated
  }

  private func rebuildPreviewPlayer() {
    cameraRefresh?.cancel()
    cameraRefresh = nil
    pendingVisualRefresh = false
    originalVideoComposition = nil
    guard let m = manifest, let doc = history?.current else { return }
    captionPages = mappedCaptions(doc)
    let callbacks = makeCallbacks(manifest: m, doc: doc, burnSubtitles: false)
    previewZoom = callbacks.zoomStateAtOutputTime
    previewTask?.cancel()
    previewTask = Task { @MainActor in
      defer { if !Task.isCancelled { previewTask = nil } }
      do {
        try await Task.sleep(for: .milliseconds(65))
        let item = try await exportEngine.makePreviewPlayerItem(package: package, manifest: m, callbacks: callbacks)
        try Task.checkCancellation()
        let savedTime = playheadSeconds
        originalVideoComposition = item.videoComposition
        player.replaceCurrentItem(with: item)
        if previewZoomedPosition || liveDragBubble != nil { scheduleVisualRefresh() }
        await player.seek(to: CMTime(seconds: min(savedTime, doc.timeline.outputDuration), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if !Task.isCancelled && isPlaying { player.play() }
      } catch {
        if !Task.isCancelled { editorError = "Preview failed: " + error.localizedDescription }
      }
    }
  }

  private func togglePlayback() {
    if isPlaying {
      player.pause()
      isPlaying = false
    } else {
      player.play()
      isPlaying = true
    }
  }

  private func seek(to seconds: Double) {
    playheadSeconds = seconds
    player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
  }

  private func startBackgroundAutoExport() {
    guard let m = manifest, let doc = history?.current else { return }
    exportTask?.cancel()
    backgroundAutoExportStatus = "Rendering default MP4…"
    let callbacks = makeCallbacks(manifest: m, doc: doc, burnSubtitles: true)
    exportTask = Task {
      do {
        let res = try await exportEngine.export(package: package, manifest: m, request: ExportRequest(), callbacks: callbacks)
        await MainActor.run {
          guard !Task.isCancelled, manifest?.revision == m.revision else { return }
          recordExport(res, presetName: ExportRequest().presetName)
          backgroundAutoExportStatus = "Default MP4 ready"
        }
      } catch {
        if !Task.isCancelled { backgroundAutoExportStatus = "Default export failed" }
      }
    }
  }

  private func startExport(forceRender: Bool) {
    guard let m = manifest, let doc = history?.current else { return }
    exportTask?.cancel()
    backgroundAutoExportStatus = nil
    let req = ExportRequest(
      resolution: exportRequest.resolution,
      quality: exportRequest.quality,
      format: exportRequest.format,
      fps: exportRequest.fps,
      burnInSubtitles: burnInSubtitles,
      outputFileName: exportFileName
    )
    exportStage = .exporting(progress: 0)
    let callbacks = makeCallbacks(manifest: m, doc: doc, burnSubtitles: burnInSubtitles)
    let shouldSaveSRT = saveSeparateSRT
    let mappedSubs = mappedCaptions(doc)

    exportTask = Task {
      do {
        let res = try await exportEngine.export(
          package: package,
          manifest: m,
          request: req,
          callbacks: callbacks,
          forceRender: forceRender,
          onProgress: { p in
            Task { @MainActor in
              if case .exporting = self.exportStage {
                self.exportStage = .exporting(progress: p)
              }
            }
          }
        )
        try Task.checkCancellation()
        if shouldSaveSRT && !mappedSubs.cues.isEmpty {
          let srtURL = res.outputURL.deletingPathExtension().appendingPathExtension("srt")
          try SRTCodec.encode(mappedSubs.cues).write(to: srtURL, atomically: true, encoding: .utf8)
        }
        await MainActor.run {
          recordExport(res, presetName: req.presetName)
          exportStage = .finished(res)
        }
      } catch ExportEngineError.cancelled {
        if !Task.isCancelled { exportStage = .settings }
      } catch {
        if !Task.isCancelled { exportStage = .failed(error.localizedDescription) }
      }
    }
  }

  private func recordExport(_ result: ExportResult, presetName: String) {
    guard var m = manifest, !result.wasCached else { return }
    let rel = "exports/" + result.outputURL.lastPathComponent
    m.exports.append(ExportRecord(revision: result.revision, relativePath: rel, presetName: presetName, fileSizeBytes: result.fileSizeBytes))
    do { try package.saveManifest(m) } catch { editorError = "Could not save changes: " + error.localizedDescription }
    manifest = m
  }

  private func generateLocalSubtitles(manifest: ProjectManifest, allowModelDownload: Bool = false) {
    guard let audioURL = package.resolveRelative(manifest.tracks.microphoneRelativePath) else {
      transcriptionStatus = "No microphone audio track in this recording. Add captions manually or import an SRT file."
      return
    }
    isTranscribing = true
    needsSpeechModelDownload = false
    transcriptionStatus = allowModelDownload
      ? "Downloading on-device speech model and transcribing…"
      : "Checking local on-device speech availability…"
    let stripFillers = removeFillerWords
    Task {
      if !allowModelDownload {
        let avail = await LocalTranscriber.checkAvailability()
        guard case .ready = avail else {
          await MainActor.run {
            isTranscribing = false
            if case .assetDownloadRequired = avail {
              needsSpeechModelDownload = true
            }
            transcriptionStatus = avail.userMessage
          }
          return
        }
      }
      do {
        let generated = try await LocalTranscriber.transcribe(
          audioURL: audioURL,
          removeFillerWords: stripFillers,
          allowModelDownload: allowModelDownload
        )
        await MainActor.run {
          isTranscribing = false
          needsSpeechModelDownload = false
          updateDoc { $0.subtitles = generated }
          transcriptionStatus = "Generated \(generated.cues.count) local subtitle cues."
        }
      } catch {
        await MainActor.run {
          isTranscribing = false
          transcriptionStatus = "Local transcription unavailable: \(error.localizedDescription)"
        }
      }
    }
  }

  private func importSRT() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url, let raw = try? String(contentsOf: url, encoding: .utf8) else { return }
    let cues = SRTCodec.parse(raw)
    updateDoc { $0.subtitles.cues = SubtitleTrack(cues: cues).paged().cues }
    transcriptionStatus = "Imported \(cues.count) cues from \(url.lastPathComponent)."
  }

  private func exportSRT(doc: EditorDocumentState, title: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "\(title).srt"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let mapped = mappedCaptions(doc)
    try? SRTCodec.encode(mapped.cues).write(to: url, atomically: true, encoding: .utf8)
    transcriptionStatus = "Saved SRT to \(url.lastPathComponent)."
  }

  private func formatTimecode(_ seconds: Double) -> String {
    let s = max(0, seconds)
    let mins = Int(s) / 60
    let secs = Int(s) % 60
    let tenths = Int((s * 10).rounded(.down)) % 10
    return String(format: "%02d:%02d.%d", mins, secs, tenths)
  }
}

private final class NonInteractivePlayerView: AVPlayerView {
  override var acceptsFirstResponder: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct AVPlayerViewRepresentable: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = NonInteractivePlayerView()
    view.controlsStyle = .none
    view.player = player
    view.videoGravity = .resizeAspect
    return view
  }

  func updateNSView(_ nsView: AVPlayerView, context: Context) {
    if nsView.player !== player {
      nsView.player = player
    }
  }
}

@MainActor @Observable private final class CaptionDrag {
  var position: CGFloat?
}

private struct CaptionPositionSlider: View {
  let position: CGFloat
  let drag: CaptionDrag
  let commit: (CGFloat) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text("Vertical position")
        Spacer()
        Text(drag.position ?? position, format: .percent.precision(.fractionLength(0))).monospacedDigit()
      }
      .font(.system(size: 12))
      .foregroundStyle(AppTheme.textSecondary)
      Slider(value: Binding(get: { drag.position ?? position }, set: { value in
        if drag.position != nil { drag.position = value }
        else { commit(value) }
      }), in: 0.15...0.90, onEditingChanged: { editing in
        if editing { drag.position = position }
        else { finish() }
      })
      .accessibilityLabel("Vertical position")
      .tint(AppTheme.accent)
    }
    .onDisappear { finish() }
  }

  private func finish() {
    if let value = drag.position {
      drag.position = nil
      commit(value)
    }
  }
}

private struct LiveCaption: View {
  let frame: SubtitleOverlayFrame
  let canvas: CGSize
  let drag: CaptionDrag

  var body: some View {
    GeometryReader { geo in
      CaptionArtwork(frame: frame, canvas: canvas).equatable()
        .frame(width: geo.size.width)
        .position(x: geo.size.width / 2, y: geo.size.height * (drag.position ?? frame.verticalPosition))
        .transaction { $0.animation = nil }
    }
  }
}

private struct CaptionArtwork: View, Equatable {
  let frame: SubtitleOverlayFrame
  let canvas: CGSize

  var body: some View {
    if let image = SceneCompositor.captionStrip(frame, canvasSize: canvas) {
      Image(decorative: image, scale: 1).resizable().scaledToFit()
    }
  }
}

// A responder attached only to this timeline. Text fields and sheets keep their
// native key handling, and holding Delete cannot remove neighboring clips.
private final class TimelineKeyView: NSView {
  var remove: (() -> Bool)?
  override var acceptsFirstResponder: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func focus() { window?.makeFirstResponder(self) }

  override func keyDown(with event: NSEvent) {
    guard event.keyCode == 51 || event.keyCode == 117,
          event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
      super.keyDown(with: event)
      return
    }
    if !event.isARepeat { _ = remove?() }
  }
}

private struct TimelineResponder: NSViewRepresentable {
  let view: TimelineKeyView
  let remove: () -> Bool
  func makeNSView(context: Context) -> TimelineKeyView { view }
  func updateNSView(_ view: TimelineKeyView, context: Context) { view.remove = remove }
  static func dismantleNSView(_ view: TimelineKeyView, coordinator: ()) { view.remove = nil }
}
