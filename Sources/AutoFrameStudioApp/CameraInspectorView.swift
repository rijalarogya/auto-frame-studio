import CoreGraphics
import FrameCore
import SwiftUI

/// Compact right-inspector controls for camera layout, zoomed behavior, contextual sizing/anchors,
/// universal edges, style disclosure, and source reframing/crop.
@MainActor
struct CameraInspectorView: View {
  let cameraEnabled: Bool
  let isAutoFrame: Bool
  let hasLegacyAutoFrameOverrides: Bool
  let scopeIsSegment: Bool
  let hasSegmentOverride: Bool
  let activeClipRangeLabel: String
  let hasMultipleClips: Bool
  let canvasSize: CGSize
  let isHiddenBackground: Bool
  let splitCameraShare: CGFloat
  let transform: CameraTransform
  let sourceImage: CGImage?
  let sourceSize: CGSize
  let previewZoomedPosition: Bool
  let onRestoreAutoFrameLayout: () -> Void
  let onSetScope: (Bool) -> Void
  let onResetSegmentOverride: () -> Void
  let onSelectRestingLayout: (CameraRestingLayout) -> Void
  let onChangeSplitCameraShare: (CGFloat) -> Void
  let onChangeTransform: (Bool, (inout CameraTransform) -> Void) -> Void
  let onSliderEditing: (Bool) -> Void
  let onRequestSourceFrame: () -> Void
  let onTogglePreviewZoomedPosition: (Bool) -> Void

  @State private var showingCropPopover: Bool = false
  @State private var cropDragActive: Bool = false
  @State private var showFloatingZoomOptions: Bool = false
  @State private var showStyleOptions: Bool = false
  @State private var showReframingOptions: Bool = false

  private static let edgeOptions: [(shape: CameraShape, title: String)] = [
    (.rectangle, "Square"),
    (.roundedRectangle, "Rounded"),
    (.circle, "Circle"),
  ]

  init(
    cameraEnabled: Bool,
    isAutoFrame: Bool = false,
    hasLegacyAutoFrameOverrides: Bool = false,
    scopeIsSegment: Bool,
    hasSegmentOverride: Bool,
    activeClipRangeLabel: String,
    hasMultipleClips: Bool,
    canvasSize: CGSize = CGSize(width: 1920, height: 1080),
    isHiddenBackground: Bool = true,
    splitCameraShare: CGFloat = CompositionSettings.defaultSplitCameraShare,
    transform: CameraTransform,
    sourceImage: CGImage?,
    sourceSize: CGSize,
    previewZoomedPosition: Bool,
    onRestoreAutoFrameLayout: @escaping () -> Void = {},
    onSetScope: @escaping (Bool) -> Void,
    onResetSegmentOverride: @escaping () -> Void,
    onSelectRestingLayout: @escaping (CameraRestingLayout) -> Void,
    onChangeSplitCameraShare: @escaping (CGFloat) -> Void,
    onChangeTransform: @escaping (Bool, (inout CameraTransform) -> Void) -> Void,
    onSliderEditing: @escaping (Bool) -> Void,
    onRequestSourceFrame: @escaping () -> Void,
    onTogglePreviewZoomedPosition: @escaping (Bool) -> Void
  ) {
    self.cameraEnabled = cameraEnabled
    self.isAutoFrame = isAutoFrame
    self.hasLegacyAutoFrameOverrides = hasLegacyAutoFrameOverrides
    self.scopeIsSegment = scopeIsSegment
    self.hasSegmentOverride = hasSegmentOverride
    self.activeClipRangeLabel = activeClipRangeLabel
    self.hasMultipleClips = hasMultipleClips
    self.canvasSize = canvasSize
    self.isHiddenBackground = isHiddenBackground
    self.splitCameraShare = splitCameraShare
    self.transform = transform
    self.sourceImage = sourceImage
    self.sourceSize = sourceSize
    self.previewZoomedPosition = previewZoomedPosition
    self.onRestoreAutoFrameLayout = onRestoreAutoFrameLayout
    self.onSetScope = onSetScope
    self.onResetSegmentOverride = onResetSegmentOverride
    self.onSelectRestingLayout = onSelectRestingLayout
    self.onChangeSplitCameraShare = onChangeSplitCameraShare
    self.onChangeTransform = onChangeTransform
    self.onSliderEditing = onSliderEditing
    self.onRequestSourceFrame = onRequestSourceFrame
    self.onTogglePreviewZoomedPosition = onTogglePreviewZoomedPosition
  }

