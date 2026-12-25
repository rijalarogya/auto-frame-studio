import AppKit
import AVKit
import FrameCore
import FrameEngine
import SwiftUI

/// Controls shared by the recording window and the floating camera monitor.
struct RecordingHUDView: View {
  let elapsedSeconds: Double
  let isPaused: Bool
  let onTogglePause: () -> Void
  let onStop: () -> Void

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 8) {
        HStack(spacing: 6) {
          Circle()
            .fill(isPaused ? AppTheme.warning : AppTheme.danger)
            .frame(width: 9, height: 9)
          Text(formatClock(elapsedSeconds))
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(AppTheme.textPrimary)
        }

        Divider().frame(height: 16).overlay(AppTheme.border)

        Button(action: onTogglePause) {
          Image(systemName: isPaused ? "play.fill" : "pause.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.textPrimary)
            .frame(width: 28, height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(AppTheme.surface))
        }
        .buttonStyle(.plain)
        .help(isPaused ? "Resume recording" : "Pause recording")

        Button(action: onStop) {
          Label("Stop", systemImage: "stop.fill").fixedSize()
        }
        .buttonStyle(AccentButtonStyle(compact: true))
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 8)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(AppTheme.sidebarBackground)
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
      )

    }
    .padding(8)
  }

  private func formatClock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    let mins = total / 60
    let secs = total % 60
    return String(format: "%02d:%02d", mins, secs)
  }
}

/// Screens 14, 15, 16: Export settings, live progress with cancel/retry, and finished video card.
enum ExportModalStage: Equatable {
  case settings
  case exporting(progress: Double)
  case finished(ExportResult)
  case failed(String)
}

struct ExportSheetView: View {
  let manifest: ProjectManifest
  @Binding var request: ExportRequest
  @Binding var stage: ExportModalStage
  @Binding var fileName: String
  @Binding var burnInSubtitles: Bool
  @Binding var saveSeparateSRT: Bool
  let onStartExport: () -> Void
  let onCancelExport: () -> Void
  let onClose: () -> Void
  let onBackToLibrary: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(headerTitle)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
        Spacer()
        Button(action: onClose) {
          Image(systemName: "xmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.textSecondary)
        }
        .buttonStyle(.plain)
      }
      .padding(18)

      Divider().overlay(AppTheme.border)

