import Foundation

private func normalizedPackageURL(_ url: URL) -> URL {
  guard url.isFileURL else { return url }
  return URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
}

public struct LibraryTrashFailure: Equatable, Sendable {
  public let packageURL: URL
  public let reason: String

  public init(packageURL: URL, reason: String) {
    self.packageURL = normalizedPackageURL(packageURL)
    self.reason = reason
  }
}

public struct LibraryTrashResult: Equatable, Sendable {
  public let trashedURLs: [URL]
  public let failures: [LibraryTrashFailure]

  public init(trashedURLs: [URL] = [], failures: [LibraryTrashFailure] = []) {
    self.trashedURLs = trashedURLs.map(normalizedPackageURL)
    self.failures = failures
  }

  public var hasFailures: Bool { !failures.isEmpty }

  public func errorMessage(titlesByURL: [URL: String] = [:]) -> String? {
    guard !failures.isEmpty else { return nil }

    let normalizedTitles = Dictionary(
      titlesByURL.map { (normalizedPackageURL($0.key), $0.value) },
      uniquingKeysWith: { first, _ in first }
    )

    func displayName(for url: URL) -> String {
      let key = normalizedPackageURL(url)
      if let title = normalizedTitles[key], !title.isEmpty {
        return title
      }
      return key.deletingPathExtension().lastPathComponent
    }

    let movedPrefix: String
    if trashedURLs.isEmpty {
      movedPrefix = ""
    } else if trashedURLs.count == 1 {
      movedPrefix = "Moved 1 recording to Trash, but "
    } else {
      movedPrefix = "Moved \(trashedURLs.count) recordings to Trash, but "
    }

    if failures.count == 1, let first = failures.first {
      let name = displayName(for: first.packageURL)
      if movedPrefix.isEmpty {
        return "Could not move “\(name)” to Trash: \(first.reason)"
      }
      return "\(movedPrefix)could not move “\(name)”: \(first.reason)"
    }

    let details = failures.prefix(3).map { failure in
      "• \(displayName(for: failure.packageURL)): \(failure.reason)"
    }.joined(separator: "\n")
    let remainder = failures.count > 3 ? "\n• and \(failures.count - 3) more" : ""
    if movedPrefix.isEmpty {
      return "Could not move \(failures.count) recordings to Trash:\n\(details)\(remainder)"
    }
    return "\(movedPrefix)could not move \(failures.count) recordings:\n\(details)\(remainder)"
  }
}

public enum LibraryConfirmationCopy {
  public static func title(for titles: [String]) -> String {
    if titles.count == 1, let title = titles.first {
      return "Move “\(title)” to Trash?"
    }
    return "Move \(titles.count) recordings to Trash?"
  }

  public static func actionLabel(count: Int) -> String {
    count <= 1 ? "Move to Trash" : "Move \(count) to Trash"
  }

  public static func message(for items: [(title: String, packageName: String)]) -> String {
    guard !items.isEmpty else { return "" }
    if items.count == 1, let item = items.first {
      return "Only the selected recording package “\(item.packageName)” will be moved to the macOS Trash. This includes its original tracks and any exports inside the package. You can restore it from Trash later."
    }
    let listed = items.prefix(4).map { "• \($0.title)" }.joined(separator: "\n")
    let extra = items.count > 4 ? "\n• and \(items.count - 4) more" : ""
    return "Only these \(items.count) selected .afstudio recording packages will be moved to the macOS Trash:\n\n\(listed)\(extra)\n\nThis includes original tracks and any exports inside the packages. You can restore them from Trash later."
  }
}

public struct LibrarySelectionState: Equatable, Sendable {
  public enum CardTapAction: Equatable, Sendable {
    case open(URL)
    case toggledSelection(isSelected: Bool)
  }

  public var isSelecting: Bool
  public var selectedIDs: Set<URL>

  public init(isSelecting: Bool = false, selectedIDs: Set<URL> = []) {
    self.isSelecting = isSelecting
    self.selectedIDs = Set(selectedIDs.map(normalizedPackageURL))
  }

  public static func normalize(_ id: URL) -> URL {
    normalizedPackageURL(id)
  }

  public func isSelected(_ id: URL) -> Bool {
    selectedIDs.contains(normalizedPackageURL(id))
  }

  public mutating func enterSelectionMode() {
    isSelecting = true
  }

  public mutating func exitSelectionMode() {
    isSelecting = false
    selectedIDs.removeAll()
  }

  public mutating func resetForLibraryChange() {
    exitSelectionMode()
  }

  public mutating func handleCardTap(_ id: URL) -> CardTapAction {
    let normalized = normalizedPackageURL(id)
    if isSelecting {
      return .toggledSelection(isSelected: toggle(normalized))
    }
    return .open(normalized)
  }

  @discardableResult
  public mutating func toggle(_ id: URL) -> Bool {
    let normalized = normalizedPackageURL(id)
    isSelecting = true
    if selectedIDs.contains(normalized) {
      selectedIDs.remove(normalized)
      return false
    } else {
      selectedIDs.insert(normalized)
      return true
    }
  }

  public func areAllSelected(visibleIDs: [URL]) -> Bool {
    guard !visibleIDs.isEmpty else { return false }
    return visibleIDs.allSatisfy { selectedIDs.contains(normalizedPackageURL($0)) }
  }

