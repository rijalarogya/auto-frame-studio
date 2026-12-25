import CoreGraphics
import Foundation

/// Output canvas aspect presets selectable in the post-capture Composition inspector.
public enum CanvasAspectPreset: String, Codable, Equatable, Sendable, CaseIterable {
  case original
  case landscape16x9
  case portrait9x16
  case square1x1
  case classic4x3
  case portrait4x5

  public var displayName: String {
    switch self {
    case .original: "Original"
    case .landscape16x9: "16:9"
    case .portrait9x16: "9:16"
    case .square1x1: "1:1"
    case .classic4x3: "4:3"
    case .portrait4x5: "4:5"
    }
  }

  public var aspectRatio: CGFloat? {
    switch self {
    case .original: nil
    case .landscape16x9: 16.0 / 9.0
    case .portrait9x16: 9.0 / 16.0
    case .square1x1: 1.0
    case .classic4x3: 4.0 / 3.0
    case .portrait4x5: 4.0 / 5.0
    }
  }

  public func resolvedCanvasSize(original: CGSize) -> CGSize {
    switch self {
    case .original: original
    case .landscape16x9: CGSize(width: 1920, height: 1080)
    case .portrait9x16: CGSize(width: 1080, height: 1920)
    case .square1x1: CGSize(width: 1080, height: 1080)
    case .classic4x3: CGSize(width: 1440, height: 1080)
    case .portrait4x5: CGSize(width: 1080, height: 1350)
    }
  }
}

/// Procedural macOS silk-wave wallpaper presets rendered on-device in Core Image.
public enum MacWallpaperPreset: String, Codable, Equatable, Sendable, CaseIterable {
  case sonomaMeadow
  case tahoeGlass
  case sequoiaSunset
  case venturaRibbon
  case montereyAurora
  case bigSurPrism
  case silkPastel
  case cobaltSwirl
  case emeraldLagoon
  case velvetDusk
  case studioTitanium

  public static let defaultPreset: MacWallpaperPreset = .sonomaMeadow

  public var displayName: String {
    switch self {
    case .sonomaMeadow: "Sonoma Meadow"
    case .tahoeGlass: "Tahoe Glass"
    case .sequoiaSunset: "Sequoia Sunset"
    case .venturaRibbon: "Ventura Ribbon"
    case .montereyAurora: "Monterey Aurora"
    case .bigSurPrism: "Big Sur Prism"
    case .silkPastel: "Silk Pastel"
    case .cobaltSwirl: "Cobalt Swirl"
    case .emeraldLagoon: "Emerald Lagoon"
    case .velvetDusk: "Velvet Dusk"
    case .studioTitanium: "Studio Titanium"
    }
  }
}

/// Procedural macOS wallpaper background with optional blur.
public struct MacWallpaperBackground: Codable, Equatable, Sendable {
  public var preset: MacWallpaperPreset
  public var blurRadius: CGFloat {
    didSet {
      let clamped = Self.clampBlur(blurRadius)
      if clamped != blurRadius { blurRadius = clamped }
    }
  }

  public init(preset: MacWallpaperPreset = .defaultPreset, blurRadius: CGFloat = 0) {
    self.preset = preset
    self.blurRadius = Self.clampBlur(blurRadius)
  }

  private enum CodingKeys: String, CodingKey {
    case preset
    case blurRadius
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.preset = try container.decodeIfPresent(MacWallpaperPreset.self, forKey: .preset) ?? .defaultPreset
    let rawBlur = try container.decodeIfPresent(CGFloat.self, forKey: .blurRadius) ?? 0
    self.blurRadius = Self.clampBlur(rawBlur)
  }

  public static let `default` = MacWallpaperBackground(preset: .sonomaMeadow, blurRadius: 0)

  private static func clampBlur(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 0 }
    return min(24, max(0, value))
  }
}

