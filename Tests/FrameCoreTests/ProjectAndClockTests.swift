import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("M3 Project Package & Shared Session Clock")
struct ProjectAndClockTests {

  @Test("ProjectPackage saves and loads versioned manifests atomically with relative paths and crash recovery sentinel")
  func projectManifestRoundTripAndRecovery() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-M3Pkg-\(UUID().uuidString)", isDirectory: true)
    let pkgURL = tempDir.appendingPathComponent("Demo Take.afstudio", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let package = ProjectPackage(rootURL: pkgURL)
    try package.markRecordingInProgress()
    #expect(package.isInterruptedRecording)

    let display = DisplayDescriptor(
      id: 1,
      name: "Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )
    let snapshot = CaptureSnapshot(
      canvas: CGSize(width: 1080, height: 1920),
      orientation: .vertical,
      screenFraction: 0.60,
      cameraEnabled: true,
      display: display,
      guide: CGRect(x: 315, y: 38, width: 810, height: 864),
      sourceRect: CGRect(x: 315, y: 38, width: 810, height: 864),
      captureScale: 2.0,
      fps: 30,
      durationSeconds: 12.5,
      pauses: [PauseRange(startSeconds: 4.0, endSeconds: 6.5)]
    )
    var manifest = ProjectManifest(
      title: "Demo Take",
      capture: snapshot,
      tracks: ProjectTracks(
        screenRelativePath: "media/screen.mov",
        cameraRelativePath: "media/camera.mov",
        microphoneRelativePath: "media/mic.m4a",
        systemAudioRelativePath: nil
      )
    )
    try package.saveManifest(manifest)
    package.clearRecordingInProgress()
    #expect(!package.isInterruptedRecording)

    let loaded = try package.loadManifest()
    #expect(loaded.schemaVersion == ProjectManifest.currentSchemaVersion)
    #expect(loaded.title == "Demo Take")
    #expect(loaded.capture == snapshot)
    #expect(loaded.tracks.screenRelativePath == "media/screen.mov")
    #expect(loaded.tracks.cameraRelativePath == "media/camera.mov")

    // Unique export URLs never silently overwrite existing exports.
    let firstExport = try package.uniqueExportURL(baseName: "Demo Take", fileExtension: "mp4")
    try Data("v1".utf8).write(to: firstExport)
    let secondExport = try package.uniqueExportURL(baseName: "Demo Take", fileExtension: "mp4")
    #expect(firstExport != secondExport)
    #expect(secondExport.lastPathComponent == "Demo Take (2).mp4")

    // Revision bumping updates revision for cache invalidation.
    let oldRev = manifest.revision
    manifest.bumpRevision()
    #expect(manifest.revision == oldRev + 1)

    let listed = ProjectPackage.listProjects(in: tempDir)
    #expect(listed.count == 1)
    #expect(listed.first?.rootURL.lastPathComponent == "Demo Take.afstudio")
  }

  @Test("SessionClock subtracts identical pause intervals across all tracks and drops paused samples")
  func sessionClockPauseSubtraction() {
    var clock = SessionClock()
    clock.begin(at: 100.0)

    #expect(clock.recordingTime(for: 99.5) == nil)
    #expect(abs((clock.recordingTime(for: 100.0) ?? -1) - 0.0) < 1e-9)
    #expect(abs((clock.recordingTime(for: 105.0) ?? -1) - 5.0) < 1e-9)

    // First pause: 105.0 ... 108.0 (3 seconds).
    clock.pause(at: 105.0)
    #expect(clock.isPaused)
    #expect(clock.recordingTime(for: 106.0) == nil)
    clock.resume(at: 108.0)
    #expect(!clock.isPaused)
    #expect(clock.recordingTime(for: 106.5) == nil)
    #expect(abs((clock.recordingTime(for: 108.0) ?? -1) - 5.0) < 1e-9)
    #expect(abs((clock.recordingTime(for: 110.5) ?? -1) - 7.5) < 1e-9)

    // Second pause: 112.0 ... 114.5 (2.5 seconds).
    clock.pause(at: 112.0)
    clock.resume(at: 114.5)
    #expect(abs(clock.totalPausedDuration - 5.5) < 1e-9)
    #expect(abs((clock.recordingTime(for: 120.0) ?? -1) - 14.5) < 1e-9)
  }

  @Test("CaptureHealthReport and AVSyncMeasurement enforce release criteria thresholds")
  func healthAndSyncThresholds() {
    let healthy = CaptureHealthReport(capturedFrames: 18_000, droppedFrames: 5, staticIdleIntervals: 400, maxQueueDepth: 2)
    #expect(healthy.meetsDropTarget) // 0.027% < 0.1%
    #expect(!healthy.isOverloaded)

    let overloaded = CaptureHealthReport(capturedFrames: 900, droppedFrames: 40, maxQueueDepth: 9)
    #expect(!overloaded.meetsDropTarget)
    #expect(overloaded.isOverloaded)

    let tightSync = AVSyncMeasurement(startErrorSeconds: 0.008, middleErrorSeconds: -0.014, endErrorSeconds: 0.019)
    #expect(tightSync.withinOneFrameAt30FPS)

    let driftedSync = AVSyncMeasurement(startErrorSeconds: 0.005, middleErrorSeconds: 0.020, endErrorSeconds: 0.045)
    #expect(!driftedSync.withinOneFrameAt30FPS)
  }
}