  private var effectiveSourceSize: CGSize {
    if let sourceImage, sourceImage.width > 0, sourceImage.height > 0 {
      return CGSize(width: sourceImage.width, height: sourceImage.height)
    }
    if sourceSize.width > 0, sourceSize.height > 0, sourceSize.width.isFinite, sourceSize.height.isFinite {
      return sourceSize
    }
    return CGSize(width: 1280, height: 720)
  }

  private var restingLayout: CameraRestingLayout {
    transform.resolvedRestingLayout
  }

  private var zoomedLayout: CameraZoomedLayout {
    transform.zoomCoordination.resolvedZoomedLayout(resting: restingLayout)
  }

  private var isFloating: Bool {
    restingLayout == .floating
  }

  private var isPortraitCanvas: Bool {
    Orientation.effectiveSplitOrientation(for: canvasSize) == .vertical
  }

  private var showScopeBar: Bool {
    hasMultipleClips || hasSegmentOverride || scopeIsSegment
  }

  private var showContextualSizeRow: Bool {
    isFloating || !(isPortraitCanvas && isHiddenBackground)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if isAutoFrame && hasLegacyAutoFrameOverrides {
        legacyAutoFrameBanner
      }

      if !cameraEnabled {
        Text("No camera track in this recording.")
          .font(.system(size: 12))
          .foregroundStyle(AppTheme.textSecondary)
          .padding(12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(AppTheme.surface)
              .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
          )
      } else if isAutoFrame {
        if showScopeBar {
          scopeSection
          Divider().overlay(AppTheme.border)
        }
        reframingAndCropSection(expandedByDefault: true)
      } else {
        if showScopeBar {
          scopeSection
          Divider().overlay(AppTheme.border)
        }

        layoutSection
        whenZoomedSection

        if showContextualSizeRow {
          Divider().overlay(AppTheme.border)
          contextualSizeSection
        }

        Divider().overlay(AppTheme.border)
        edgesSection
        styleDisclosureSection

        Divider().overlay(AppTheme.border)
        reframingAndCropSection(expandedByDefault: false)
      }
    }
  }

  // MARK: - Auto Frame Legacy Overrides Banner

  private var legacyAutoFrameBanner: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "arrow.counterclockwise.circle")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(AppTheme.accent)
        Text("This Auto Frame recording has saved layout or background overrides.")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(AppTheme.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
      }

      Button {
        onRestoreAutoFrameLayout()
      } label: {
        Text("Restore Auto Frame layout")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))
    }
    .padding(10)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(AppTheme.accentMuted)
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(AppTheme.accent.opacity(0.45), lineWidth: 1)
        )
    )
  }

  // MARK: - 1. Scope Bar

  private var scopeSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        sectionHeading("Applies to")
        Spacer()
        if hasSegmentOverride {
          Text("Custom")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(AppTheme.accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(AppTheme.accentMuted))
        }
      }

      HStack(spacing: 4) {
        segmentedPill(title: "All clips", selected: !scopeIsSegment) {
          onSetScope(false)
        }
        segmentedPill(
          title: "This clip",
          selected: scopeIsSegment,
          disabled: !hasMultipleClips && !hasSegmentOverride && !scopeIsSegment
        ) {
          onSetScope(true)
        }
        .help(hasMultipleClips ? "Customize camera settings only for the active clip" : "Split the timeline to customize individual clips")
      }
      .padding(3)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(AppTheme.surface)
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
      )

      if scopeIsSegment || hasSegmentOverride {
        HStack(spacing: 8) {
          if !activeClipRangeLabel.isEmpty {
            Text(activeClipRangeLabel)
              .font(.system(size: 11, weight: .medium).monospacedDigit())
              .foregroundStyle(AppTheme.textSecondary)
          }
          Spacer()
          if hasSegmentOverride {
            Button("Reset to global") {
              onResetSegmentOverride()
            }
            .buttonStyle(StudioSecondaryButtonStyle(compact: true))
          }
        }
      }
    }
  }

  // MARK: - 2. Layout (3-Icon Bar)

  private var splitScreenFirstIcon: String {
    isPortraitCanvas ? "rectangle.split.1x2" : "rectangle.split.2x1"
  }

  private var splitCameraFirstIcon: String {
    isPortraitCanvas ? "arrow.up.arrow.down" : "arrow.left.arrow.right"
  }

  private var layoutSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        sectionHeading("Layout")
        Spacer()
        Text(restingLayout.displayName)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(AppTheme.textSecondary)
      }

      HStack(spacing: 4) {
        iconSegmentButton(
          systemImage: "pip",
          help: "Floating overlay",
          selected: restingLayout == .floating
        ) {
          if restingLayout != .floating {
            onSelectRestingLayout(.floating)
          }
        }

        iconSegmentButton(
          systemImage: splitScreenFirstIcon,
          help: isPortraitCanvas ? "Split (Screen top)" : "Split (Screen left)",
          selected: restingLayout == .splitScreenFirst
        ) {
          if restingLayout != .splitScreenFirst {
            if previewZoomedPosition { onTogglePreviewZoomedPosition(false) }
            onSelectRestingLayout(.splitScreenFirst)
          }
        }

        iconSegmentButton(
          systemImage: splitCameraFirstIcon,
          help: isPortraitCanvas ? "Split Flip (Camera top)" : "Split Flip (Camera left)",
          selected: restingLayout == .splitCameraFirst
        ) {
          if restingLayout != .splitCameraFirst {
            if previewZoomedPosition { onTogglePreviewZoomedPosition(false) }
            onSelectRestingLayout(.splitCameraFirst)
          }
        }
      }
      .padding(3)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(AppTheme.surface)
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
      )
    }
  }

  // MARK: - 3. When Zoomed (4-Icon Bar + Collapsed Floating Zoom Options)

  private var whenZoomedSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        sectionHeading("When zoomed")
        Spacer()
        Text(zoomedLayout.displayName)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(AppTheme.textSecondary)
      }

      HStack(spacing: 4) {
        iconSegmentButton(
          systemImage: "pip",
          help: "Floating while zoomed",
          selected: zoomedLayout == .floating
        ) {
          selectZoomedLayout(.floating)
        }

        iconSegmentButton(
          systemImage: splitScreenFirstIcon,
          help: isPortraitCanvas ? "Split (Screen top) while zoomed" : "Split (Screen left) while zoomed",
          selected: zoomedLayout == .splitScreenFirst
        ) {
          selectZoomedLayout(.splitScreenFirst)
        }

        iconSegmentButton(
          systemImage: splitCameraFirstIcon,
          help: isPortraitCanvas ? "Split Flip (Camera top) while zoomed" : "Split Flip (Camera left) while zoomed",
          selected: zoomedLayout == .splitCameraFirst
        ) {
          selectZoomedLayout(.splitCameraFirst)
        }

        iconSegmentButton(
          systemImage: "eye.slash",
          help: "Hide camera while zoomed",
          selected: zoomedLayout == .hidden
        ) {
          selectZoomedLayout(.hidden)
        }
      }
      .padding(3)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(AppTheme.surface)
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
      )

      if restingLayout == .floating && zoomedLayout == .floating {
        floatingZoomOptionsDisclosure
      }
    }
  }

  private func selectZoomedLayout(_ target: CameraZoomedLayout) {
    if target != .floating && previewZoomedPosition {
      onTogglePreviewZoomedPosition(false)
    }
    onChangeTransform(false) { cam in
      let resting = cam.resolvedRestingLayout
      cam.zoomCoordination.zoomedLayout = (target == resting.asZoomedLayout) ? nil : target
      if target == .floating && cam.bubble == nil && cam.savedFloatingBubble == nil {
        cam.savedFloatingBubble = CameraBubble()
      }
    }
  }

  private var floatingZoomOptionsDisclosure: some View {
    let coord = transform.zoomCoordination
    let resting = transform.bubble ?? transform.savedFloatingBubble ?? CameraBubble()

    return StudioDisclosureSection(title: "Floating zoom options", isExpanded: $showFloatingZoomOptions) {
      VStack(alignment: .leading, spacing: 10) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Behavior")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)

          Picker(
            "Behavior",
            selection: Binding(
              get: { coord.mode },
              set: { newMode in
                if newMode != .customZoomed && previewZoomedPosition {
                  onTogglePreviewZoomedPosition(false)
                }
                onChangeTransform(false) { cam in
                  cam.zoomCoordination.mode = newMode
                  if newMode == .customZoomed {
                    let base = cam.bubble ?? cam.savedFloatingBubble ?? CameraBubble()
                    if cam.zoomCoordination.zoomedX == nil { cam.zoomCoordination.zoomedX = base.x }
                    if cam.zoomCoordination.zoomedY == nil { cam.zoomCoordination.zoomedY = base.y }
                  }
                }
              }
            )
          ) {
            ForEach(CameraZoomLayoutMode.allCases, id: \.self) { mode in
              Text(mode.displayName).tag(mode)
            }
          }
          .labelsHidden()
        }

        if coord.mode != .stayFixed {
          sliderRow(
            title: "Zoomed size",
            valueText: "\(Int((coord.zoomedSize * 100).rounded()))%",
            value: Binding(
              get: { coord.zoomedSize },
              set: { v in onChangeTransform(true) { $0.zoomCoordination.zoomedSize = v } }
            ),
            range: 0.15...0.55
          )

          sliderRow(
            title: "Zoomed opacity",
            valueText: "\(Int((coord.zoomedOpacity * 100).rounded()))%",
            value: Binding(
              get: { coord.zoomedOpacity },
              set: { v in onChangeTransform(true) { $0.zoomCoordination.zoomedOpacity = v } }
            ),
            range: 0.2...1.0
          )
        }

        if coord.mode == .customZoomed {
          let zoomedBubble = CameraBubble(
            size: coord.zoomedSize,
            x: coord.zoomedX ?? resting.x,
            y: coord.zoomedY ?? resting.y
          )

          VStack(alignment: .leading, spacing: 6) {
            Text("Zoomed anchors")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(AppTheme.textSecondary)

            anchorGrid(currentBubble: zoomedBubble, targetSize: coord.zoomedSize) { anchor in
              onChangeTransform(false) { cam in
                let target = CameraBubble(
                  size: cam.zoomCoordination.zoomedSize,
                  x: cam.zoomCoordination.zoomedX ?? (cam.bubble?.x ?? 0.95),
                  y: cam.zoomCoordination.zoomedY ?? (cam.bubble?.y ?? 0.96)
                )
                let overlaySize = CameraPlacementGeometry.overlaySize(
                  for: target,
                  style: cam.overlayStyle,
                  sourceCrop: cam.sourceCrop,
                  cameraSourceSize: effectiveSourceSize,
                  in: canvasSize
                )
                let anchored = CameraPlacementGeometry.anchoredBubble(
                  target,
                  to: anchor,
                  overlaySizeInCanvas: overlaySize,
                  in: canvasSize
                )
                cam.zoomCoordination.zoomedX = anchored.x
                cam.zoomCoordination.zoomedY = anchored.y
              }
            }
          }

          Toggle(
            "Preview zoomed position",
            isOn: Binding(
              get: { previewZoomedPosition },
              set: { onTogglePreviewZoomedPosition($0) }
            )
          )
          .toggleStyle(StudioSwitch())
          .font(.system(size: 12))
          .foregroundStyle(AppTheme.textPrimary)
        }
      }
    }
  }

  // MARK: - 4. Contextual Size / Placement

  @ViewBuilder
  private var contextualSizeSection: some View {
    if isFloating {
      let bubble = transform.bubble ?? transform.savedFloatingBubble ?? CameraBubble()
      VStack(alignment: .leading, spacing: 10) {
        sliderRow(
          title: "Size",
          valueText: "\(Int((bubble.size * 100).rounded()))%",
          value: Binding(
            get: { bubble.size },
            set: { v in
              onChangeTransform(true) { cam in
                var updated = cam.bubble ?? cam.savedFloatingBubble ?? CameraBubble()
                updated.size = v
                cam.bubble = updated
              }
            }
          ),
          range: 0.15...0.55
        )

        VStack(alignment: .leading, spacing: 6) {
          Text("Position")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)

          anchorGrid(currentBubble: bubble, targetSize: bubble.size) { anchor in
            onChangeTransform(false) { cam in
              let current = cam.bubble ?? cam.savedFloatingBubble ?? CameraBubble()
              let overlaySize = CameraPlacementGeometry.overlaySize(
                for: current,
                style: cam.overlayStyle,
                sourceCrop: cam.sourceCrop,
                cameraSourceSize: effectiveSourceSize,
                in: canvasSize
              )
              cam.bubble = CameraPlacementGeometry.anchoredBubble(
                current,
                to: anchor,
                overlaySizeInCanvas: overlaySize,
                in: canvasSize
              )
            }
          }
        }
      }
    } else if !isPortraitCanvas {
      // Landscape / Square split: single Camera size slider (22%–50%) with percentage readout.
      sliderRow(
        title: "Camera size",
        valueText: "\(Int((splitCameraShare * 100).rounded()))%",
        value: Binding(
          get: { splitCameraShare },
          set: { onChangeSplitCameraShare($0) }
        ),
        range: CompositionSettings.splitCameraShareRange
      )
    } else if !isHiddenBackground {
      // Portrait split with visible background: unitless Camera size slider (no misleading % readout).
      VStack(alignment: .leading, spacing: 4) {
        Text("Camera size")
          .font(.system(size: 12))
          .foregroundStyle(AppTheme.textSecondary)

        Slider(
          value: Binding(
            get: { splitCameraShare },
            set: { onChangeSplitCameraShare($0) }
          ),
          in: CompositionSettings.splitCameraShareRange,
          onEditingChanged: onSliderEditing
        )
        .tint(AppTheme.accent)
        .accessibilityLabel("Camera size")
      }
    }
  }

  // MARK: - 5. Universal Edges (Square | Rounded | Circle)

  private var edgesSection: some View {
    let activeShape = transform.overlayStyle.resolvedShape(
      isFloating: isFloating,
      isHiddenBackground: isHiddenBackground
    )
    let showCornerRadiusSlider = (isFloating && activeShape == .roundedRectangle)
      || (!isFloating && isHiddenBackground && transform.overlayStyle.splitShape == .roundedRectangle)

    return VStack(alignment: .leading, spacing: 8) {
      sectionHeading("Edges")

      HStack(spacing: 4) {
        ForEach(Self.edgeOptions, id: \.shape) { option in
          segmentedPill(title: option.title, selected: activeShape == option.shape) {
            onChangeTransform(false) { cam in
              if isFloating {
                cam.overlayStyle.shape = option.shape
              } else {
                cam.overlayStyle.splitShape = option.shape
              }
            }
          }
        }
      }
      .padding(3)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(AppTheme.surface)
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.border, lineWidth: 1))
      )

      if showCornerRadiusSlider {
        sliderRow(
          title: "Corner radius",
          valueText: "\(Int((transform.overlayStyle.cornerRadius * 100).rounded()))%",
          value: Binding(
            get: { transform.overlayStyle.cornerRadius },
            set: { v in onChangeTransform(true) { $0.overlayStyle.cornerRadius = v } }
          ),
          range: 0.0...0.5
        )
      }
    }
  }

  // MARK: - 6. Style Disclosure (Collapsed)

  private var styleDisclosureSection: some View {
    let style = transform.overlayStyle

    return StudioDisclosureSection(title: "Style", isExpanded: $showStyleOptions) {
      VStack(alignment: .leading, spacing: 10) {
        VStack(alignment: .leading, spacing: 8) {
          sliderRow(
            title: "Border width",
            valueText: style.border.width < 0.1 ? "Off" : "\(Int(style.border.width.rounded())) px",
            value: Binding(
              get: { style.border.width },
              set: { v in onChangeTransform(true) { $0.overlayStyle.border.width = v } }
            ),
            range: 0.0...16.0
          )

          if style.border.width > 0.01 {
            SubtitleColorButton(name: "Border color", hex: style.border.colorHex) { hex in
              onChangeTransform(false) { $0.overlayStyle.border.colorHex = hex }
            }
            .font(.system(size: 12))
            .foregroundStyle(AppTheme.textSecondary)

            sliderRow(
              title: "Border opacity",
              valueText: "\(Int((style.border.opacity * 100).rounded()))%",
              value: Binding(
                get: { style.border.opacity },
                set: { v in onChangeTransform(true) { $0.overlayStyle.border.opacity = v } }
              ),
              range: 0.0...1.0
            )
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          sliderRow(
            title: "Shadow opacity",
            valueText: style.shadow.opacity < 0.01 ? "Off" : "\(Int((style.shadow.opacity * 100).rounded()))%",
            value: Binding(
              get: { style.shadow.opacity },
              set: { v in
                onChangeTransform(true) { cam in
                  cam.overlayStyle.shadow.opacity = v
                  if v > 0.01 && cam.overlayStyle.shadow.radius < 0.5 {
                    cam.overlayStyle.shadow.radius = 20
                  }
                }
              }
            ),
            range: 0.0...1.0
          )

          if style.shadow.opacity > 0.01 || style.shadow.radius > 0.01 {
            sliderRow(
              title: "Shadow blur",
              valueText: "\(Int(style.shadow.radius.rounded())) px",
              value: Binding(
                get: { style.shadow.radius },
                set: { v in onChangeTransform(true) { $0.overlayStyle.shadow.radius = v } }
              ),
              range: 0.0...64.0
            )
          }
        }
      }
    }
  }

  // MARK: - 7. Reframing & Source Crop

  private func reframingAndCropSection(expandedByDefault: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if expandedByDefault {
        sectionHeading("Framing & source crop")
      }

      HStack(spacing: 8) {
        Button {
          onRequestSourceFrame()
          showingCropPopover = true
        } label: {
          Label("Crop camera…", systemImage: "crop")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        .popover(isPresented: $showingCropPopover, arrowEdge: .leading) {
          CameraCropPopover(
            sourceImage: sourceImage,
            mirrored: transform.mirrored,
            crop: transform.sourceCrop,
            sourceSize: effectiveSourceSize,
            onLiveChange: { newCrop in
              if !cropDragActive {
                cropDragActive = true
                onSliderEditing(true)
              }
              onChangeTransform(true) { $0.sourceCrop = newCrop }
            },
            onCommit: { newCrop in
              if cropDragActive {
                cropDragActive = false
                onChangeTransform(true) { $0.sourceCrop = newCrop }
                onSliderEditing(false)
              } else {
                onChangeTransform(false) { $0.sourceCrop = newCrop }
              }
            },
            onToggleMirror: { mirrored in
              onChangeTransform(false) { $0.mirrored = mirrored }
            },
            onClose: {
              if cropDragActive {
                cropDragActive = false
                onSliderEditing(false)
              }
              showingCropPopover = false
            }
          )
        }

        if !transform.sourceCrop.isFull {
          Button("Reset crop") {
            onChangeTransform(false) { $0.sourceCrop = .full }
          }
          .buttonStyle(StudioSecondaryButtonStyle(compact: true))
        }
      }
      .onChange(of: showingCropPopover) { _, isOpen in
        if !isOpen && cropDragActive {
          cropDragActive = false
          onSliderEditing(false)
        }
      }

      Toggle(
        "Mirror image",
        isOn: Binding(
          get: { transform.mirrored },
          set: { v in onChangeTransform(false) { $0.mirrored = v } }
        )
      )
      .toggleStyle(StudioSwitch())
      .font(.system(size: 12))
      .foregroundStyle(AppTheme.textPrimary)

      if expandedByDefault {
        reframingSliders
      } else {
        StudioDisclosureSection(title: "Reframing", isExpanded: $showReframingOptions) {
          reframingSliders
        }
      }
    }
  }

  private var reframingSliders: some View {
    VStack(alignment: .leading, spacing: 10) {
      sliderRow(
        title: "Zoom",
        valueText: "\(Int((transform.scale * 100).rounded()))%",
        value: Binding(
          get: { transform.scale },
          set: { v in onChangeTransform(true) { $0.scale = v } }
        ),
        range: 1.0...3.0
      )

      sliderRow(
        title: "Horizontal position",
        valueText: "\(Int((transform.panX * 100).rounded()))%",
        value: Binding(
          get: { transform.panX },
          set: { v in onChangeTransform(true) { $0.panX = v } }
        ),
        range: -0.5...0.5
      )

      sliderRow(
        title: "Vertical position",
        valueText: "\(Int((transform.panY * 100).rounded()))%",
        value: Binding(
          get: { transform.panY },
          set: { v in onChangeTransform(true) { $0.panY = v } }
        ),
        range: -0.5...0.5
      )

      Button {
        onChangeTransform(false) { cam in
          cam.scale = 1.0
          cam.panX = 0
          cam.panY = 0
          cam.sourceCrop = .full
        }
      } label: {
        Text("Reset framing")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(StudioSecondaryButtonStyle(compact: true))
    }
  }

  // MARK: - Reusable Controls

  private func sectionHeading(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(AppTheme.textPrimary)
  }

  private func iconSegmentButton(
    systemImage: String,
    help: String,
    selected: Bool,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(selected ? AppTheme.accentForeground : AppTheme.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? AppTheme.accent : Color.clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityLabel(help)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func segmentedPill(
    title: String,
    systemImage: String? = nil,
    selected: Bool,
    disabled: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let systemImage {
          Image(systemName: systemImage)
            .font(.system(size: 11, weight: .semibold))
        }
        Text(title)
          .font(.system(size: 11, weight: .semibold))
      }
      .foregroundStyle(selected ? AppTheme.accentForeground : AppTheme.textSecondary)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 6)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(selected ? AppTheme.accent : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1.0)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func anchorGrid(
    currentBubble: CameraBubble,
    targetSize: CGFloat,
    onSelectAnchor: @escaping (CameraAnchor) -> Void
  ) -> some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)
    let probeBubble = CameraBubble(size: targetSize, x: currentBubble.x, y: currentBubble.y)
    let overlaySize = CameraPlacementGeometry.overlaySize(
      for: probeBubble,
      style: transform.overlayStyle,
      sourceCrop: transform.sourceCrop,
      cameraSourceSize: effectiveSourceSize,
      in: canvasSize
    )

    return LazyVGrid(columns: columns, spacing: 5) {
      ForEach(CameraAnchor.allCases, id: \.self) { anchor in
        let expected = CameraPlacementGeometry.anchoredBubble(
          probeBubble,
          to: anchor,
          overlaySizeInCanvas: overlaySize,
          in: canvasSize
        )
        let isNearAnchor = abs(currentBubble.x - expected.x) < 0.025 && abs(currentBubble.y - expected.y) < 0.025
        let pos = anchor.normalizedPosition

        Button {
          onSelectAnchor(anchor)
        } label: {
          GeometryReader { cellGeo in
            let pad: CGFloat = 5
            let dotX = pad + (cellGeo.size.width - pad * 2) * pos.x
            let dotY = pad + (cellGeo.size.height - pad * 2) * pos.y
            Circle()
              .fill(isNearAnchor ? AppTheme.accent : AppTheme.textSecondary)
              .frame(width: 5, height: 5)
              .position(x: dotX, y: dotY)
          }
          .frame(height: 22)
          .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .fill(isNearAnchor ? AppTheme.accentMuted : AppTheme.surface)
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .stroke(isNearAnchor ? AppTheme.accent.opacity(0.75) : AppTheme.border, lineWidth: 1)
              )
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(anchor.displayName)
        .accessibilityLabel(anchor.displayName)
      }
    }
  }

  private func sliderRow<V: BinaryFloatingPoint>(
    title: String,
    valueText: String,
    value: Binding<V>,
    range: ClosedRange<V>
  ) -> some View where V.Stride: BinaryFloatingPoint {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title)
        Spacer()
        Text(valueText)
          .monospacedDigit()
      }
      .font(.system(size: 12))
      .foregroundStyle(AppTheme.textSecondary)
      Slider(value: value, in: range, onEditingChanged: onSliderEditing)
        .tint(AppTheme.accent)
        .accessibilityLabel(title)
    }
  }
}