/// Linear two- or three-stop background gradient oriented in degrees (`0°` = bottom-to-top, `90°` = left-to-right, `135°` = top-left to bottom-right).
public struct CompositionGradient: Codable, Equatable, Sendable {
  public var startHex: String
  public var midHex: String?
  public var endHex: String
  public var angleDegrees: Double

  public init(startHex: String, midHex: String? = nil, endHex: String, angleDegrees: Double = 135) {
    self.startHex = startHex
    self.midHex = midHex
    self.endHex = endHex
    self.angleDegrees = angleDegrees.isFinite ? angleDegrees : 135
  }

  private enum CodingKeys: String, CodingKey {
    case startHex
    case midHex
    case endHex
    case angleDegrees
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let startHex = try container.decode(String.self, forKey: .startHex)
    let midHex = try container.decodeIfPresent(String.self, forKey: .midHex)
    let endHex = try container.decode(String.self, forKey: .endHex)
    let angleDegrees = try container.decodeIfPresent(Double.self, forKey: .angleDegrees) ?? 135
    self.init(startHex: startHex, midHex: midHex, endHex: endHex, angleDegrees: angleDegrees)
  }

  public static let presets: [(name: String, gradient: CompositionGradient)] = [
    ("Sunset Orchid", CompositionGradient(startHex: "#F472B6", midHex: "#FB923C", endHex: "#FDE047", angleDegrees: 135)),
    ("Sonoma Breeze", CompositionGradient(startHex: "#1E3A8A", midHex: "#38BDF8", endHex: "#A3E635", angleDegrees: 135)),
    ("Iris Twilight", CompositionGradient(startHex: "#312E81", midHex: "#8B5CF6", endHex: "#F472B6", angleDegrees: 135)),
    ("Pacific Teal", CompositionGradient(startHex: "#0F766E", midHex: "#2DD4BF", endHex: "#BAE6FD", angleDegrees: 135)),
    ("Peach Sorbet", CompositionGradient(startHex: "#FB7185", midHex: "#FDBA74", endHex: "#FEF08A", angleDegrees: 130)),
    ("Cobalt Mist", CompositionGradient(startHex: "#1D4ED8", midHex: "#60A5FA", endHex: "#E0F2FE", angleDegrees: 140)),
    ("Lavender Cloud", CompositionGradient(startHex: "#C084FC", midHex: "#F9A8D4", endHex: "#FED7AA", angleDegrees: 135)),
    ("Emerald Glow", CompositionGradient(startHex: "#065F46", midHex: "#34D399", endHex: "#D9F99D", angleDegrees: 135)),
    ("Magenta Pulse", CompositionGradient(startHex: "#701A75", midHex: "#EC4899", endHex: "#F97316", angleDegrees: 135)),
    ("Nordic Silver", CompositionGradient(startHex: "#334155", midHex: "#94A3B8", endHex: "#F1F5F9", angleDegrees: 140)),
    ("Midnight Slate", CompositionGradient(startHex: "#0F172A", midHex: "#1E293B", endHex: "#475569", angleDegrees: 135)),
    ("Noir Violet", CompositionGradient(startHex: "#09090B", midHex: "#2E1065", endHex: "#6D28D9", angleDegrees: 140)),
  ]

  public static let defaultPreset: CompositionGradient = presets[0].gradient
}

/// Curated 18-swatch studio solid background palette (Studio Off-White `#F8FAFC` first).
public enum CompositionSolidPalette {
  public static let defaultHex = "#F8FAFC"

  public static let presets: [(name: String, hex: String)] = [
    ("Studio Off-White", "#F8FAFC"),
    ("Pure White", "#FFFFFF"),
    ("Warm Alabaster", "#F5F3EF"),
    ("Cool Mist", "#E2E8F0"),
    ("Soft Silver", "#CBD5E1"),
    ("Slate Gray", "#64748B"),
    ("Graphite", "#334155"),
    ("Midnight Slate", "#0F172A"),
    ("Studio Obsidian", "#111215"),
    ("Blush Rose", "#FCE7F3"),
    ("Coral Peach", "#FDBA74"),
    ("Sunlit Butter", "#FEF08A"),
    ("Meadow Lime", "#D9F99D"),
    ("Mint Frost", "#A7F3D0"),
    ("Sky Tint", "#BAE6FD"),
    ("Periwinkle", "#C7D2FE"),
    ("Soft Lilac", "#E9D5FF"),
    ("Deep Cobalt", "#1D4ED8"),
  ]
}

