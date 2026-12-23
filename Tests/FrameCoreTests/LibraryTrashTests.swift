import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("Recordings Library Multi-Select & Safe Trash")
struct LibraryTrashTests {

  private func makeTempDir(prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("AutoFrameStudio-\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func makeSyntheticPackage(in libraryURL: URL, folderName: String, title: String) throws -> ProjectPackage {
    let pkgURL = libraryURL.appendingPathComponent("\(folderName).afstudio", isDirectory: true)
    let pkg = ProjectPackage(rootURL: pkgURL)
    let display = DisplayDescriptor(
      id: 1,
      name: "Synthetic Display",
      bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
      visibleBounds: CGRect(x: 0, y: 36, width: 1440, height: 864),
      scale: 2.0,
      isPrimary: true
    )
    let snapshot = CaptureSnapshot(
      canvas: CGSize(width: 1080, height: 1920),
      orientation: .vertical,
      screenFraction: 0.60,
      cameraEnabled: true,
      display: display,
      guide: CGRect(x: 200, y: 36, width: 810, height: 864),
      sourceRect: CGRect(x: 200, y: 36, width: 810, height: 864),
      captureScale: 2.0,
      fps: 30,
      durationSeconds: 4.0
    )
    let manifest = ProjectManifest(
      title: title,
      capture: snapshot,
      tracks: ProjectTracks(screenRelativePath: "media/screen.mov")
    )
    try pkg.saveManifest(manifest)
    return pkg
  }

  private func makeMockTrashMover(trashDir: URL, failingNames: Set<String> = []) -> (URL) throws -> URL? {
    { url in
      if failingNames.contains(url.lastPathComponent) {
        throw NSError(
          domain: NSCocoaErrorDomain,
          code: NSFileWriteNoPermissionError,
          userInfo: [NSLocalizedDescriptionKey: "Permission denied"]
        )
      }
      try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
      let dest = trashDir.appendingPathComponent(url.lastPathComponent, isDirectory: true)
      try FileManager.default.moveItem(at: url, to: dest)
      return dest
    }
  }

  @Test("Trashing one selected package moves only that .afstudio bundle and leaves siblings untouched")
  func singleSelectedPackageMovedToTrashLeavesSiblingsUntouched() throws {
    let root = try makeTempDir(prefix: "SingleTrash")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = root.appendingPathComponent("Library", isDirectory: true)
    let mockTrash = root.appendingPathComponent("MockTrash", isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

    let pkgA = try makeSyntheticPackage(in: library, folderName: "Take A", title: "Take A")
    let pkgB = try makeSyntheticPackage(in: library, folderName: "Take B", title: "Take B")
    let pkgC = try makeSyntheticPackage(in: library, folderName: "Take C", title: "Take C")

    let noteFile = library.appendingPathComponent("notes.txt")
    try Data("keep me".utf8).write(to: noteFile)
    let siblingFolder = library.appendingPathComponent("Exports", isDirectory: true)
    try FileManager.default.createDirectory(at: siblingFolder, withIntermediateDirectories: true)

    let result = ProjectPackage.trashProjects([pkgB], in: library, trashItem: makeMockTrashMover(trashDir: mockTrash))

    #expect(result.failures.isEmpty)
    #expect(result.trashedURLs == [pkgB.canonicalID])
    #expect(!FileManager.default.fileExists(atPath: pkgB.rootURL.path))
    #expect(FileManager.default.fileExists(atPath: mockTrash.appendingPathComponent("Take B.afstudio").path))
    #expect(FileManager.default.fileExists(atPath: pkgA.rootURL.path))
    #expect(FileManager.default.fileExists(atPath: pkgC.rootURL.path))
    #expect(FileManager.default.fileExists(atPath: noteFile.path))
    #expect(FileManager.default.fileExists(atPath: siblingFolder.path))

    let remaining = Set(ProjectPackage.listProjects(in: library).map(\.canonicalID))
    #expect(remaining == Set([pkgA.canonicalID, pkgC.canonicalID]))
  }

  @Test("Multi-select trash moves only selected packages and deduplicates repeated or differently-slashed URLs")
  func multiSelectTrashMovesOnlySelectedAndDeduplicates() throws {
    let root = try makeTempDir(prefix: "MultiTrash")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = root.appendingPathComponent("Library", isDirectory: true)
    let mockTrash = root.appendingPathComponent("MockTrash", isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

    let pkg1 = try makeSyntheticPackage(in: library, folderName: "Take 1", title: "Take 1")
    let pkg2 = try makeSyntheticPackage(in: library, folderName: "Take 2", title: "Take 2")
    let pkg3 = try makeSyntheticPackage(in: library, folderName: "Take 3", title: "Take 3")
    let pkg4 = try makeSyntheticPackage(in: library, folderName: "Take 4", title: "Take 4")

    let pkg1WithoutSlash = ProjectPackage(rootURL: URL(fileURLWithPath: pkg1.rootURL.path, isDirectory: false))
    var trashCalls: [String] = []
    let mover = makeMockTrashMover(trashDir: mockTrash)
    let result = ProjectPackage.trashProjects(
      [pkg1, pkg1WithoutSlash, pkg3],
      in: library,
      trashItem: { url in
        trashCalls.append(url.lastPathComponent)
        return try mover(url)
      }
    )

    #expect(result.failures.isEmpty)
    #expect(trashCalls == ["Take 1.afstudio", "Take 3.afstudio"])
    #expect(result.trashedURLs == [pkg1.canonicalID, pkg3.canonicalID])

    let remaining = ProjectPackage.listProjects(in: library)
    #expect(Set(remaining.map(\.canonicalID)) == Set([pkg2.canonicalID, pkg4.canonicalID]))
    #expect(try pkg2.loadManifest().title == "Take 2")
    #expect(try pkg4.loadManifest().title == "Take 4")
  }

  @Test("Trash validation rejects non-.afstudio paths, outside paths, library root, symlinks, files, and missing items")
  func rejectsUnsafeAndInvalidTargets() throws {
    let root = try makeTempDir(prefix: "SafeValidation")
    defer { try? FileManager.default.removeItem(at: root) }
    // Even if the library folder itself happens to end in .afstudio, it must never be trashed.
    let library = root.appendingPathComponent("Library.afstudio", isDirectory: true)
    let outside = root.appendingPathComponent("Outside", isDirectory: true)
    let mockTrash = root.appendingPathComponent("MockTrash", isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

    let outsidePkg = try makeSyntheticPackage(in: outside, folderName: "Secret", title: "Secret")
    let nonPackageFolder = library.appendingPathComponent("NotAPackage", isDirectory: true)
    try FileManager.default.createDirectory(at: nonPackageFolder, withIntermediateDirectories: true)

    let fakePackageFile = library.appendingPathComponent("NotADirectory.afstudio")
    try Data("regular file".utf8).write(to: fakePackageFile)

    let symlinkPkg = library.appendingPathComponent("Symlink.afstudio")
    try FileManager.default.createSymbolicLink(at: symlinkPkg, withDestinationURL: outsidePkg.rootURL)

    let traversalURL = library
      .appendingPathComponent("..", isDirectory: true)
      .appendingPathComponent("Outside", isDirectory: true)
      .appendingPathComponent("Secret.afstudio", isDirectory: true)
    let missingURL = library.appendingPathComponent("Missing.afstudio", isDirectory: true)

    var invokedCount = 0
    let result = ProjectPackage.trashProjects(
      [
        ProjectPackage(rootURL: nonPackageFolder),
        ProjectPackage(rootURL: fakePackageFile),
        ProjectPackage(rootURL: symlinkPkg),
        ProjectPackage(rootURL: outsidePkg.rootURL),
        ProjectPackage(rootURL: traversalURL),
        ProjectPackage(rootURL: library),
        ProjectPackage(rootURL: missingURL),
      ],
      in: library,
      trashItem: { url in
        invokedCount += 1
        return try makeMockTrashMover(trashDir: mockTrash)(url)
      }
    )

    #expect(invokedCount == 0)
    #expect(result.trashedURLs.isEmpty)
    #expect(result.failures.count >= 6)
    #expect(FileManager.default.fileExists(atPath: outsidePkg.rootURL.path))
    #expect(FileManager.default.fileExists(atPath: nonPackageFolder.path))
    #expect(FileManager.default.fileExists(atPath: fakePackageFile.path))
    #expect((try? FileManager.default.attributesOfItem(atPath: symlinkPkg.path)) != nil)
    #expect(FileManager.default.fileExists(atPath: library.path))
  }

  @Test("Partial failure continues remaining packages, formats clear error message, and keeps only failed item selected")
  func partialFailureHandlingAndSelectionReconciliation() throws {
    let root = try makeTempDir(prefix: "PartialFailure")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = root.appendingPathComponent("Library", isDirectory: true)
    let mockTrash = root.appendingPathComponent("MockTrash", isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

    let alpha = try makeSyntheticPackage(in: library, folderName: "Alpha", title: "Alpha Demo")
    let beta = try makeSyntheticPackage(in: library, folderName: "Beta", title: "Beta Locked")
    let gamma = try makeSyntheticPackage(in: library, folderName: "Gamma", title: "Gamma Take")

    var selection = LibrarySelectionState()
    selection.toggleSelectAll(visibleIDs: [alpha.canonicalID, beta.canonicalID, gamma.canonicalID])
    #expect(selection.isSelecting)
    #expect(selection.selectedIDs.count == 3)

    let result = ProjectPackage.trashProjects(
      [alpha, beta, gamma],
      in: library,
      trashItem: makeMockTrashMover(trashDir: mockTrash, failingNames: ["Beta.afstudio"])
    )

    #expect(result.trashedURLs == [alpha.canonicalID, gamma.canonicalID])
    #expect(result.failures.count == 1)
    #expect(result.failures.first?.packageURL == beta.canonicalID)

    let remaining = ProjectPackage.listProjects(in: library)
    #expect(remaining.map(\.canonicalID) == [beta.canonicalID])

    selection.applyTrashResult(result, remainingIDs: Set(remaining.map(\.canonicalID)))
    #expect(selection.isSelecting)
    #expect(selection.selectedIDs == Set([beta.canonicalID]))

    let errorText = try #require(
      result.errorMessage(titlesByURL: [
        alpha.canonicalID: "Alpha Demo",
        beta.canonicalID: "Beta Locked",
        gamma.canonicalID: "Gamma Take",
      ])
    )
    #expect(errorText.contains("Moved 2 recordings to Trash"))
    #expect(errorText.contains("Beta Locked"))
    #expect(errorText.contains("Permission denied"))
  }

  @Test("Selection state preserves single-click open outside selection and supports full multi-select lifecycle")
  func selectionStateLifecycleAndSingleClickOpen() {
    let a = URL(fileURLWithPath: "/tmp/lib/TakeA.afstudio", isDirectory: true)
    let aNoSlash = URL(fileURLWithPath: "/tmp/lib/TakeA.afstudio", isDirectory: false)
    let b = URL(fileURLWithPath: "/tmp/lib/TakeB.afstudio", isDirectory: true)
    let c = URL(fileURLWithPath: "/tmp/lib/TakeC.afstudio", isDirectory: true)

    var state = LibrarySelectionState()
    #expect(!state.isSelecting)
    #expect(state.handleCardTap(a) == .open(LibrarySelectionState.normalize(a)))
    #expect(!state.isSelecting)

    // Clicking a card's selection checkbox enters selection mode without opening.
    #expect(state.toggle(aNoSlash) == true)
    #expect(state.isSelecting)
    #expect(state.isSelected(a))

    // Inside selection mode, tapping another card selects it instead of opening.
    #expect(state.handleCardTap(b) == .toggledSelection(isSelected: true))
    #expect(state.selectedIDs.count == 2)

    // Select all / deselect all operates cleanly on visible items.
    #expect(!state.areAllSelected(visibleIDs: [a, b, c]))
    state.toggleSelectAll(visibleIDs: [a, b, c])
    #expect(state.areAllSelected(visibleIDs: [a, b, c]))
    state.toggleSelectAll(visibleIDs: [a, b, c])
    #expect(state.selectedIDs.isEmpty)
    #expect(state.isSelecting)

    // Exiting selection mode restores single-click open.
    state.toggle(c)
    state.exitSelectionMode()
    #expect(!state.isSelecting)
    #expect(state.selectedIDs.isEmpty)
    #expect(state.handleCardTap(c) == .open(LibrarySelectionState.normalize(c)))

    // Reconciling against an empty library exits selection mode cleanly.
    state.toggle(a)
    state.reconcile(validIDs: [])
    #expect(!state.isSelecting)
    #expect(state.selectedIDs.isEmpty)
  }

  @Test("Existing sample-titled projects remain readable and unaffected unless explicitly selected")
  func existingSampleProjectsPreserved() throws {
    let root = try makeTempDir(prefix: "ExistingSamples")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = root.appendingPathComponent("Library", isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

    let samplePkg = try makeSyntheticPackage(
      in: library,
      folderName: "Sample Portrait Take 1700000000",
      title: "Sample Portrait Take"
    )
    let listed = ProjectPackage.listProjects(in: library)
    #expect(listed.map(\.canonicalID) == [samplePkg.canonicalID])
    #expect(try listed.first?.loadManifest().title == "Sample Portrait Take")
  }

  @Test("Confirmation copy clearly states single and multi-item Trash actions")
  func confirmationCopyFormatting() {
    #expect(LibraryConfirmationCopy.title(for: ["Demo Take"]) == "Move “Demo Take” to Trash?")
    #expect(LibraryConfirmationCopy.actionLabel(count: 1) == "Move to Trash")
    let singleMsg = LibraryConfirmationCopy.message(for: [(title: "Demo Take", packageName: "Demo Take.afstudio")])
    #expect(singleMsg.contains("Demo Take.afstudio"))
    #expect(singleMsg.contains("macOS Trash"))

    #expect(LibraryConfirmationCopy.title(for: ["A", "B", "C"]) == "Move 3 recordings to Trash?")
    #expect(LibraryConfirmationCopy.actionLabel(count: 3) == "Move 3 to Trash")
    let many = (1...6).map { (title: "Take \($0)", packageName: "Take \($0).afstudio") }
    let multiMsg = LibraryConfirmationCopy.message(for: many)
    #expect(multiMsg.contains("6 selected .afstudio"))
    #expect(multiMsg.contains("and 2 more"))
  }
}
