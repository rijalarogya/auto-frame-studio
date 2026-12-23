@preconcurrency import AVFoundation
import Foundation
import FrameCore
import Speech

public enum TranscriptionAvailability: Equatable, Sendable {
  case ready(localeIdentifier: String)
  case assetDownloadRequired(localeIdentifier: String)
  case unsupportedLocale(localeIdentifier: String)
  case unsupportedOS(reason: String)

  public var userMessage: String {
    switch self {
    case .ready(let id):
      "Local on-device speech model ready (\(id)). No audio leaves your Mac."
    case .assetDownloadRequired(let id):
      "On-device speech model for \(id) is not downloaded yet. Connect to download it, or add/import SRT subtitles offline."
    case .unsupportedLocale(let id):
      "Language \(id) is not supported for local transcription. Use manual captions or import an SRT file."
    case .unsupportedOS(let reason):
      reason
    }
  }
}

public enum LocalTranscriptionError: Error, Equatable, Sendable {
  case unavailable(TranscriptionAvailability)
  case audioFileMissing
  case failed(String)
}

/// Local on-device transcription wrapper gated behind macOS 26 availability (`SpeechAnalyzer` / `SpeechTranscriber`).
/// Never uploads audio; falls back cleanly to manual captions and SRT import/export when unavailable or offline.
public enum LocalTranscriber {
  /// Checks device, OS version, locale support, and downloaded asset state without starting a download.
  public static func checkAvailability(
    locale: Locale = Locale(identifier: "en_US"),
    offlineOnly: Bool = false
  ) async -> TranscriptionAvailability {
    if #available(macOS 26.0, *) {
      guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
        return .unsupportedLocale(localeIdentifier: locale.identifier)
      }
      let installed = await SpeechTranscriber.installedLocales
      let isInstalled = installed.contains { $0.identifier == supported.identifier }
      if isInstalled {
        return .ready(localeIdentifier: supported.identifier)
      }
      return .assetDownloadRequired(localeIdentifier: supported.identifier)
    } else {
      return .unsupportedOS(reason: "Automatic local transcription requires macOS 26+. Manual captions and SRT import/export are available.")
    }
  }

  /// Transcribes a local audio file completely on-device using `SpeechAnalyzer` + `SpeechTranscriber` on macOS 26+.
  /// If offline without a downloaded model or on macOS 15–25, throws `.unavailable` cleanly so UI offers SRT / manual editing.
  public static func transcribe(
    audioURL: URL,
    locale: Locale = Locale(identifier: "en_US"),
    removeFillerWords: Bool = false,
    allowModelDownload: Bool = false
  ) async throws -> SubtitleTrack {
    guard FileManager.default.fileExists(atPath: audioURL.path) else {
      throw LocalTranscriptionError.audioFileMissing
    }
    let availability = await checkAvailability(locale: locale, offlineOnly: !allowModelDownload)
    if case .ready = availability {
      // Proceed on-device.
    } else if !allowModelDownload {
      throw LocalTranscriptionError.unavailable(availability)
    }

    if #available(macOS 26.0, *) {
      guard let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
        throw LocalTranscriptionError.unavailable(.unsupportedLocale(localeIdentifier: locale.identifier))
      }

      let transcriber = SpeechTranscriber(
        locale: supportedLocale,
        transcriptionOptions: [],
        reportingOptions: [],
        attributeOptions: [.audioTimeRange]
      )

      if allowModelDownload {
        if let downloader = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
          try await downloader.downloadAndInstall()
        }
      }

      let analyzer = SpeechAnalyzer(modules: [transcriber])
      let audioFile = try AVAudioFile(forReading: audioURL)

      async let collectedCues: [SubtitleCue] = {
        var cues: [SubtitleCue] = []
        for try await result in transcriber.results where result.isFinal {
          var text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
          if removeFillerWords {
            text = stripFillerWords(text)
          }
          guard !text.isEmpty else { continue }
          let range = result.range
          let start = CMTimeGetSeconds(range.start)
          let duration = CMTimeGetSeconds(range.duration)
          let end = max(start + 0.1, start + duration)
          var words: [SubtitleWord] = []
          for run in result.text.runs {
            guard let span = run.audioTimeRange, span.isValid, span.duration.seconds > 0 else { continue }
            let fragment = String(result.text[run.range].characters)
            let tokens = fragment.split(whereSeparator: { $0.isWhitespace })
            for (i, token) in tokens.enumerated() {
              if removeFillerWords && stripFillerWords(String(token)).isEmpty { continue }
              let step = span.duration.seconds / Double(tokens.count)
              words.append(SubtitleWord(text: String(token), startTime: span.start.seconds + Double(i) * step,
                                        endTime: span.start.seconds + Double(i + 1) * step))
            }
          }
          cues.append(SubtitleCue(startTime: start, endTime: end, text: text, words: words))
        }
        return cues
      }()

      if let lastTime = try await analyzer.analyzeSequence(from: audioFile) {
        try await analyzer.finalizeAndFinish(through: lastTime)
      } else {
        await analyzer.cancelAndFinishNow()
      }

      let finalCues = try await collectedCues
      return SubtitleTrack(languageCode: supportedLocale.identifier, cues: finalCues).paged()
    } else {
      throw LocalTranscriptionError.unavailable(availability)
    }
  }

  /// Helper that converts a `SubtitleTrack` cue at `time` into `SceneCompositor`'s `SubtitleOverlayFrame`.
  public static func overlayFrame(from track: SubtitleTrack, at time: Double) -> SubtitleOverlayFrame? {
    guard let cue = track.cue(at: time) else { return nil }
    let highlighted = track.style.highlightSpokenWord ? cue.activeWord(at: time) : nil
    return SubtitleOverlayFrame(
      text: cue.text,
      highlightedWord: highlighted,
      fontName: track.style.fontName,
      fontSize: track.style.fontSize,
      textColorHex: track.style.textColorHex,
      highlightColorHex: track.style.highlightColorHex,
      backgroundColorHex: track.style.backgroundColorHex ?? "#0D0E11",
      backgroundOpacity: track.style.backgroundOpacity ?? 0.78,
      textOpacity: track.style.textOpacity ?? 1,
      showBackground: track.style.showBackground,
      verticalPosition: track.style.verticalPosition
    )
  }

  public static func stripFillerWords(_ input: String) -> String {
    let fillers: Set<String> = ["um", "uh", "uhh", "umm", "er", "ah"]
    let tokens = input.split(separator: " ").filter { token in
      let cleaned = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
      return !fillers.contains(cleaned)
    }
    return tokens.joined(separator: " ")
  }
}