/// Local background wallpaper stored inside the `.afstudio` project package or referenced by absolute path.
public struct LocalBackgroundImage: Codable, Equatable, Sendable {
  public var relativePath: String?
  public var absolutePath: String?
  public var blurRadius: CGFloat {
    didSet {
      let clamped = Self.clampBlur(blurRadius)
      if clamped != blurRadius { blurRadius = clamped }
    }
  }

  public init(relativePath: String? = nil, absolutePath: String? = nil, blurRadius: CGFloat = 0) {
    self.relativePath = relativePath
    self.absolutePath = absolutePath
    self.blurRadius = Self.clampBlur(blurRadius)
  }

  private enum CodingKeys: String, CodingKey {
    case relativePath
    case absolutePath
    case blurRadius
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.relativePath = try container.decodeIfPresent(String.self, forKey: .relativePath)
    self.absolutePath = try container.decodeIfPresent(String.self, forKey: .absolutePath)
    let rawBlur = try container.decodeIfPresent(CGFloat.self, forKey: .blurRadius) ?? 0
    self.blurRadius = Self.clampBlur(rawBlur)
  }

  private static func clampBlur(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 0 }
    return min(24, max(0, value))
  }
}

public enum BackgroundKind: String, Codable, Equatable, Sendable, CaseIterable {
  case hidden
  case solid
  case gradient
  case localImage
  case wallpaper

  public var displayName: String {
    switch self {
    case .hidden: "Hidden"
    case .solid: "Solid"
    case .gradient: "Gradient"
    case .localImage: "Image"
    case .wallpaper: "Wallpaper"
    }
  }
}

public enum CompositionBackground: Codable, Equatable, Sendable {
  case hidden
  case solid(hex: String)
  case gradient(CompositionGradient)
  case localImage(LocalBackgroundImage)
  case wallpaper(MacWallpaperBackground)

  public var kind: BackgroundKind {
    switch self {
    case .hidden: .hidden
    case .solid: .solid
    case .gradient: .gradient
    case .localImage: .localImage
    case .wallpaper: .wallpaper
    }
  }

  public var isHidden: Bool {
    self == .hidden
  }

  public var isImageTab: Bool {
    switch self {
    case .wallpaper, .localImage: true
    case .hidden, .solid, .gradient: false
    }
  }
}

/// Non-destructive composition framing settings (canvas aspect, backdrop, padding, corner radius, and shadow).
public struct CompositionSettings: Codable, Equatable, Sendable {
  public static let defaultSplitCameraShare: CGFloat = 0.30
  public static let splitCameraShareRange: ClosedRange<CGFloat> = 0.22...0.50
  public static let visibleChromePadding: CGFloat = 0.05
  public static let visibleChromeCornerRadius: CGFloat = 18
  public static let visibleChromeShadowRadius: CGFloat = 28
  public static let visibleChromeShadowOpacity: Double = 0.45
  public static let solidPresets: [(name: String, hex: String)] = CompositionSolidPalette.presets