  public mutating func toggleSelectAll(visibleIDs: [URL]) {
    guard !visibleIDs.isEmpty else { return }
    isSelecting = true
    let normalized = Set(visibleIDs.map(normalizedPackageURL))
    if areAllSelected(visibleIDs: visibleIDs) {
      selectedIDs.subtract(normalized)
    } else {
      selectedIDs.formUnion(normalized)
    }
  }

  public mutating func reconcile(validIDs: Set<URL>) {
    let normalized = Set(validIDs.map(normalizedPackageURL))
    selectedIDs.formIntersection(normalized)
    if normalized.isEmpty {
      isSelecting = false
    }
  }

  public mutating func applyTrashResult(_ result: LibraryTrashResult, remainingIDs: Set<URL>) {
    for url in result.trashedURLs {
      selectedIDs.remove(normalizedPackageURL(url))
    }
    let normalizedRemaining = Set(remainingIDs.map(normalizedPackageURL))
    selectedIDs.formIntersection(normalizedRemaining)
    if normalizedRemaining.isEmpty || selectedIDs.isEmpty {
      isSelecting = false
      selectedIDs.removeAll()
    } else {
      isSelecting = true
    }
  }
}

extension ProjectPackage {
  /// Canonical identifier for a package URL, independent of trailing directory slashes.
  public var canonicalID: URL {
    normalizedPackageURL(rootURL)
  }

  /// Default macOS Trash operation used by the Recordings library.
  public static func moveItemToTrash(_ url: URL) throws -> URL? {
    var resultingURL: NSURL?
    try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
    return resultingURL as URL?
  }

  /// Validates and moves ONLY selected `.afstudio` project packages that are direct children
  /// of `libraryURL` to macOS Trash, continuing across per-item failures and returning an exact summary.
  public static func trashProjects(
    _ packages: [ProjectPackage],
    in libraryURL: URL,
    trashItem: (URL) throws -> URL? = ProjectPackage.moveItemToTrash
  ) -> LibraryTrashResult {
    guard !packages.isEmpty else { return LibraryTrashResult() }
    guard libraryURL.isFileURL else {
      return LibraryTrashResult(
        failures: packages.map {
          LibraryTrashFailure(packageURL: $0.rootURL, reason: "Library folder is not a local directory.")
        }
      )
    }

    let fm = FileManager.default
    let canonicalLibrary = libraryURL.resolvingSymlinksInPath().standardizedFileURL
    var seenKeys = Set<String>()
    var trashedURLs: [URL] = []
    var failures: [LibraryTrashFailure] = []

    for pkg in packages {
      let rawURL = pkg.rootURL
      let normalized = normalizedPackageURL(rawURL)

      guard rawURL.isFileURL else {
        if seenKeys.insert("invalid:\(rawURL.absoluteString)").inserted {
          failures.append(LibraryTrashFailure(packageURL: rawURL, reason: "Selected recording is not a local file."))
        }
        continue
      }

      let name = normalized.lastPathComponent
      let hasExpectedExtension = normalized.pathExtension.lowercased() == ProjectPackage.fileExtension.lowercased()
      guard !name.isEmpty, name != ".", name != "..", hasExpectedExtension else {
        if seenKeys.insert("invalid:\(normalized.path)").inserted {
          failures.append(
            LibraryTrashFailure(
              packageURL: normalized,
              reason: "Only .\(ProjectPackage.fileExtension) recording packages can be moved to Trash."
            )
          )
        }
        continue
      }

      let parentCanonical = normalized.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
      guard parentCanonical == canonicalLibrary else {
        if seenKeys.insert("invalid:\(normalized.path)").inserted {
          failures.append(
            LibraryTrashFailure(
              packageURL: normalized,
              reason: "Selected recording is outside the current library folder."
            )
          )
        }
        continue
      }

      let candidateURL = canonicalLibrary.appendingPathComponent(name, isDirectory: true)
      guard candidateURL.standardizedFileURL.path != canonicalLibrary.path else {
        if seenKeys.insert("invalid:\(candidateURL.path)").inserted {
          failures.append(
            LibraryTrashFailure(
              packageURL: normalized,
              reason: "Cannot move the library folder itself to Trash."
            )
          )
        }
        continue
      }

      guard seenKeys.insert("target:\(candidateURL.path)").inserted else {
        continue
      }

      let attributes: [FileAttributeKey: Any]
      do {
        attributes = try fm.attributesOfItem(atPath: candidateURL.path)
      } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
        failures.append(LibraryTrashFailure(packageURL: normalized, reason: "Recording no longer exists."))
        continue
      } catch {
        failures.append(LibraryTrashFailure(packageURL: normalized, reason: error.localizedDescription))
        continue
      }

      let fileType = attributes[.type] as? FileAttributeType
      if fileType == .typeSymbolicLink {
        failures.append(LibraryTrashFailure(packageURL: normalized, reason: "Refusing to move a symbolic link to Trash."))
        continue
      }
      if fileType != .typeDirectory {
        failures.append(
          LibraryTrashFailure(
            packageURL: normalized,
            reason: "Selected item is not a .\(ProjectPackage.fileExtension) package folder."
          )
        )
        continue
      }

      do {
        _ = try trashItem(candidateURL)
        trashedURLs.append(normalized)
      } catch {
        failures.append(LibraryTrashFailure(packageURL: normalized, reason: error.localizedDescription))
      }
    }

    return LibraryTrashResult(trashedURLs: trashedURLs, failures: failures)
  }
}
