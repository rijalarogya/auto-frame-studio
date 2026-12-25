import AppKit
import FrameCore
import FrameEngine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private enum WallpaperThumbnailCache {
  static var images: [MacWallpaperPreset: CGImage] = [:]
}

private enum CompositionBackgroundTab: String, CaseIterable {
  case image = "Image"
  case hidden = "Hidden"
  case gradient = "Gradient"
  case color = "Color"
}

@MainActor
struct CompositionInspectorView: View {
  let originalCanvasSize: CGSize
  let composition: CompositionSettings
  let packageURL: URL
  let onImportImage: (URL) throws -> LocalBackgroundImage
  let onChangeComposition: (Bool, (inout CompositionSettings) -> Void) -> Void
  let onSelectAspectPreset: (CanvasAspectPreset) -> Void
  let onSliderEditing: (Bool) -> Void

  @State private var lastWallpaper: MacWallpaperBackground
  @State private var lastLocalImage: LocalBackgroundImage
  @State private var lastImageWasCustom: Bool
  @State private var lastGradient: CompositionGradient
  @State private var lastSolidHex: String
  @State private var importError: String?
  @State private var customThumbnail: NSImage?
  @State private var wallpaperThumbs: [MacWallpaperPreset: CGImage] = WallpaperThumbnailCache.images
  @State private var showGradientCustomize: Bool = false

  init(
    originalCanvasSize: CGSize,
    composition: CompositionSettings,
    packageURL: URL,
    onImportImage: @escaping (URL) throws -> LocalBackgroundImage,
    onChangeComposition: @escaping (Bool, (inout CompositionSettings) -> Void) -> Void,
    onSelectAspectPreset: @escaping (CanvasAspectPreset) -> Void,
    onSliderEditing: @escaping (Bool) -> Void
  ) {
    self.originalCanvasSize = originalCanvasSize
    self.composition = composition
    self.packageURL = packageURL
    self.onImportImage = onImportImage
    self.onChangeComposition = onChangeComposition
    self.onSelectAspectPreset = onSelectAspectPreset
    self.onSliderEditing = onSliderEditing

    let defaultSolid = CompositionSolidPalette.defaultHex
    let defaultGradient = CompositionGradient.defaultPreset

    switch composition.background {
    case .hidden:
      _lastWallpaper = State(initialValue: .default)
      _lastLocalImage = State(initialValue: LocalBackgroundImage())
      _lastImageWasCustom = State(initialValue: false)
      _lastGradient = State(initialValue: defaultGradient)
      _lastSolidHex = State(initialValue: defaultSolid)
    case .wallpaper(let wallpaper):
      _lastWallpaper = State(initialValue: wallpaper)
      _lastLocalImage = State(initialValue: LocalBackgroundImage())
      _lastImageWasCustom = State(initialValue: false)
      _lastGradient = State(initialValue: defaultGradient)
      _lastSolidHex = State(initialValue: defaultSolid)
    case .localImage(let img):
      _lastWallpaper = State(initialValue: .default)
      _lastLocalImage = State(initialValue: img)
      _lastImageWasCustom = State(initialValue: true)
      _lastGradient = State(initialValue: defaultGradient)
      _lastSolidHex = State(initialValue: defaultSolid)
    case .gradient(let grad):
      _lastWallpaper = State(initialValue: .default)
      _lastLocalImage = State(initialValue: LocalBackgroundImage())
      _lastImageWasCustom = State(initialValue: false)
      _lastGradient = State(initialValue: grad)
      _lastSolidHex = State(initialValue: defaultSolid)
    case .solid(let hex):
      _lastWallpaper = State(initialValue: .default)
      _lastLocalImage = State(initialValue: LocalBackgroundImage())
      _lastImageWasCustom = State(initialValue: false)
      _lastGradient = State(initialValue: defaultGradient)
      _lastSolidHex = State(initialValue: hex)
    }
  }

  private var activeBackgroundTab: CompositionBackgroundTab {
    switch composition.background {
    case .wallpaper, .localImage: .image
    case .hidden: .hidden
    case .gradient: .gradient
    case .solid: .color
    }
  }

