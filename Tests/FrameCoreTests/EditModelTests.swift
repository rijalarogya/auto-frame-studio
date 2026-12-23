import Foundation
import FrameCore
import Testing

@Suite("M5 Edit Timeline, Time Mapping & Undo/Redo")
struct EditModelTests {

  @Test("Split, trim, and ripple delete keep source/output time map, clicks, and zooms aligned")
  func splitTrimAndRippleDelete() throws {
    var timeline = EditTimeline(sourceDuration: 10.0)
    #expect(abs(timeline.outputDuration - 10.0) < 1e-9)

    // Split at 3.0s and 6.0s -> [0..3], [3..6], [6..10].
    let split1 = timeline.split(atOutputTime: 3.0)
    let split2 = timeline.split(atOutputTime: 6.0)
    #expect(split1)
    #expect(split2)
    #expect(timeline.segments.count == 3)

    // Ripple delete the middle segment [3..6] -> remaining output duration is 7.0s.
    let middleID = timeline.segments[1].id
    let deleted = timeline.rippleDelete(segmentID: middleID)
    #expect(deleted)
    #expect(timeline.segments.count == 2)
    #expect(abs(timeline.outputDuration - 7.0) < 1e-9)

    // Verify bidirectional time mapping across the cut.
    #expect(abs((timeline.sourceTime(forOutputTime: 2.0) ?? -1) - 2.0) < 1e-9)
    #expect(abs((timeline.sourceTime(forOutputTime: 4.5) ?? -1) - 7.5) < 1e-9)
    #expect(timeline.outputTime(forSourceTime: 4.5) == nil) // inside cut
    #expect(abs((timeline.outputTime(forSourceTime: 8.0) ?? -1) - 5.0) < 1e-9)

    // Verify clicks & zooms stay synchronized with the ripple cut.
    let sourceClicks = [
      ClickEvent(timestamp: 1.5, normalizedX: 0.2, normalizedY: 0.2),
      ClickEvent(timestamp: 4.5, normalizedX: 0.5, normalizedY: 0.5), // deleted
      ClickEvent(timestamp: 8.0, normalizedX: 0.8, normalizedY: 0.8), // shifts to 5.0
    ]
    let mappedClicks = timeline.mappedClicks(from: sourceClicks)
    #expect(mappedClicks.count == 2)
    #expect(abs(mappedClicks[0].timestamp - 1.5) < 1e-9)
    #expect(abs(mappedClicks[1].timestamp - 5.0) < 1e-9)

    let sourceZooms = [
      ZoomSegment(startTime: 1.0, endTime: 2.0, strength: 1.6, focusX: 0.2, focusY: 0.2),
      ZoomSegment(startTime: 4.0, endTime: 5.0, strength: 1.8, focusX: 0.5, focusY: 0.5),
      ZoomSegment(startTime: 7.5, endTime: 9.0, strength: 2.0, focusX: 0.8, focusY: 0.8),
    ]
    let mappedZooms = timeline.mappedZoomSegments(from: sourceZooms)
    #expect(mappedZooms.count == 2)
    #expect(abs(mappedZooms[0].startTime - 1.0) < 1e-9)
    #expect(abs(mappedZooms[1].startTime - 4.5) < 1e-9)
    #expect(abs(mappedZooms[1].endTime - 6.0) < 1e-9)

    // Trim first segment start from 0.0 -> 0.5s.
    let trimmed = timeline.trim(segmentID: timeline.segments[0].id, newStart: 0.5, newEnd: 3.0)
    #expect(trimmed)
    #expect(abs(timeline.outputDuration - 6.5) < 1e-9)
  }

  @Test("UndoHistory restores and reapplies timeline edits cleanly")
  func undoRedoStack() {
    let initial = EditTimeline(sourceDuration: 8.0)
    var history = UndoHistory(initial: initial)
    #expect(!history.canUndo)
    #expect(!history.canRedo)

    var cut1 = history.current
    let didCut1 = cut1.rippleDelete(outputStart: 2.0, outputEnd: 4.0)
    #expect(didCut1)
    history.commit(cut1)
    #expect(history.canUndo)
    #expect(abs(history.current.outputDuration - 6.0) < 1e-9)

    var cut2 = history.current
    let didCut2 = cut2.rippleDelete(outputStart: 1.0, outputEnd: 2.0)
    #expect(didCut2)
    history.commit(cut2)
    #expect(abs(history.current.outputDuration - 5.0) < 1e-9)

    history.undo()
    #expect(abs(history.current.outputDuration - 6.0) < 1e-9)
    #expect(history.canRedo)

    history.undo()
    #expect(abs(history.current.outputDuration - 8.0) < 1e-9)
    #expect(!history.canUndo)

    history.redo()
    #expect(abs(history.current.outputDuration - 6.0) < 1e-9)
  }

  @Test("UndoHistory replaceCurrent coalesces continuous slider updates into one undo step")
  func undoHistoryCoalesceSliderDrag() {
    var history = UndoHistory(initial: 1.0)
    history.commit(1.1)
    history.replaceCurrent(1.25)
    history.replaceCurrent(1.5)
    history.replaceCurrent(2.0)

    #expect(history.current == 2.0)
    #expect(history.canUndo)

    // One undo returns directly to the pre-drag value rather than stepping through 1.5/1.25/1.1.
    history.undo()
    #expect(history.current == 1.0)
    #expect(!history.canUndo)

    history.redo()
    #expect(history.current == 2.0)
  }

  @Test("ProjectPackage uniqueExportURL sanitizes slashes, colons, and leading dots")
  func exportFilenameSanitization() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("afs-export-name-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let pkg = ProjectPackage(rootURL: dir)

    let hiddenAttempt = try pkg.uniqueExportURL(baseName: " ... ", fileExtension: "mp4")
    #expect(hiddenAttempt.lastPathComponent == "Export.mp4")

    let slashAttempt = try pkg.uniqueExportURL(baseName: "../demo:v1/final", fileExtension: "mp4")
    #expect(slashAttempt.deletingLastPathComponent().standardizedFileURL == pkg.exportsDirectoryURL.standardizedFileURL)
    #expect(!slashAttempt.lastPathComponent.hasPrefix("."))
    #expect(!slashAttempt.lastPathComponent.contains("/"))
    #expect(!slashAttempt.lastPathComponent.contains(":"))
  }
}
