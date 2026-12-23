import CoreGraphics
import Foundation

public struct SubtitleWord: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public var text: String
  public var startTime: Double
  public var endTime: Double

  public init(id: UUID = UUID(), text: String, startTime: Double, endTime: Double) {
    self.id = id
    self.text = text
    self.startTime = max(0, startTime)
    self.endTime = max(self.startTime, endTime)
  }
}

public struct SubtitleCue: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public var startTime: Double
  public var endTime: Double
  public var text: String
  public var words: [SubtitleWord]

  public init(
    id: UUID = UUID(),
    startTime: Double,
    endTime: Double,
    text: String,
    words: [SubtitleWord] = []
  ) {
    self.id = id
    self.startTime = max(0, startTime)
    self.endTime = max(self.startTime + 0.05, endTime)
    self.text = text
    self.words = words
  }

  public var duration: Double { max(0, endTime - startTime) }

  /// Returns the currently spoken word at `time` if word timings are present.
  public func activeWord(at time: Double) -> String? {
    words.first(where: { time >= $0.startTime && time < $0.endTime })?.text
  }
}

public struct SubtitleStyle: Codable, Equatable, Sendable {
  public var fontName: String
  public var fontSize: CGFloat
  public var textColorHex: String
  public var highlightColorHex: String
  public var highlightSpokenWord: Bool
  public var showBackground: Bool
  public var backgroundColorHex: String?
  public var backgroundOpacity: Double?
  public var textOpacity: Double?
  /// Vertical placement from top of canvas (`0.10...0.92`, default `0.80` lower third).
  public var verticalPosition: CGFloat

  public init(
    fontName: String = "HelveticaNeue-Bold",
    fontSize: CGFloat = 44,
    textColorHex: String = "#FFFFFF",
    highlightColorHex: String = "#C8E94A",
    highlightSpokenWord: Bool = true,
    showBackground: Bool = true,
    verticalPosition: CGFloat = 0.80
  ) {
    self.fontName = fontName
    self.fontSize = max(16, min(96, fontSize))
    self.textColorHex = textColorHex
    self.highlightColorHex = highlightColorHex
    self.highlightSpokenWord = highlightSpokenWord
    self.showBackground = showBackground
    self.verticalPosition = max(0.10, min(0.92, verticalPosition))
  }
}

public struct SubtitleTrack: Codable, Equatable, Sendable {
  public var languageCode: String
  public var cues: [SubtitleCue]
  public var style: SubtitleStyle

  public init(
    languageCode: String = "en-US",
    cues: [SubtitleCue] = [],
    style: SubtitleStyle = SubtitleStyle()
  ) {
    self.languageCode = languageCode
    self.cues = cues.sorted { $0.startTime < $1.startTime }
    self.style = style
  }

  /// Active cue at `time`.
  public func cue(at time: Double) -> SubtitleCue? {
    cues.first { time >= $0.startTime && time < $0.endTime }
  }

  /// Replaces a word inside a cue (updating both `text` and timed `words`).
  @discardableResult
  public mutating func replaceWord(in cueID: UUID, matching oldWord: String, with newWord: String) -> Bool {
    guard let idx = cues.firstIndex(where: { $0.id == cueID }) else { return false }
    guard cues[idx].text.contains(oldWord) else { return false }
    cues[idx].text = cues[idx].text.replacingOccurrences(of: oldWord, with: newWord)
    for wIdx in cues[idx].words.indices where cues[idx].words[wIdx].text == oldWord {
      cues[idx].words[wIdx].text = newWord
    }
    return true
  }