  private var isResetDisabled: Bool {
    composition.aspectPreset == .original
      && composition.background == .hidden
      && composition.padding <= 0.0001
      && composition.cornerRadius <= 0.01
      && (composition.shadowRadius <= 0.01 || composition.shadowOpacity <= 0.001)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      backgroundSection

      if !composition.background.isHidden {
        Divider().overlay(AppTheme.border)
        frameSection
      }

      Divider().overlay(AppTheme.border)
      aspectRatioSection

      Button {
        importError = nil
        onChangeComposition(false) { settings in
          let preservedVersion = settings.layoutVersion
          let preservedShare = settings.splitCameraShare
          settings = CompositionSettings(
            aspectPreset: .original,
            background: .hidden,
            padding: 0,
            cornerRadius: 0,
            shadowRadius: 0,
            shadowOpacity: 0,
            layoutVersion: preservedVersion,
            splitCameraShare: preservedShare
          )
        }
      } label: {
        Text("Reset composition")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))
      .disabled(isResetDisabled)
    }
    .onAppear {
      syncBackgroundCaches()
      refreshCustomThumbnail()
    }
    .task {
      await loadWallpaperThumbnailsIfNeeded()
    }
    .onChange(of: composition.background) { _, _ in
      syncBackgroundCaches()
      refreshCustomThumbnail()
    }
  }

  // MARK: - Background (Image | Hidden | Gradient | Color)

  private var backgroundSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Background")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)

      // The native segmented picker can expand to four times its widest label
      // after selection, pushing the entire inspector beyond the sidebar.
      HStack(spacing: 2) {
        ForEach(CompositionBackgroundTab.allCases, id: \.self) { tab in
          let selected = tab == activeBackgroundTab
          Button {
            switchBackgroundTab(to: tab)
          } label: {
            Text(tab.rawValue)
              .font(.system(size: 12, weight: .medium))
              .lineLimit(1)
              .minimumScaleFactor(0.85)
              .foregroundStyle(selected ? Color.black : AppTheme.textSecondary)
              .frame(maxWidth: .infinity, minHeight: 24)
              .background(selected ? AppTheme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 6))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      .padding(3)
      .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 8))

      switch composition.background {
      case .wallpaper, .localImage:
        imageBackgroundControls

      case .hidden:
        EmptyView()

      case .gradient(let gradient):
        gradientBackgroundControls(gradient: gradient)

      case .solid(let hex):
        colorBackgroundControls(hex: hex)
      }
    }
  }

  // MARK: - Image Tab (+ Upload + 11 macOS Silk-Wave Wallpapers + Blur)

  private var currentImageBlurRadius: CGFloat {
    switch composition.background {
    case .wallpaper(let wp): wp.blurRadius
    case .localImage(let img): img.blurRadius
    case .hidden, .solid, .gradient: 0
    }
  }

  private var activeCustomImage: LocalBackgroundImage? {
    guard case .localImage(let img) = composition.background, hasImagePath(img) else {
      return nil
    }
    return img
  }

  private var imageBackgroundControls: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    let customImg = activeCustomImage
    let resolvedCustomURL = customImg.flatMap { CompositionRenderer.resolveImageURL(for: $0, packageRootURL: packageURL) }

    return VStack(alignment: .leading, spacing: 10) {
      LazyVGrid(columns: columns, spacing: 8) {
        customImageTile(activeImage: customImg)

        ForEach(MacWallpaperPreset.allCases, id: \.self) { preset in
          wallpaperTile(preset: preset)
        }
      }

      if let resolvedCustomURL {
        HStack(spacing: 8) {
          Text(resolvedCustomURL.lastPathComponent)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer()
          Button("Replace") {
            chooseImage(preservingBlur: currentImageBlurRadius)
          }
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          Button("Clear") {
            clearCustomImage()
          }
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        }
      }

      if let importError {
        Text(importError)
          .font(.system(size: 11))
          .foregroundStyle(AppTheme.danger)
      }

      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Blur")
          Spacer()
          Text("\(Int(currentImageBlurRadius.rounded())) px")
            .monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)

        Slider(
          value: Binding(
            get: { currentImageBlurRadius },
            set: { newBlur in
              onChangeComposition(true) { settings in
                settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                switch settings.background {
                case .wallpaper(var wp):
                  wp.blurRadius = newBlur
                  lastWallpaper = wp
                  settings.background = .wallpaper(wp)
                case .localImage(var img):
                  img.blurRadius = newBlur
                  lastLocalImage = img
                  settings.background = .localImage(img)
                case .hidden, .solid, .gradient:
                  break
                }
              }
            }
          ),
          in: 0...24,
          onEditingChanged: onSliderEditing
        )
        .tint(AppTheme.accent)
        .accessibilityLabel("Blur")
      }
    }
  }

  @ViewBuilder
  private func customImageTile(activeImage: LocalBackgroundImage?) -> some View {
    let isActive = activeImage != nil
    ZStack(alignment: .topTrailing) {
      Button {
        chooseImage(preservingBlur: currentImageBlurRadius)
      } label: {
        ZStack {
          if isActive, let customThumbnail {
            Image(nsImage: customThumbnail)
              .resizable()
              .scaledToFill()
          } else if isActive {
            AppTheme.surfaceHover
              .overlay(
                Image(systemName: "photo")
                  .font(.system(size: 14, weight: .medium))
                  .foregroundStyle(AppTheme.textSecondary)
              )
          } else {
            AppTheme.surface
              .overlay {
                VStack(spacing: 3) {
                  Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                  Text("Custom")
                    .font(.system(size: 9, weight: .medium))
                }
                .foregroundStyle(AppTheme.textSecondary)
              }
          }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(
              isActive ? AppTheme.accent : AppTheme.border,
              style: isActive ? StrokeStyle(lineWidth: 2) : StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(isActive ? "Replace custom image…" : "Upload custom background image…")
      .accessibilityLabel(isActive ? "Custom background image" : "Upload custom background image")
      .accessibilityAddTraits(isActive ? .isSelected : [])

      if isActive {
        Button {
          clearCustomImage()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 16, height: 16)
            .background(Circle().fill(Color.black.opacity(0.72)))
        }
        .buttonStyle(.plain)
        .padding(4)
        .help("Clear custom image")
        .accessibilityLabel("Clear custom image")
      }
    }
  }

  private func wallpaperTile(preset: MacWallpaperPreset) -> some View {
    let isSelected: Bool = {
      if case .wallpaper(let wp) = composition.background {
        return wp.preset == preset
      }
      return false
    }()

    return Button {
      importError = nil
      let updated = MacWallpaperBackground(preset: preset, blurRadius: currentImageBlurRadius)
      lastWallpaper = updated
      lastImageWasCustom = false
      onChangeComposition(false) { settings in
        settings.applyBackgroundWithSmartChrome(.wallpaper(updated))
      }
    } label: {
      ZStack {
        if let cgImage = wallpaperThumbs[preset] {
          Image(decorative: cgImage, scale: 1)
            .resizable()
            .scaledToFill()
        } else {
          AppTheme.surfaceHover
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 50)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(isSelected ? AppTheme.accent : Color.white.opacity(0.16), lineWidth: isSelected ? 2 : 1)
      )
      .overlay {
        if isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.85), radius: 2)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(preset.displayName)
    .accessibilityLabel(preset.displayName)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  // MARK: - Gradient Tab (12 Luminous Presets + Collapsed Customize)

  private func gradientBackgroundControls(gradient: CompositionGradient) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
        spacing: 8
      ) {
        ForEach(0..<CompositionGradient.presets.count, id: \.self) { index in
          let preset = CompositionGradient.presets[index]
          let active = gradient == preset.gradient
          let points = gradientPoints(angleDegrees: preset.gradient.angleDegrees)
          Button {
            lastGradient = preset.gradient
            onChangeComposition(false) { settings in
              settings.applyBackgroundWithSmartChrome(.gradient(preset.gradient))
            }
          } label: {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .fill(
                LinearGradient(
                  colors: gradientColors(for: preset.gradient),
                  startPoint: points.start,
                  endPoint: points.end
                )
              )
              .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .strokeBorder(active ? AppTheme.accent : Color.white.opacity(0.20), lineWidth: active ? 2 : 1)
              )
              .overlay {
                if active {
                  Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 2)
                }
              }
              .frame(maxWidth: .infinity)
              .frame(height: 30)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help(preset.name)
          .accessibilityLabel(preset.name)
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }

      StudioDisclosureSection(title: "Customize", isExpanded: $showGradientCustomize) {
        VStack(alignment: .leading, spacing: 8) {
          SubtitleColorButton(name: "Start color", hex: gradient.startHex) { newHex in
            let updated = CompositionGradient(
              startHex: newHex,
              midHex: gradient.midHex,
              endHex: gradient.endHex,
              angleDegrees: gradient.angleDegrees
            )
            lastGradient = updated
            onChangeComposition(false) { settings in
              settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
              settings.background = .gradient(updated)
            }
          }

          if let midHex = gradient.midHex {
            HStack(spacing: 6) {
              SubtitleColorButton(name: "Mid color", hex: midHex) { newHex in
                let updated = CompositionGradient(
                  startHex: gradient.startHex,
                  midHex: newHex,
                  endHex: gradient.endHex,
                  angleDegrees: gradient.angleDegrees
                )
                lastGradient = updated
                onChangeComposition(false) { settings in
                  settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                  settings.background = .gradient(updated)
                }
              }
              Button {
                let updated = CompositionGradient(
                  startHex: gradient.startHex,
                  midHex: nil,
                  endHex: gradient.endHex,
                  angleDegrees: gradient.angleDegrees
                )
                lastGradient = updated
                onChangeComposition(false) { settings in
                  settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                  settings.background = .gradient(updated)
                }
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .font(.system(size: 13))
                  .foregroundStyle(AppTheme.textSecondary)
              }
              .buttonStyle(.plain)
              .help("Remove mid color stop")
              .accessibilityLabel("Remove mid color stop")
            }
          } else {
            Button {
              let updated = CompositionGradient(
                startHex: gradient.startHex,
                midHex: gradient.startHex,
                endHex: gradient.endHex,
                angleDegrees: gradient.angleDegrees
              )
              lastGradient = updated
              onChangeComposition(false) { settings in
                settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                settings.background = .gradient(updated)
              }
            } label: {
              Label("Add mid color", systemImage: "plus")
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          }

          SubtitleColorButton(name: "End color", hex: gradient.endHex) { newHex in
            let updated = CompositionGradient(
              startHex: gradient.startHex,
              midHex: gradient.midHex,
              endHex: newHex,
              angleDegrees: gradient.angleDegrees
            )
            lastGradient = updated
            onChangeComposition(false) { settings in
              settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
              settings.background = .gradient(updated)
            }
          }

          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text("Angle")
              Spacer()
              Text("\(Int(gradient.angleDegrees.rounded()))°")
                .monospacedDigit()
            }
            .font(.system(size: 12))
            .foregroundStyle(AppTheme.textSecondary)

            Slider(
              value: Binding(
                get: { min(360, max(0, gradient.angleDegrees)) },
                set: { newAngle in
                  let updated = CompositionGradient(
                    startHex: gradient.startHex,
                    midHex: gradient.midHex,
                    endHex: gradient.endHex,
                    angleDegrees: newAngle
                  )
                  lastGradient = updated
                  onChangeComposition(true) { settings in
                    settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                    settings.background = .gradient(updated)
                  }
                }
              ),
              in: 0...360,
              onEditingChanged: onSliderEditing
            )
            .tint(AppTheme.accent)
            .accessibilityLabel("Angle")
          }
        }
      }
    }
  }

  // MARK: - Color Tab (18 Studio Swatches + Custom Color Picker)

  private func colorBackgroundControls(hex: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6),
        spacing: 6
      ) {
        ForEach(0..<CompositionSolidPalette.presets.count, id: \.self) { index in
          let swatch = CompositionSolidPalette.presets[index]
          let active = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(swatch.hex) == .orderedSame
          Button {
            lastSolidHex = swatch.hex
            onChangeComposition(false) { settings in
              settings.applyBackgroundWithSmartChrome(.solid(hex: swatch.hex))
            }
          } label: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .fill(colorFromHex(swatch.hex))
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .strokeBorder(active ? AppTheme.accent : Color.white.opacity(0.20), lineWidth: active ? 2 : 1)
              )
              .overlay {
                if active {
                  Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isLightHex(swatch.hex) ? Color.black : Color.white)
                }
              }
              .frame(maxWidth: .infinity)
              .frame(height: 26)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help(swatch.name)
          .accessibilityLabel(swatch.name)
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }

      SubtitleColorButton(name: "Custom color", hex: hex) { newHex in
        lastSolidHex = newHex
        onChangeComposition(false) { settings in
          settings.applyBackgroundWithSmartChrome(.solid(hex: newHex))
        }
      }
      .font(.system(size: 12))
      .foregroundStyle(AppTheme.textSecondary)
    }
  }

  // MARK: - Frame (Visible Backgrounds Only — 3 Clean Sliders)

  private var frameSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Frame")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)

      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Padding")
          Spacer()
          Text("\(Int((composition.padding * 100).rounded()))%")
            .monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)

        Slider(
          value: Binding(
            get: { composition.padding },
            set: { value in
              onChangeComposition(true) { settings in
                settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                settings.padding = value
              }
            }
          ),
          in: 0...0.22,
          onEditingChanged: onSliderEditing
        )
        .tint(AppTheme.accent)
        .accessibilityLabel("Padding")
      }

      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Corners")
          Spacer()
          Text("\(Int(composition.cornerRadius.rounded())) px")
            .monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)

        Slider(
          value: Binding(
            get: { composition.cornerRadius },
            set: { value in
              onChangeComposition(true) { settings in
                settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                settings.cornerRadius = value
              }
            }
          ),
          in: 0...64,
          onEditingChanged: onSliderEditing
        )
        .tint(AppTheme.accent)
        .accessibilityLabel("Corners")
      }

      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Shadow")
          Spacer()
          Text("\(Int((composition.shadowOpacity * 100).rounded()))%")
            .monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(AppTheme.textSecondary)

        Slider(
          value: Binding(
            get: { composition.shadowOpacity },
            set: { value in
              onChangeComposition(true) { settings in
                settings.layoutVersion = max(settings.layoutVersion ?? 2, 2)
                settings.shadowOpacity = value
                if value <= 0.001 {
                  settings.shadowRadius = 0
                } else {
                  settings.shadowRadius = max(16, 12 + value * 32)
                }
              }
            }
          ),
          in: 0...1,
          onEditingChanged: onSliderEditing
        )
        .tint(AppTheme.accent)
        .accessibilityLabel("Shadow")
      }
    }
  }

  // MARK: - Aspect Ratio (3x2 Grid)

  private var aspectRatioSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Aspect ratio")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.textPrimary)

      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
        spacing: 8
      ) {
        ForEach(CanvasAspectPreset.allCases, id: \.self) { preset in
          let selected = composition.aspectPreset == preset
          let resolved = preset.resolvedCanvasSize(original: originalCanvasSize)
          Button {
            onSelectAspectPreset(preset)
          } label: {
            VStack(spacing: 2) {
              Text(preset.displayName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.textPrimary)
              Text("\(Int(resolved.width.rounded())) × \(Int(resolved.height.rounded()))")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(selected ? AppTheme.accent.opacity(0.85) : AppTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? AppTheme.accentMuted : AppTheme.surface)
                .overlay(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? AppTheme.accent : AppTheme.border, lineWidth: 1)
                )
            )
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
  }

  // MARK: - Actions & Helpers

  private func switchBackgroundTab(to tab: CompositionBackgroundTab) {
    guard tab != activeBackgroundTab else { return }
    importError = nil
    syncBackgroundCaches()

    let targetBackground: CompositionBackground
    switch tab {
    case .image:
      if lastImageWasCustom, hasImagePath(lastLocalImage) {
        targetBackground = .localImage(lastLocalImage)
      } else {
        targetBackground = .wallpaper(lastWallpaper)
      }
    case .hidden:
      targetBackground = .hidden
    case .gradient:
      targetBackground = .gradient(lastGradient)
    case .color:
      targetBackground = .solid(hex: lastSolidHex)
    }

    onChangeComposition(false) { settings in
      settings.applyBackgroundWithSmartChrome(targetBackground)
    }
  }

  private func chooseImage(preservingBlur blurRadius: CGFloat) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.prompt = "Choose"

    guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
    do {
      var imported = try onImportImage(selectedURL)
      imported.blurRadius = blurRadius
      importError = nil
      lastLocalImage = imported
      lastImageWasCustom = true
      if let resolved = CompositionRenderer.resolveImageURL(for: imported, packageRootURL: packageURL) {
        customThumbnail = NSImage(contentsOf: resolved)
      }
      onChangeComposition(false) { settings in
        settings.applyBackgroundWithSmartChrome(.localImage(imported))
      }
    } catch {
      importError = error.localizedDescription
    }
  }

  private func clearCustomImage() {
    importError = nil
    customThumbnail = nil
    let blur = currentImageBlurRadius
    var fallback = lastWallpaper
    fallback.blurRadius = blur
    lastWallpaper = fallback
    lastLocalImage = LocalBackgroundImage()
    lastImageWasCustom = false
    onChangeComposition(false) { settings in
      settings.applyBackgroundWithSmartChrome(.wallpaper(fallback))
    }
  }

  private func syncBackgroundCaches() {
    switch composition.background {
    case .hidden:
      break
    case .wallpaper(let wp):
      lastWallpaper = wp
      lastImageWasCustom = false
    case .localImage(let img):
      lastLocalImage = img
      lastImageWasCustom = hasImagePath(img)
    case .gradient(let grad):
      lastGradient = grad
    case .solid(let hex):
      lastSolidHex = hex
    }
  }

  private func refreshCustomThumbnail() {
    guard case .localImage(let img) = composition.background,
      let resolved = CompositionRenderer.resolveImageURL(for: img, packageRootURL: packageURL)
    else {
      customThumbnail = nil
      return
    }
    customThumbnail = NSImage(contentsOf: resolved)
  }

  private func loadWallpaperThumbnailsIfNeeded() async {
    let missing = MacWallpaperPreset.allCases.filter { WallpaperThumbnailCache.images[$0] == nil }
    if missing.isEmpty {
      wallpaperThumbs = WallpaperThumbnailCache.images
      return
    }
    let generated: [(MacWallpaperPreset, CGImage)] = await Task.detached(priority: .userInitiated) {
      let thumbSize = CGSize(width: 120, height: 84)
      return missing.compactMap { preset in
        guard let image = CompositionRenderer.wallpaperThumbnail(preset: preset, size: thumbSize) else {
          return nil
        }
        return (preset, image)
      }
    }.value
    for (preset, image) in generated {
      WallpaperThumbnailCache.images[preset] = image
    }
    wallpaperThumbs = WallpaperThumbnailCache.images
  }

  private func hasImagePath(_ image: LocalBackgroundImage) -> Bool {
    (image.relativePath?.isEmpty == false) || (image.absolutePath?.isEmpty == false)
  }

  private func gradientColors(for gradient: CompositionGradient) -> [Color] {
    if let midHex = gradient.midHex, !midHex.isEmpty {
      return [colorFromHex(gradient.startHex), colorFromHex(midHex), colorFromHex(gradient.endHex)]
    }
    return [colorFromHex(gradient.startHex), colorFromHex(gradient.endHex)]
  }

  private func gradientPoints(angleDegrees: Double) -> (start: UnitPoint, end: UnitPoint) {
    let radians = angleDegrees * .pi / 180.0
    let dx = sin(radians) * 0.5
    let dy = -cos(radians) * 0.5
    return (
      start: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
      end: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
    )
  }

  private func colorFromHex(_ hex: String) -> Color {
    guard let rgb = parseHexRGB(hex) else { return AppTheme.windowBackground }
    return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
  }

  private func isLightHex(_ hex: String) -> Bool {
    guard let rgb = parseHexRGB(hex) else { return false }
    let luminance = 0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
    return luminance > 0.65
  }

  private func parseHexRGB(_ hex: String) -> (r: Double, g: Double, b: Double)? {
    var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if digits.first == "#" { digits.removeFirst() }
    guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    if digits.count == 3 {
      digits = digits.map { "\($0)\($0)" }.joined()
    }
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
    return (
      r: Double((value >> 16) & 0xFF) / 255.0,
      g: Double((value >> 8) & 0xFF) / 255.0,
      b: Double(value & 0xFF) / 255.0
    )
  }
}