      Group {
        switch stage {
        case .settings:
          settingsBody
        case .exporting(let progress):
          progressBody(progress: progress)
        case .finished(let result):
          finishedBody(result: result)
        case .failed(let message):
          failedBody(message: message)
        }
      }
      .padding(22)
    }
    .frame(width: 560)
    .background(AppTheme.sidebarBackground)
  }

  private var headerTitle: String {
    switch stage {
    case .settings: "Export video"
    case .exporting: "Exporting video"
    case .finished: "Export complete"
    case .failed: "Export issue"
    }
  }

  private var settingsBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 6) {
        Text("File name")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(AppTheme.textSecondary)
        TextField("Video title", text: $fileName)
          .textFieldStyle(.roundedBorder)
      }

      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Format")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
          Picker("Format", selection: Binding(
            get: { request.format },
            set: { request = ExportRequest(resolution: request.resolution, quality: request.quality, format: $0, fps: request.fps, burnInSubtitles: burnInSubtitles, outputFileName: fileName) }
          )) {
            ForEach(ExportFormat.allCases, id: \.self) { fmt in
              Text(fmt.rawValue.uppercased()).tag(fmt)
            }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
        }

        VStack(alignment: .leading, spacing: 6) {
          Text("Resolution")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
          Picker("Resolution", selection: Binding(
            get: { request.resolution },
            set: { request = ExportRequest(resolution: $0, quality: request.quality, format: request.format, fps: request.fps, burnInSubtitles: burnInSubtitles, outputFileName: fileName) }
          )) {
            ForEach(ExportResolution.allCases, id: \.self) { res in
              let effectiveCanvas = manifest.loadComposition().effectiveCanvasSize(original: manifest.capture.canvasSize)
              let s = res.fittedSize(for: effectiveCanvas)
              Text("\(res.rawValue) (\(Int(s.width))×\(Int(s.height)))").tag(res)
            }
          }
          .labelsHidden()
        }
      }

      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Quality")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
          Picker("Quality", selection: Binding(
            get: { request.quality },
            set: { request = ExportRequest(resolution: request.resolution, quality: $0, format: request.format, fps: request.fps, burnInSubtitles: burnInSubtitles, outputFileName: fileName) }
          )) {
            ForEach(ExportQuality.allCases, id: \.self) { q in
              Text(q.rawValue.capitalized).tag(q)
            }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
        }

        VStack(alignment: .leading, spacing: 6) {
          Text("Frame rate")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
          Picker("Frame rate", selection: Binding(
            get: { request.fps },
            set: { request = ExportRequest(resolution: request.resolution, quality: request.quality, format: request.format, fps: $0, burnInSubtitles: burnInSubtitles, outputFileName: fileName) }
          )) {
            Text("30 fps").tag(30)
            Text("60 fps").tag(60)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
        }
      }

      Toggle("Burn in subtitles", isOn: $burnInSubtitles)
        .toggleStyle(StudioSwitch())
        .tint(AppTheme.accent)
      Toggle("Save separate .srt file", isOn: $saveSeparateSRT)
        .toggleStyle(StudioSwitch())
        .tint(AppTheme.accent)

      HStack {
        Text("\(Int(manifest.loadTimeline().outputDuration.rounded()))s · \(request.displayName)")
          .font(.system(size: 12))
          .foregroundStyle(AppTheme.textSecondary)
        Spacer()
        Button("Cancel", action: onClose)
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        Button("Export video", action: onStartExport)
          .buttonStyle(AccentButtonStyle(compact: true))
      }
      .padding(.top, 8)
    }
  }

  private func progressBody(progress: Double) -> some View {
    VStack(spacing: 18) {
      HStack {
        Text("Rendering video")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
        Spacer()
        Text("\(Int((progress * 100).rounded()))%")
          .font(.system(size: 14, weight: .semibold).monospacedDigit())
          .foregroundStyle(AppTheme.accent)
      }

      ProgressView(value: progress, total: 1.0)
        .tint(AppTheme.accent)

      Text("\(fileName).\(request.format.fileExtension) · \(request.displayName)")
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)

      Button("Cancel export", action: onCancelExport)
        .buttonStyle(StudioSecondaryButtonStyle(compact: true))
    }
    .padding(.vertical, 16)
  }

  private func finishedBody(result: ExportResult) -> some View {
    VStack(spacing: 16) {
      Image(systemName: "checkmark.circle.fill")
        .font(.system(size: 40))
        .foregroundStyle(AppTheme.accent)

      Text("Your video is ready")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)

      let mb = Double(result.fileSizeBytes) / (1024 * 1024)
      Text("\(result.outputURL.lastPathComponent) · \(String(format: "%.1f MB", mb))\(result.wasCached ? " (cached)" : "")")
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)

      VStack(spacing: 8) {
        Button {
          NSWorkspace.shared.open(result.outputURL)
        } label: {
          Label("Play video", systemImage: "play.fill")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(AccentButtonStyle())

        Button {
          NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
        } label: {
          Label("Show in Finder", systemImage: "folder")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(StudioSecondaryButtonStyle())

        Button("Back to recordings", action: onBackToLibrary)
          .buttonStyle(StudioSecondaryButtonStyle())
          .frame(maxWidth: .infinity)
      }
      .frame(maxWidth: 260)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 10)
  }

  private func failedBody(message: String) -> some View {
    VStack(spacing: 14) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.system(size: 36))
        .foregroundStyle(AppTheme.warning)
      Text(message)
        .font(.system(size: 13))
        .foregroundStyle(AppTheme.textSecondary)
        .multilineTextAlignment(.center)
      HStack(spacing: 10) {
        Button("Close", action: onClose)
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        Button("Retry export", action: onStartExport)
          .buttonStyle(AccentButtonStyle(compact: true))
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
  }
}