  public var aspectPreset: CanvasAspectPreset
  public var background: CompositionBackground
  /// Inset fraction of `min(canvasW, canvasH)` applied symmetrically on all four sides (`0...0.22`).
  public var padding: CGFloat {
    didSet {
      let clamped = Self.clampPadding(padding)
      if clamped != padding { padding = clamped }
    }
  }
  /// Reference rounded corner radius in pixels at 1080p (`0...64`).
  public var cornerRadius: CGFloat {
    didSet {
      let clamped = Self.clampRadius(cornerRadius)
      if clamped != cornerRadius { cornerRadius = clamped }
    }
  }
  /// Reference drop-shadow blur radius in pixels at 1080p (`0...64`).
  public var shadowRadius: CGFloat {
    didSet {
      let clamped = Self.clampRadius(shadowRadius)
      if clamped != shadowRadius { shadowRadius = clamped }
    }
  }
  /// Drop-shadow opacity (`0...1`).
  public var shadowOpacity: Double {
    didSet {
      let clamped = Self.clampOpacity(shadowOpacity)
      if clamped != shadowOpacity { shadowOpacity = clamped }
    }
  }
  /// Layout discriminator: `nil` = legacy v1 (exact backward-compatible reopen), `2` = balanced dual-card v2.
  public var layoutVersion: Int?
  /// Camera card share in balanced v2 split layouts (`0.22...0.50`, default `0.30`).
  public var splitCameraShare: CGFloat? {
    didSet {
      if let share = splitCameraShare {
        let clamped = Self.clampSplitCameraShare(share)
        if clamped != share { splitCameraShare = clamped }
      }
    }
  }

  public init(
    aspectPreset: CanvasAspectPreset = .original,
    background: CompositionBackground = .hidden,
    padding: CGFloat = 0,
    cornerRadius: CGFloat = 0,
    shadowRadius: CGFloat = 0,
    shadowOpacity: Double = 0,
    layoutVersion: Int? = nil,
    splitCameraShare: CGFloat? = nil
  ) {
    self.aspectPreset = aspectPreset
    self.background = background
    self.padding = Self.clampPadding(padding)
    self.cornerRadius = Self.clampRadius(cornerRadius)
    self.shadowRadius = Self.clampRadius(shadowRadius)
    self.shadowOpacity = Self.clampOpacity(shadowOpacity)
    self.layoutVersion = layoutVersion
    self.splitCameraShare = splitCameraShare.map(Self.clampSplitCameraShare)
  }

  private enum CodingKeys: String, CodingKey {
    case aspectPreset
    case background
    case padding
    case cornerRadius
    case shadowRadius
    case shadowOpacity
    case layoutVersion
    case splitCameraShare
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.aspectPreset = try container.decodeIfPresent(CanvasAspectPreset.self, forKey: .aspectPreset) ?? .original
    self.background = try container.decodeIfPresent(CompositionBackground.self, forKey: .background) ?? .hidden
    self.padding = Self.clampPadding(try container.decodeIfPresent(CGFloat.self, forKey: .padding) ?? 0)
    self.cornerRadius = Self.clampRadius(try container.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? 0)
    self.shadowRadius = Self.clampRadius(try container.decodeIfPresent(CGFloat.self, forKey: .shadowRadius) ?? 0)
    self.shadowOpacity = Self.clampOpacity(try container.decodeIfPresent(Double.self, forKey: .shadowOpacity) ?? 0)
    self.layoutVersion = try container.decodeIfPresent(Int.self, forKey: .layoutVersion)
    self.splitCameraShare = try container.decodeIfPresent(CGFloat.self, forKey: .splitCameraShare).map(Self.clampSplitCameraShare)
  }

  public static let `default` = CompositionSettings()

  public var isBalancedV2: Bool {
    (layoutVersion ?? 1) >= 2
  }

  public var resolvedSplitCameraShare: CGFloat {
    Self.clampSplitCameraShare(splitCameraShare ?? Self.defaultSplitCameraShare)
  }

  public static func balancedSplitDefault(
    splitCameraShare: CGFloat = defaultSplitCameraShare,
    background: CompositionBackground = .wallpaper(.default)
  ) -> CompositionSettings {
    let isHidden = background.isHidden
    return CompositionSettings(
      aspectPreset: .original,
      background: background,
      padding: isHidden ? 0 : visibleChromePadding,
      cornerRadius: isHidden ? 0 : visibleChromeCornerRadius,
      shadowRadius: isHidden ? 0 : visibleChromeShadowRadius,
      shadowOpacity: isHidden ? 0 : visibleChromeShadowOpacity,
      layoutVersion: 2,
      splitCameraShare: splitCameraShare
    )
  }