  /// Splits a cue into two cues at `splitTime`, dividing words proportionally if word timings are absent.
  @discardableResult
  public mutating func splitCue(id cueID: UUID, at splitTime: Double) -> Bool {
    guard let idx = cues.firstIndex(where: { $0.id == cueID }) else { return false }
    let cue = cues[idx]
    guard splitTime > cue.startTime + 0.05 && splitTime < cue.endTime - 0.05 else { return false }

    let leftText: String
    let rightText: String
    var leftWords: [SubtitleWord] = []
    var rightWords: [SubtitleWord] = []

    if !cue.words.isEmpty {
      leftWords = cue.words.filter { ($0.startTime + $0.endTime) / 2 < splitTime }
      rightWords = cue.words.filter { ($0.startTime + $0.endTime) / 2 >= splitTime }
      leftText = leftWords.map(\.text).joined(separator: " ")
      rightText = rightWords.map(\.text).joined(separator: " ")
    } else {
      let tokens = cue.text.split(separator: " ").map(String.init)
      if tokens.count >= 2 {
        let ratio = (splitTime - cue.startTime) / max(0.001, cue.duration)
        let splitIdx = max(1, min(tokens.count - 1, Int((Double(tokens.count) * ratio).rounded())))
        leftText = tokens[..<splitIdx].joined(separator: " ")
        rightText = tokens[splitIdx...].joined(separator: " ")
      } else {
        leftText = cue.text
        rightText = cue.text
      }
    }

    let first = SubtitleCue(startTime: cue.startTime, endTime: splitTime, text: leftText.isEmpty ? cue.text : leftText, words: leftWords)
    let second = SubtitleCue(startTime: splitTime, endTime: cue.endTime, text: rightText.isEmpty ? cue.text : rightText, words: rightWords)
    cues.replaceSubrange(idx...idx, with: [first, second])
    return true
  }

  /// Deletes all cues or cue portions overlapping `[start, end]`.
  public mutating func deleteRange(start: Double, end: Double) {
    guard end > start else { return }
    var updated: [SubtitleCue] = []
    for cue in cues {
      if cue.endTime <= start || cue.startTime >= end {
        updated.append(cue)
      } else if cue.startTime < start && cue.endTime > end {
        updated.append(SubtitleCue(startTime: cue.startTime, endTime: start, text: cue.text))
        updated.append(SubtitleCue(startTime: end, endTime: cue.endTime, text: cue.text))
      } else if cue.startTime < start {
        if start - cue.startTime > 0.05 {
          updated.append(SubtitleCue(id: cue.id, startTime: cue.startTime, endTime: start, text: cue.text))
        }
      } else if cue.endTime > end {
        if cue.endTime - end > 0.05 {
          updated.append(SubtitleCue(id: cue.id, startTime: end, endTime: cue.endTime, text: cue.text))
        }
      }
    }
    cues = updated.sorted { $0.startTime < $1.startTime }
  }

  /// Projects source-timed cues through an `EditTimeline` so cuts ripple-adjust captions identically
  /// across preview, burned-in MP4 export, and `.srt` export.
  public func mapped(through timeline: EditTimeline, voiceLayer: MediaLayer = .camera) -> SubtitleTrack {
    var mappedCues: [SubtitleCue] = []
    let clips = timeline.layers.clips(voiceLayer, in: timeline)
    var ranges: [(start: Double, end: Double, output: Double)] = []
    for clip in clips where !clip.audioSilent {
      if let last = ranges.last, abs(last.end - clip.sourceStart) < 0.000001 {
        ranges[ranges.count - 1].end = clip.sourceRange.upperBound
      } else { ranges.append((clip.sourceStart, clip.sourceRange.upperBound, clip.start)) }
    }
    for seg in ranges {
      for cue in cues {
        let overlapStart = max(seg.start, cue.startTime)
        let overlapEnd = min(seg.end, cue.endTime)
        if overlapEnd - overlapStart > 0.05 {
          let shift = seg.output - seg.start
          let mappedWords = cue.words.compactMap { w -> SubtitleWord? in
            let ws = max(seg.start, w.startTime)
            let we = min(seg.end, w.endTime)
            guard we > ws else { return nil }
            return SubtitleWord(id: w.id, text: w.text, startTime: ws + shift, endTime: we + shift)
          }
          if !cue.words.isEmpty && mappedWords.isEmpty { continue }
          mappedCues.append(
            SubtitleCue(
              id: cue.id,
              startTime: overlapStart + shift,
              endTime: overlapEnd + shift,
              text: mappedWords.isEmpty ? cue.text : mappedWords.map(\.text).joined(separator: " "),
              words: mappedWords
            )
          )
        }
      }
    }
    return SubtitleTrack(languageCode: languageCode, cues: mappedCues, style: style)
  }
}

/// Standards-compliant SubRip (`.srt`) serializer and parser.
public enum SRTCodec {
  public static func encode(_ cues: [SubtitleCue]) -> String {
    let sorted = cues.sorted { $0.startTime < $1.startTime }
    return sorted.enumerated().map { idx, cue in
      "\(idx + 1)\n\(formatTimestamp(cue.startTime)) --> \(formatTimestamp(cue.endTime))\n\(cue.text)"
    }.joined(separator: "\n\n") + (sorted.isEmpty ? "" : "\n")
  }

