import AppKit
import FrameCore
import FrameEngine
import SwiftUI

struct LibraryItem: Identifiable, Sendable {
  let package: ProjectPackage
  let manifest: ProjectManifest
  let isInterrupted: Bool
  var id: URL { package.canonicalID }
}

/// Screen 01: Local recordings library showing `.afstudio` project packages.
struct RecordingsLibraryView: View {
  let libraryURL: URL
  let items: [LibraryItem]
  let onBackToSetup: () -> Void
  let onNewRecording: () -> Void
  let onOpenProject: (ProjectPackage) -> Void
  let onDeleteProjects: ([ProjectPackage]) -> LibraryTrashResult
  let onChooseLibraryFolder: () -> Void
  let onRefresh: () -> Void

  @State private var searchText = ""
  @State private var selection = LibrarySelectionState()
  @State private var hoveredID: URL?
  @State private var pendingDeletion: [LibraryItem] = []
  @State private var deletionError: String?
  @State private var statusBanner: String?

  private var filteredItems: [LibraryItem] {
    guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return items }
    return items.filter { $0.manifest.title.localizedCaseInsensitiveContains(searchText) }
  }

  private var selectedItems: [LibraryItem] {
    items.filter { selection.isSelected($0.id) }
  }

  private var visibleSelectedCount: Int {
    filteredItems.reduce(into: 0) { count, item in
      if selection.isSelected(item.id) { count += 1 }
    }
  }

  private var hiddenSelectedCount: Int {
    max(0, selectedItems.count - visibleSelectedCount)
  }

  private var allVisibleSelected: Bool {
    selection.areAllSelected(visibleIDs: filteredItems.map(\.id))
  }

  var body: some View {
    VStack(spacing: 0) {
      topBar
      Divider().overlay(AppTheme.border)

      if selection.isSelecting && !items.isEmpty {
        selectionActionBar.padding(.horizontal, 24).padding(.top, 12)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          headerBar

          if let banner = statusBanner {
            statusBannerView(banner)
          }

          if filteredItems.isEmpty {
            emptyState
          } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 320), spacing: 18)], spacing: 18) {
              ForEach(filteredItems) { item in
                projectCard(item)
              }
            }
          }
        }
        .padding(24)
      }
    }
    .background(AppTheme.windowBackground)
    .onAppear(perform: onRefresh)
    .onChange(of: items.map(\.id)) { _, validIDs in
      selection.reconcile(validIDs: Set(validIDs))
    }
    .onChange(of: libraryURL) { _, _ in
      selection.resetForLibraryChange()
      pendingDeletion = []
      statusBanner = nil
      deletionError = nil
    }
    .alert(
      LibraryConfirmationCopy.title(for: pendingDeletion.map(\.manifest.title)),
      isPresented: Binding(
        get: { !pendingDeletion.isEmpty },
        set: { if !$0 { pendingDeletion = [] } }
      )
    ) {
      Button("Cancel", role: .cancel) {
        pendingDeletion = []
      }
      Button(LibraryConfirmationCopy.actionLabel(count: pendingDeletion.count), role: .destructive) {
        performPendingDeletion()
      }
    } message: {
      Text(
        LibraryConfirmationCopy.message(
          for: pendingDeletion.map { (title: $0.manifest.title, packageName: $0.package.rootURL.lastPathComponent) }
        )
      )
    }
    .alert(
      "Could not move to Trash",
      isPresented: Binding(
        get: { deletionError != nil },
        set: { if !$0 { deletionError = nil } }
      )
    ) {
      Button("OK") { deletionError = nil }
    } message: {
      Text(deletionError ?? "")
    }
  }

  private var topBar: some View {
    HStack(spacing: 12) {
      Button(action: onBackToSetup) {
        Label("Back to recording setup", systemImage: "chevron.left")
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))

      Divider()
        .frame(height: 18)
        .overlay(AppTheme.border)

      HStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(AppTheme.accent)
          .frame(width: 14, height: 18)
        Text("Recordings")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
        if !items.isEmpty {
          Text("\(items.count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(AppTheme.surface))
        }
      }

      Spacer()

      if !items.isEmpty {
        if selection.isSelecting {
          Button("Done") {
            selection.exitSelectionMode()
          }
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        } else {
          Button {
            statusBanner = nil
            selection.enterSelectionMode()
          } label: {
            Label("Select", systemImage: "checkmark.circle")
          }
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          .help("Select recordings to move to Trash")
        }
      }

      Button(action: onNewRecording) {
        Label("New recording", systemImage: "plus")
      }
      .buttonStyle(AccentButtonStyle(compact: true))
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .background(AppTheme.sidebarBackground)
  }

  private var headerBar: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Recent recordings")
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
        Text(libraryURL.path)
          .font(.system(size: 11))
          .foregroundStyle(AppTheme.textMuted)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Spacer()
      TextField("Search recordings", text: $searchText)
        .textFieldStyle(.roundedBorder)
        .frame(width: 210)
      Button("Change folder", action: onChooseLibraryFolder)
        .buttonStyle(StudioSecondaryButtonStyle(compact: true))
      Button(action: onRefresh) {
        Image(systemName: "arrow.clockwise")
          .frame(minWidth: 16, minHeight: 16)
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))
      .help("Refresh recordings")
      .accessibilityLabel("Refresh recordings")
    }
  }

  private var selectionActionBar: some View {
    HStack(spacing: 10) {
      Image(systemName: selectedItems.isEmpty ? "checkmark.circle" : "checkmark.circle.fill")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(selectedItems.isEmpty ? AppTheme.textSecondary : AppTheme.accent)

      if selectedItems.isEmpty {
        Text("Select recordings to move to Trash")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(AppTheme.textSecondary)
      } else if hiddenSelectedCount > 0 {
        Text("\(selectedItems.count) selected (\(hiddenSelectedCount) hidden by search)")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
      } else {
        Text("\(selectedItems.count) selected")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
      }

      Spacer()

      Button(allVisibleSelected ? "Deselect all" : "Select all") {
        statusBanner = nil
        selection.toggleSelectAll(visibleIDs: filteredItems.map(\.id))
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))
      .disabled(filteredItems.isEmpty)

      Button {
        requestDeletion(for: selectedItems)
      } label: {
        Label(
          selectedItems.isEmpty ? "Move to Trash" : "Move \(selectedItems.count) to Trash",
          systemImage: "trash"
        )
      }
      .buttonStyle(StudioDestructiveButtonStyle(compact: true))
      .disabled(selectedItems.isEmpty)

    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .fill(AppTheme.surface)
        .overlay(
          RoundedRectangle(cornerRadius: 11, style: .continuous)
            .stroke(AppTheme.accent.opacity(0.35), lineWidth: 1)
        )
    )
  }

  private func statusBannerView(_ text: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(AppTheme.accent)
      Text(text)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(AppTheme.textPrimary)
      Spacer()
      Button {
        statusBanner = nil
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(AppTheme.textSecondary)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(StudioRectButtonStyle(cornerRadius: 6))
      .contentShape(Rectangle())
      .accessibilityLabel("Dismiss notice")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(AppTheme.surface)
        .overlay(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(AppTheme.border, lineWidth: 1)
        )
    )
  }

  private var emptyState: some View {
    VStack(spacing: 14) {
      Image(systemName: items.isEmpty ? "film.stack" : "magnifyingglass")
        .font(.system(size: 38))
        .foregroundStyle(AppTheme.textMuted)
      Text(items.isEmpty ? "No recordings yet" : "No matching recordings")
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)
      Text(
        items.isEmpty
          ? "Record your screen and camera in Auto Frame Studio and your takes will appear here."
          : "No recordings match “\(searchText)”."
      )
      .font(.system(size: 13))
      .foregroundStyle(AppTheme.textSecondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: 420)

      if !items.isEmpty {
        Button("Clear search") { searchText = "" }
          .buttonStyle(StudioSecondaryButtonStyle())
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 64)
  }

  private func projectCard(_ item: LibraryItem) -> some View {
    let isSelected = selection.isSelected(item.id)
    let isHovered = hoveredID == item.id

    return ZStack(alignment: .topLeading) {
      Button {
        statusBanner = nil
        switch selection.handleCardTap(item.id) {
        case .open:
          onOpenProject(item.package)
        case .toggledSelection:
          break
        }
      } label: {
        cardContent(item, isSelected: isSelected, isHovered: isHovered)
      }
      .buttonStyle(.plain)

      if selection.isSelecting || isHovered || isSelected {
        Button {
          statusBanner = nil
          selection.toggle(item.id)
        } label: {
          ZStack {
            Circle()
              .fill(isSelected ? AppTheme.accent : Color.black.opacity(0.65))
              .frame(width: 24, height: 24)
              .overlay(
                Circle()
                  .stroke(isSelected ? AppTheme.accent : Color.white.opacity(0.80), lineWidth: 1.5)
              )
            if isSelected {
              Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(AppTheme.accentForeground)
            }
          }
          .frame(width: 34, height: 34)
          .contentShape(Rectangle())
        }
        .buttonStyle(StudioRectButtonStyle(cornerRadius: 8))
        .contentShape(Rectangle())
        .padding(12)
        .help(isSelected ? "Deselect recording" : "Select recording")
        .accessibilityLabel(isSelected ? "Deselect \(item.manifest.title)" : "Select \(item.manifest.title)")
      }
    }
    .onHover { hovering in
      hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
    }
    .contextMenu {
      Button("Open recording") {
        onOpenProject(item.package)
      }
      Button(isSelected ? "Deselect" : "Select") {
        statusBanner = nil
        selection.toggle(item.id)
      }
      Divider()
      if isSelected && selectedItems.count > 1 {
        Button("Move \(selectedItems.count) selected to Trash…", role: .destructive) {
          requestDeletion(for: selectedItems)
        }
      } else {
        Button("Move “\(item.manifest.title)” to Trash…", role: .destructive) {
          requestDeletion(for: [item])
        }
      }
    }
  }

  private func cardContent(_ item: LibraryItem, isSelected: Bool, isHovered: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      ZStack(alignment: .bottomTrailing) {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(AppTheme.surface)
          .frame(height: 152)
          .overlay(
            VStack(spacing: 6) {
              Image(systemName: item.manifest.capture.orientation == .vertical ? "rectangle.portrait" : "rectangle")
                .font(.system(size: 26))
                .foregroundStyle(AppTheme.accent)
              Text(item.manifest.capture.formatLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
            }
          )
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .fill(isSelected ? AppTheme.accentMuted : Color.clear)
          )

        HStack(spacing: 6) {
          if item.isInterrupted {
            Text("Recovered")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.black)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Capsule().fill(AppTheme.warning))
          }
          Text(formatDuration(item.manifest.loadTimeline().outputDuration))
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.75)))
        }
        .padding(8)
      }

      VStack(alignment: .leading, spacing: 3) {
        Text(item.manifest.title)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(AppTheme.textPrimary)
          .lineLimit(1)
        HStack(spacing: 6) {
          Text(item.manifest.updatedAt.formatted(date: .abbreviated, time: .shortened))
          if !item.manifest.exports.isEmpty {
            Text("· \(item.manifest.exports.count) export\(item.manifest.exports.count == 1 ? "" : "s")")
              .foregroundStyle(AppTheme.accent)
          }
        }
        .font(.system(size: 11))
        .foregroundStyle(AppTheme.textMuted)
      }
    }
    .padding(10)
    .background(
      shape
        .fill(isSelected ? AppTheme.surfaceHover : (isHovered ? AppTheme.surface.opacity(0.72) : AppTheme.sidebarBackground))
        .overlay(
          shape.stroke(
            isSelected ? AppTheme.accent : (isHovered ? Color.white.opacity(0.18) : AppTheme.border),
            lineWidth: isSelected ? 2 : 1
          )
        )
    )
    .contentShape(shape)
  }

  private func requestDeletion(for targets: [LibraryItem]) {
    guard !targets.isEmpty else { return }
    statusBanner = nil
    pendingDeletion = targets
  }

  private func performPendingDeletion() {
    let targets = pendingDeletion
    pendingDeletion = []
    guard !targets.isEmpty else { return }

    let titlesByURL = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0.manifest.title) })
    let result = onDeleteProjects(targets.map(\.package))

    let trashedSet = Set(result.trashedURLs)
    let remainingIDs = Set(items.map(\.id)).subtracting(trashedSet)
    selection.applyTrashResult(result, remainingIDs: remainingIDs)

    if let errorMessage = result.errorMessage(titlesByURL: titlesByURL) {
      deletionError = errorMessage
    } else if !result.trashedURLs.isEmpty {
      let count = result.trashedURLs.count
      statusBanner = count == 1 ? "Moved 1 recording to Trash." : "Moved \(count) recordings to Trash."
    }
  }

  private func formatDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    return String(format: "%02d:%02d", total / 60, total % 60)
  }
}