  public mutating func applyBackgroundWithSmartChrome(_ newBackground: CompositionBackground) {
    layoutVersion = max(layoutVersion ?? 2, 2)
    let wasHidden = background.isHidden
    let hasZeroChrome = padding <= 0.0001
      && cornerRadius <= 0.01
      && (shadowRadius <= 0.01 || shadowOpacity <= 0.001)

    if newBackground.isHidden {
      background = .hidden
      padding = 0
      cornerRadius = 0
      shadowRadius = 0
      shadowOpacity = 0
    } else if wasHidden || hasZeroChrome {
      background = newBackground
      padding = Self.visibleChromePadding
      cornerRadius = Self.visibleChromeCornerRadius
      shadowRadius = Self.visibleChromeShadowRadius
      shadowOpacity = Self.visibleChromeShadowOpacity
    } else {
      background = newBackground
    }
  }

  public var isIdentity: Bool {
    !isBalancedV2
      && aspectPreset == .original
      && background == .hidden
      && padding <= 0.0001
      && cornerRadius <= 0.01
      && (shadowRadius <= 0.01 || shadowOpacity <= 0.001)
  }

  public func effectiveCanvasSize(original: CGSize) -> CGSize {
    aspectPreset.resolvedCanvasSize(original: original)
  }

  /// Insets `canvasSize` equally on all four sides by `min(w, h) * padding`, ensuring positive dimensions (`>= 2`).
  public func stageRect(in canvasSize: CGSize) -> CGRect {
    let safeW = canvasSize.width.isFinite ? max(2, canvasSize.width) : 2
    let safeH = canvasSize.height.isFinite ? max(2, canvasSize.height) : 2
    let clampedPad = Self.clampPadding(padding)
    let inset = min(safeW, safeH) * clampedPad
    let width = max(2, safeW - inset * 2)
    let height = max(2, safeH - inset * 2)
    let x = (safeW - width) / 2
    let y = (safeH - height) / 2
    return CGRect(x: x, y: y, width: width, height: height)
  }

  /// Fits `sourceSize` inside `stageRect`. When `fill` is `false`, contain-fits centered so
  /// rounded corners and drop shadows hug the actual video frame without letterbox bars.
  public func fittedContentRect(sourceSize: CGSize, in stageRect: CGRect, fill: Bool) -> CGRect {
    guard !fill,
      sourceSize.width.isFinite, sourceSize.height.isFinite,
      sourceSize.width > 0, sourceSize.height > 0,
      stageRect.width.isFinite, stageRect.height.isFinite,
      stageRect.width > 0, stageRect.height > 0
    else {
      return stageRect
    }
    let scale = min(stageRect.width / sourceSize.width, stageRect.height / sourceSize.height)
    let fittedWidth = min(stageRect.width, max(1, sourceSize.width * scale))
    let fittedHeight = min(stageRect.height, max(1, sourceSize.height * scale))
    let x = stageRect.minX + (stageRect.width - fittedWidth) / 2
    let y = stageRect.minY + (stageRect.height - fittedHeight) / 2
    return CGRect(x: x, y: y, width: fittedWidth, height: fittedHeight)
  }

  public static func clampSplitCameraShare(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return defaultSplitCameraShare }
    return min(splitCameraShareRange.upperBound, max(splitCameraShareRange.lowerBound, value))
  }

  private static func clampPadding(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 0 }
    return min(0.22, max(0, value))
  }

  private static func clampRadius(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 0 }
    return min(64, max(0, value))
  }

  private static func clampOpacity(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    return min(1, max(0, value))
  }
}

extension ProjectManifest {
  public func loadComposition() -> CompositionSettings {
    guard let data = compositionJSON else { return .default }
    return (try? JSONDecoder().decode(CompositionSettings.self, from: data)) ?? .default
  }

  public mutating func saveComposition(_ settings: CompositionSettings) {
    compositionJSON = try? JSONEncoder().encode(settings)
    bumpRevision()
  }
}