  public static func parse(_ raw: String) -> [SubtitleCue] {
    let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let blocks = normalized.components(separatedBy: "\n\n")
    var cues: [SubtitleCue] = []

    for block in blocks {
      let lines = block
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map { String($0).trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      guard lines.count >= 2 else { continue }

      let timingLineIndex = lines.firstIndex(where: { $0.contains("-->") })
      guard let tIdx = timingLineIndex, tIdx + 1 < lines.count else { continue }
      let parts = lines[tIdx].components(separatedBy: "-->")
      guard parts.count == 2,
        let start = parseTimestamp(parts[0].trimmingCharacters(in: .whitespaces)),
        let end = parseTimestamp(parts[1].trimmingCharacters(in: .whitespaces)),
        end > start
      else { continue }

      let text = lines[(tIdx + 1)...].joined(separator: "\n")
      cues.append(SubtitleCue(startTime: start, endTime: end, text: text))
    }

    return cues.sorted { $0.startTime < $1.startTime }
  }

  public static func formatTimestamp(_ seconds: Double) -> String {
    let totalMs = max(0, Int((seconds * 1000.0).rounded()))
    let hours = totalMs / 3_600_000
    let mins = (totalMs % 3_600_000) / 60_000
    let secs = (totalMs % 60_000) / 1000
    let ms = totalMs % 1000
    return String(format: "%02d:%02d:%02d,%03d", hours, mins, secs, ms)
  }

  public static func parseTimestamp(_ string: String) -> Double? {
    let clean = string.replacingOccurrences(of: ".", with: ",")
    let commaParts = clean.split(separator: ",")
    guard commaParts.count == 2, let ms = Double(commaParts[1]) else { return nil }
    let hms = commaParts[0].split(separator: ":")
    guard hms.count == 3,
      let h = Double(hms[0]),
      let m = Double(hms[1]),
      let s = Double(hms[2])
    else { return nil }
    return h * 3600.0 + m * 60.0 + s + ms / 1000.0
  }
}

extension ProjectManifest {
  public func loadSubtitles() -> SubtitleTrack {
    if let data = subtitlesJSON, let decoded = try? JSONDecoder().decode(SubtitleTrack.self, from: data) {
      return decoded
    }
    return SubtitleTrack()
  }

  public mutating func saveSubtitles(_ track: SubtitleTrack) {
    subtitlesJSON = try? JSONEncoder().encode(track)
    bumpRevision()
  }
}

extension SubtitleTrack {
  /// Use speech timings whenever available. For imported or manually rewritten
  /// lines distribute tokens only within their original cue.
  public func paged() -> Self {
    var pages: [SubtitleCue] = []
    for cue in cues.sorted(by: { $0.startTime < $1.startTime }) {
      let tokens = cue.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
      guard !tokens.isEmpty else { continue }
      let useTiming = cue.words.count == tokens.count && cue.words.allSatisfy {
        $0.startTime >= cue.startTime - 0.001 && $0.endTime <= cue.endTime + 0.001 && $0.endTime > $0.startTime
      } && zip(cue.words, cue.words.dropFirst()).allSatisfy { $0.startTime < $1.startTime }
      let step = cue.duration / Double(tokens.count)
      let words = tokens.enumerated().map { i, token -> SubtitleWord in
        if useTiming {
          var word = cue.words[i]
          word.text = token
          return word
        }
        return SubtitleWord(text: token, startTime: cue.startTime + Double(i) * step,
                            endTime: cue.startTime + Double(i + 1) * step)
      }
      var i = 0
      while i < words.count {
        var j = i + 1
        while j < min(i + 4, words.count) {
          let previous = words[j - 1]
          if words[j].startTime - previous.endTime > 0.46 ||
              previous.text.last.map({ ".!?。！？".contains($0) }) == true { break }
          j += 1
        }
        let part = Array(words[i..<j])
        let end = min(cue.endTime, words[j - 1].endTime + (useTiming ? 0.10 : 0))
        let text = part.map(\.text).joined(separator: " ")
        var page = SubtitleCue(id: i == 0 ? cue.id : words[i].id, startTime: words[i].startTime,
                               endTime: end, text: text, words: part)
        page.endTime = end
        pages.append(page)
        i = j
      }
    }
    pages.sort { $0.startTime < $1.startTime }
    for i in pages.indices.dropFirst() {
      pages[i-1].endTime = min(pages[i-1].endTime, pages[i].startTime)
    }
    return Self(languageCode: languageCode, cues: pages.filter { $0.duration > 0 }, style: style)
  }
}
