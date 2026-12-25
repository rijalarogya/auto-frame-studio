import CoreGraphics
import CoreImage
import Foundation
import FrameCore
import ImageIO
import Metal

public enum CompositionRendererError: Error, LocalizedError, Equatable, Sendable {
  case unreadableImage(String)

  public var errorDescription: String? {
    switch self {
    case .unreadableImage(let name):
      "Could not read \"\(name)\" as an image."
    }
  }
}

/// Core Image backdrop, procedural macOS silk-wave wallpapers, 3-stop smooth gradients,
/// silent TPDF anti-banding dither, 2-pass dual-card compositing, and local background import.
/// Thread-safe and shared across live preview, timeline review playback, and offline export.
public enum CompositionRenderer {
  public struct FramedLayerItem {
    public let image: CIImage
    public let frameRectCI: CGRect
    public let cornerRadiusPx: CGFloat
    public let shape: CameraShape
    public let opacity: Double

    public init(
      image: CIImage,
      frameRectCI: CGRect,
      cornerRadiusPx: CGFloat,
      shape: CameraShape = .roundedRectangle,
      opacity: Double = 1.0
    ) {
      self.image = image
      self.frameRectCI = frameRectCI
      self.cornerRadiusPx = cornerRadiusPx
      self.shape = shape
      self.opacity = opacity
    }
  }

  private struct ImageCacheKey: Hashable, Sendable {
    let path: String
    let modificationTimestamp: TimeInterval?
    let fileSize: Int64?
  }

  private struct CachedImageEntry: Sendable {
    let cgImage: CGImage
    let orientation: Int32
  }

  private struct MaskCacheKey: Hashable, Sendable {
    let canvasWidth: Int
    let canvasHeight: Int
    let frameX: CGFloat
    let frameY: CGFloat
    let frameWidth: CGFloat
    let frameHeight: CGFloat
    let cornerRadiusPx: CGFloat
    let shape: CameraShape
  }

  private enum BackdropCacheKind: Hashable, Sendable {
    case wallpaper(preset: MacWallpaperPreset, blurDeci: Int)
    case gradient(startHex: String, midHex: String?, endHex: String, angleDeci: Int)
  }

  private struct BackdropCacheKey: Hashable, Sendable {
    let kind: BackdropCacheKind
    let width: Int
    let height: Int
  }

  private struct CachedBackdropEntry: Sendable {
    let cgImage: CGImage
    let byteCount: Int
  }

  private struct ThumbnailCacheKey: Hashable, Sendable {
    let preset: MacWallpaperPreset
    let width: Int
    let height: Int
  }

  private struct RGBColor: Sendable {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    func ciColor(alpha: CGFloat = 1.0, colorSpace: CGColorSpace) -> CIColor {
      CIColor(red: r, green: g, blue: b, alpha: alpha, colorSpace: colorSpace)
        ?? CIColor(red: r, green: g, blue: b, alpha: alpha)
    }
  }

  private struct SilkRibbonSpec: Sendable {
    let hex: String
    let alpha: CGFloat
    let centerX: CGFloat
    let centerY: CGFloat
    let radiusX: CGFloat
    let radiusY: CGFloat
    let angleDegrees: CGFloat
    let screenBlend: Bool
  }

  private struct WallpaperRecipe: Sendable {
    let baseStartHex: String
    let baseMidHex: String
    let baseEndHex: String
    let baseAngleDegrees: Double
    let ribbons: [SilkRibbonSpec]
    let warpCenterX: CGFloat
    let warpCenterY: CGFloat
    let warpRadiusFactor: CGFloat
    let warpAngleRadians: CGFloat
    let secondaryWarpCenterX: CGFloat?
    let secondaryWarpCenterY: CGFloat?
    let secondaryWarpAngleRadians: CGFloat
  }

  private final class CacheStore: @unchecked Sendable {
    private let lock = NSLock()
    private let renderContext: CIContext

    private var images: [ImageCacheKey: CachedImageEntry] = [:]
    private var imageOrder: [ImageCacheKey] = []
    private var masks: [MaskCacheKey: CGImage] = [:]
    private var maskOrder: [MaskCacheKey] = []

    private var backdrops: [BackdropCacheKey: CachedBackdropEntry] = [:]
    private var backdropOrder: [BackdropCacheKey] = []
    private var totalBackdropBytes: Int = 0

    private var thumbnails: [ThumbnailCacheKey: CGImage] = [:]
    private var thumbnailOrder: [ThumbnailCacheKey] = []

    private var ditherTileCG: CGImage?

    private let maxImageEntries = 16
    private let maxMaskEntries = 24
    private let maxBackdropEntries = 6
    private let maxBackdropBytes = 96 * 1024 * 1024
    private let maxThumbnailEntries = 32

    init(colorSpace: CGColorSpace) {
      let options: [CIContextOption: Any] = [
        .workingColorSpace: colorSpace,
        .outputColorSpace: colorSpace,
        .cacheIntermediates: false,
      ]
      if let device = MTLCreateSystemDefaultDevice() {
        self.renderContext = CIContext(mtlDevice: device, options: options)
      } else {
        self.renderContext = CIContext(options: options)
      }
    }

    func createCGImage(_ image: CIImage, from rect: CGRect) -> CGImage? {
      renderContext.createCGImage(image, from: rect)
    }

    func ditherTile(build: () -> CGImage?) -> CGImage? {
      lock.lock()
      if let existing = ditherTileCG {
        lock.unlock()
        return existing
      }
      lock.unlock()

      guard let created = build() else { return nil }
      lock.lock()
      if ditherTileCG == nil {
        ditherTileCG = created
      }
      let result = ditherTileCG
      lock.unlock()
      return result
    }

    func image(for key: ImageCacheKey) -> CachedImageEntry? {
      lock.lock()
      defer { lock.unlock() }
      return images[key]
    }

    func storeImage(_ entry: CachedImageEntry, for key: ImageCacheKey) {
      lock.lock()
      defer { lock.unlock() }
      if images[key] == nil {
        imageOrder.append(key)
        while imageOrder.count > maxImageEntries {
          let evicted = imageOrder.removeFirst()
          images.removeValue(forKey: evicted)
        }
      }
      images[key] = entry
    }

    func removeImages(forPath path: String) {
      lock.lock()
      defer { lock.unlock() }
      let matching = imageOrder.filter { $0.path == path }
      for key in matching {
        images.removeValue(forKey: key)
      }
      imageOrder.removeAll { $0.path == path }
    }

    func mask(for key: MaskCacheKey) -> CGImage? {
      lock.lock()
      defer { lock.unlock() }
      guard let hit = masks[key] else { return nil }
      if let idx = maskOrder.firstIndex(of: key) {
        maskOrder.remove(at: idx)
        maskOrder.append(key)
      }
      return hit
    }

    func storeMask(_ mask: CGImage, for key: MaskCacheKey) {
      lock.lock()
      defer { lock.unlock() }
      if let idx = maskOrder.firstIndex(of: key) {
        maskOrder.remove(at: idx)
      }
      maskOrder.append(key)
      masks[key] = mask
      while maskOrder.count > maxMaskEntries {
        let evicted = maskOrder.removeFirst()
        masks.removeValue(forKey: evicted)
      }
    }

    /// True LRU lookup: touches the accessed entry to the most-recently-used tail.
    func backdrop(for key: BackdropCacheKey) -> CGImage? {
      lock.lock()
      defer { lock.unlock() }
      guard let entry = backdrops[key] else { return nil }
      if let idx = backdropOrder.firstIndex(of: key) {
        backdropOrder.remove(at: idx)
        backdropOrder.append(key)
      }
      return entry.cgImage
    }

    /// True LRU insertion enforcing both `count <= 6` and `totalBytes <= 96 MB`.
    func storeBackdrop(_ cgImage: CGImage, byteCount: Int, for key: BackdropCacheKey) {
      guard byteCount > 0, byteCount <= maxBackdropBytes else { return }
      lock.lock()
      defer { lock.unlock() }
      if let existing = backdrops.removeValue(forKey: key) {
        totalBackdropBytes = max(0, totalBackdropBytes - existing.byteCount)
        backdropOrder.removeAll { $0 == key }
      }
      backdrops[key] = CachedBackdropEntry(cgImage: cgImage, byteCount: byteCount)
      backdropOrder.append(key)
      totalBackdropBytes += byteCount

      while backdropOrder.count > maxBackdropEntries || totalBackdropBytes > maxBackdropBytes {
        guard !backdropOrder.isEmpty else { break }
        let evictedKey = backdropOrder.removeFirst()
        if let evicted = backdrops.removeValue(forKey: evictedKey) {
          totalBackdropBytes = max(0, totalBackdropBytes - evicted.byteCount)
        }
      }
    }

    func thumbnail(for key: ThumbnailCacheKey) -> CGImage? {
      lock.lock()
      defer { lock.unlock() }
      guard let hit = thumbnails[key] else { return nil }
      if let idx = thumbnailOrder.firstIndex(of: key) {
        thumbnailOrder.remove(at: idx)
        thumbnailOrder.append(key)
      }
      return hit
    }

    func storeThumbnail(_ cgImage: CGImage, for key: ThumbnailCacheKey) {
      lock.lock()
      defer { lock.unlock() }
      if let idx = thumbnailOrder.firstIndex(of: key) {
        thumbnailOrder.remove(at: idx)
      }
      thumbnailOrder.append(key)
      thumbnails[key] = cgImage
      while thumbnailOrder.count > maxThumbnailEntries {
        let evicted = thumbnailOrder.removeFirst()
        thumbnails.removeValue(forKey: evicted)
      }
    }

    func clear() {
      lock.lock()
      defer { lock.unlock() }
      images.removeAll()
      imageOrder.removeAll()
      masks.removeAll()
      maskOrder.removeAll()
      backdrops.removeAll()
      backdropOrder.removeAll()
      totalBackdropBytes = 0
      thumbnails.removeAll()
      thumbnailOrder.removeAll()
    }
  }

  private static var sRGBColorSpace: CGColorSpace {
    CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  }

  private static let cache = CacheStore(colorSpace: sRGBColorSpace)

  private static let legacyDarkRGB = RGBColor(r: 0.067, g: 0.071, b: 0.082)

  private static var legacyDarkColor: CIColor {
    legacyDarkRGB.ciColor(alpha: 1.0, colorSpace: sRGBColorSpace)
  }

  /// Resolves a local background image path, preferring a package-relative file before falling back to `absolutePath`.
  public static func resolveImageURL(for image: LocalBackgroundImage, packageRootURL: URL?) -> URL? {
    let fm = FileManager.default
    if let rel = image.relativePath?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rel.isEmpty,
      let root = packageRootURL
    {
      let candidate = root.appendingPathComponent(rel).standardizedFileURL
      if fm.fileExists(atPath: candidate.path) {
        return candidate
      }
    }
    if let abs = image.absolutePath?.trimmingCharacters(in: .whitespacesAndNewlines),
      !abs.isEmpty
    {
      let candidate = URL(fileURLWithPath: abs).standardizedFileURL
      if fm.fileExists(atPath: candidate.path) {
        return candidate
      }
    }
    return nil
  }

  /// Renders and caches a crisp thumbnail for any procedural `MacWallpaperPreset` for inspector tiles.
  public static func wallpaperThumbnail(
    preset: MacWallpaperPreset,
    size: CGSize = CGSize(width: 120, height: 84)
  ) -> CGImage? {
    let w = max(1, Int((size.width.isFinite ? size.width : 120).rounded()))
    let h = max(1, Int((size.height.isFinite ? size.height : 84).rounded()))
    let key = ThumbnailCacheKey(preset: preset, width: w, height: h)
    if let cached = cache.thumbnail(for: key) {
      return cached
    }
    let extent = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
    let wallpaperCI = renderWallpaperCI(
      preset: preset,
      blurRadius: 0,
      canvasExtent: extent,
      applyDither: false
    )
    guard let rendered = cache.createCGImage(wallpaperCI, from: extent) else {
      return nil
    }
    cache.storeThumbnail(rendered, for: key)
    return rendered
  }

  /// Renders the canvas backdrop for `settings` cropped strictly to `(0, 0, canvasSize.width, canvasSize.height)`.
  public static func renderBackground(
    settings: CompositionSettings,
    canvasSize: CGSize,
    packageRootURL: URL?
  ) -> CIImage {
    let safeW = canvasSize.width.isFinite ? max(1, canvasSize.width) : 1
    let safeH = canvasSize.height.isFinite ? max(1, canvasSize.height) : 1
    let canvasExtent = CGRect(x: 0, y: 0, width: safeW, height: safeH)

    switch settings.background {
    case .hidden:
      return CIImage(color: legacyDarkColor).cropped(to: canvasExtent)

    case .solid(let hex):
      let color = parseHexCIColor(hex) ?? legacyDarkColor
      return CIImage(color: color).cropped(to: canvasExtent)

    case .gradient(let grad):
      return renderCachedGradient(grad, canvasExtent: canvasExtent)

    case .wallpaper(let wallpaper):
      return renderCachedWallpaper(wallpaper, canvasExtent: canvasExtent)

    case .localImage(let img):
      guard let url = resolveImageURL(for: img, packageRootURL: packageRootURL),
        let rawImage = loadCachedCIImage(at: url),
        rawImage.extent.width > 0,
        rawImage.extent.height > 0
      else {
        return CIImage(color: legacyDarkColor).cropped(to: canvasExtent)
      }

      let ext = rawImage.extent
      let translated = rawImage.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
      let scale = max(canvasExtent.width / ext.width, canvasExtent.height / ext.height)
      let scaledW = ext.width * scale
      let scaledH = ext.height * scale
      let offsetX = (canvasExtent.width - scaledW) / 2
      let offsetY = (canvasExtent.height - scaledH) / 2
      var fitted = translated.transformed(
        by: CGAffineTransform(scaleX: scale, y: scale)
          .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
      ).cropped(to: canvasExtent)

      let clampedBlur = img.blurRadius.isFinite ? min(24, max(0, img.blurRadius)) : 0
      if clampedBlur > 0.01 {
        let unit = max(0.25, min(canvasExtent.width, canvasExtent.height) / 1080.0)
        let sigma = Double(clampedBlur * unit)
        fitted = fitted
          .clampedToExtent()
          .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma])
          .cropped(to: canvasExtent)
      }
      return fitted
    }
  }

  /// Composites a single framed foreground layer over `background` with optional resolution-scaled rounded corners and drop shadow.
  /// Preserved intact for backward-compatible legacy v1 callers and tests.
  public static func compositeFramedLayer(
    _ layerImage: CIImage,
    over background: CIImage,
    frameRectCI: CGRect,
    canvasExtent: CGRect,
    cornerRadiusRefPx: CGFloat,
    shadowRadiusRefPx: CGFloat,
    shadowOpacity: Double
  ) -> CIImage {
    guard frameRectCI.width.isFinite, frameRectCI.height.isFinite,
      frameRectCI.width > 0, frameRectCI.height > 0
    else {
      return background.cropped(to: canvasExtent)
    }

    let clampedCorner = cornerRadiusRefPx.isFinite ? min(64, max(0, cornerRadiusRefPx)) : 0
    let clampedShadowRadius = shadowRadiusRefPx.isFinite ? min(64, max(0, shadowRadiusRefPx)) : 0
    let clampedShadowOpacity = shadowOpacity.isFinite ? min(1, max(0, shadowOpacity)) : 0

    let hasRoundedCorners = clampedCorner > 0.01
    let hasShadow = clampedShadowRadius > 0.01 && clampedShadowOpacity > 0.001

    // Fast legacy path: zero extra passes when neither rounded corners nor drop shadow are active.
    guard hasRoundedCorners || hasShadow else {
      return layerImage
        .cropped(to: frameRectCI)
        .composited(over: background)
        .cropped(to: canvasExtent)
    }

    let unit = min(canvasExtent.width, canvasExtent.height) / 1080.0
    let maxCorner = max(0, min(frameRectCI.width, frameRectCI.height) * 0.5 - 0.001)
    let cornerPx = min(maxCorner, clampedCorner * unit)
    let shadowPx = clampedShadowRadius * unit

    guard let maskCG = shapeMask(
      canvasExtent: canvasExtent,
      frameRectCI: frameRectCI,
      cornerRadiusPx: cornerPx,
      shape: hasRoundedCorners ? .roundedRectangle : .rectangle
    ) else {
      return layerImage
        .cropped(to: frameRectCI)
        .composited(over: background)
        .cropped(to: canvasExtent)
    }

    var maskCI = CIImage(cgImage: maskCG)
    if canvasExtent.minX != 0 || canvasExtent.minY != 0 {
      maskCI = maskCI.transformed(by: CGAffineTransform(translationX: canvasExtent.minX, y: canvasExtent.minY))
    }

    var base = background.cropped(to: canvasExtent)
    if hasShadow {
      let shadowShape = maskCI.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(clampedShadowOpacity)),
        "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
      ])
      let blurredShadow = shadowShape.applyingFilter("CIGaussianBlur", parameters: [
        kCIInputRadiusKey: Double(shadowPx),
      ])
      let shadowOffsetY = -min(14.0, clampedShadowRadius * 0.35) * unit
      let shiftedShadow = blurredShadow.transformed(by: CGAffineTransform(translationX: 0, y: shadowOffsetY))
      base = shiftedShadow.composited(over: base).cropped(to: canvasExtent)
    }

    let croppedLayer = layerImage.cropped(to: frameRectCI)
    if hasRoundedCorners {
      let coversFrame = croppedLayer.extent.width >= frameRectCI.width - 1
        && croppedLayer.extent.height >= frameRectCI.height - 1
        && abs(croppedLayer.extent.minX - frameRectCI.minX) <= 1
        && abs(croppedLayer.extent.minY - frameRectCI.minY) <= 1
      let foreground = coversFrame ? croppedLayer.clampedToExtent() : croppedLayer
      let maskedLayer = foreground.applyingFilter("CISourceInCompositing", parameters: [
        kCIInputBackgroundImageKey: maskCI,
      ])
      return maskedLayer.composited(over: base).cropped(to: canvasExtent)
    } else {
      return croppedLayer.composited(over: base).cropped(to: canvasExtent)
    }
  }

  /// 2-pass multi-card compositor:
  /// Pass 1 renders every card's drop shadow onto `background` first so adjacent split cards
  /// never darken each other; Pass 2 composites every anti-aliased masked card cleanly on top.
  public static func compositeFramedLayers(
    _ layers: [FramedLayerItem],
    over background: CIImage,
    canvasExtent: CGRect,
    shadowRadiusRefPx: CGFloat,
    shadowOpacity: Double
  ) -> CIImage {
    let validLayers = layers.filter { item in
      item.frameRectCI.width.isFinite
        && item.frameRectCI.height.isFinite
        && item.frameRectCI.width > 0.5
        && item.frameRectCI.height > 0.5
        && item.opacity.isFinite
        && item.opacity > 0.001
    }
    guard !validLayers.isEmpty else {
      return background.cropped(to: canvasExtent)
    }

    let unit = min(canvasExtent.width, canvasExtent.height) / 1080.0
    let clampedShadowRadius = shadowRadiusRefPx.isFinite ? min(64, max(0, shadowRadiusRefPx)) : 0
    let clampedShadowOpacity = shadowOpacity.isFinite ? min(1, max(0, shadowOpacity)) : 0
    let hasShadow = clampedShadowRadius > 0.01 && clampedShadowOpacity > 0.001
    let shadowPx = clampedShadowRadius * unit
    let shadowOffsetY = -min(14.0, clampedShadowRadius * 0.35) * unit

    struct PreparedLayer {
      let item: FramedLayerItem
      let opacity: Double
      let maskCI: CIImage?
      let needsMask: Bool
    }

    let prepared: [PreparedLayer] = validLayers.map { item in
      let clampedOpacity = min(1.0, max(0.0, item.opacity))
      let cornerPx = item.cornerRadiusPx.isFinite ? max(0, item.cornerRadiusPx) : 0
      let needsShapeMask = item.shape == .circle
        || (item.shape == .roundedRectangle && cornerPx > 0.01)
      let needsMask = needsShapeMask || hasShadow || clampedOpacity < 0.999

      var maskCI: CIImage?
      if needsMask,
        let maskCG = shapeMask(
          canvasExtent: canvasExtent,
          frameRectCI: item.frameRectCI,
          cornerRadiusPx: cornerPx,
          shape: item.shape
        )
      {
        var m = CIImage(cgImage: maskCG)
        if canvasExtent.minX != 0 || canvasExtent.minY != 0 {
          m = m.transformed(by: CGAffineTransform(translationX: canvasExtent.minX, y: canvasExtent.minY))
        }
        maskCI = m
      }
      return PreparedLayer(item: item, opacity: clampedOpacity, maskCI: maskCI, needsMask: needsShapeMask)
    }

    var base = background.cropped(to: canvasExtent)

    // Pass 1: Render ALL drop shadows onto the backdrop before placing any foreground card.
    if hasShadow {
      for entry in prepared {
        guard let maskCI = entry.maskCI else { continue }
        let layerShadowAlpha = clampedShadowOpacity * entry.opacity
        guard layerShadowAlpha > 0.001 else { continue }
        let shadowShape = maskCI.applyingFilter("CIColorMatrix", parameters: [
          "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
          "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
          "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
          "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(layerShadowAlpha)),
          "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
        let blurredShadow = shadowShape.applyingFilter("CIGaussianBlur", parameters: [
          kCIInputRadiusKey: Double(shadowPx),
        ])
        let shiftedShadow = blurredShadow.transformed(by: CGAffineTransform(translationX: 0, y: shadowOffsetY))
        base = shiftedShadow.composited(over: base).cropped(to: canvasExtent)
      }
    }

    // Pass 2: Composite ALL masked cards cleanly over the shadowed backdrop in order.
    for entry in prepared {
      let frameRectCI = entry.item.frameRectCI
      let croppedLayer = entry.item.image.cropped(to: frameRectCI)
      let coversFrame = croppedLayer.extent.width >= frameRectCI.width - 1
        && croppedLayer.extent.height >= frameRectCI.height - 1
        && abs(croppedLayer.extent.minX - frameRectCI.minX) <= 1
        && abs(croppedLayer.extent.minY - frameRectCI.minY) <= 1

      if let maskCI = entry.maskCI, (entry.needsMask || entry.opacity < 0.999) {
        let foreground = coversFrame
          ? croppedLayer.clampedToExtent().cropped(to: frameRectCI.insetBy(dx: -2, dy: -2))
          : croppedLayer
        let effectiveMask: CIImage
        if entry.opacity < 0.999 {
          effectiveMask = maskCI.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(entry.opacity)),
          ])
        } else {
          effectiveMask = maskCI
        }
        let maskedLayer = foreground.applyingFilter("CISourceInCompositing", parameters: [
          kCIInputBackgroundImageKey: effectiveMask,
        ])
        base = maskedLayer.composited(over: base).cropped(to: canvasExtent)
      } else {
        base = croppedLayer.composited(over: base).cropped(to: canvasExtent)
      }
    }

    return base.cropped(to: canvasExtent)
  }

  /// Copies a validated local image into `package.mediaDirectoryURL` as `background.<ext>`,
  /// atomically replacing any prior `background.*` file and clearing stale cache entries.
  public static func importBackgroundImage(
    from sourceURL: URL,
    into package: ProjectPackage
  ) throws -> LocalBackgroundImage {
    try package.ensureDirectories()

    let didAccess = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if didAccess {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    let data = try Data(contentsOf: sourceURL)
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0,
      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    else {
      throw CompositionRendererError.unreadableImage(sourceURL.lastPathComponent)
    }

    let ext = resolvedFileExtension(for: sourceURL, imageSource: source)
    let filename = "background.\(ext)"
    let destinationURL = package.mediaDirectoryURL.appendingPathComponent(filename).standardizedFileURL

    try data.write(to: destinationURL, options: .atomic)
    cache.removeImages(forPath: destinationURL.path)

    let fm = FileManager.default
    if let items = try? fm.contentsOfDirectory(at: package.mediaDirectoryURL, includingPropertiesForKeys: nil) {
      for item in items {
        let standardized = item.standardizedFileURL
        guard standardized != destinationURL else { continue }
        if standardized.deletingPathExtension().lastPathComponent == "background" {
          try? fm.removeItem(at: standardized)
          cache.removeImages(forPath: standardized.path)
        }
      }
    }

    return LocalBackgroundImage(relativePath: "media/\(filename)", absolutePath: nil, blurRadius: 0)
  }

  /// Clears cached decoded background images, rendered backdrops, thumbnails, and masks.
  public static func clearCache() {
    cache.clear()
  }

  // MARK: - Cached Backdrop & Procedural Wallpaper Rendering

  private static func renderCachedWallpaper(
    _ wallpaper: MacWallpaperBackground,
    canvasExtent: CGRect
  ) -> CIImage {
    let w = max(1, Int(canvasExtent.width.rounded()))
    let h = max(1, Int(canvasExtent.height.rounded()))
    let clampedBlur = wallpaper.blurRadius.isFinite ? min(24, max(0, wallpaper.blurRadius)) : 0
    let blurDeci = Int((clampedBlur * 10.0).rounded())
    let key = BackdropCacheKey(
      kind: .wallpaper(preset: wallpaper.preset, blurDeci: blurDeci),
      width: w,
      height: h
    )

    if let cachedCG = cache.backdrop(for: key) {
      return CIImage(cgImage: cachedCG).cropped(to: canvasExtent)
    }

    let renderExtent = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
    let generated = renderWallpaperCI(
      preset: wallpaper.preset,
      blurRadius: CGFloat(blurDeci) / 10.0,
      canvasExtent: renderExtent,
      applyDither: true
    )

    if let cgImage = cache.createCGImage(generated, from: renderExtent) {
      cache.storeBackdrop(cgImage, byteCount: w * h * 4, for: key)
      return CIImage(cgImage: cgImage).cropped(to: canvasExtent)
    }
    return generated.cropped(to: canvasExtent)
  }

  private static func renderCachedGradient(
    _ grad: CompositionGradient,
    canvasExtent: CGRect
  ) -> CIImage {
    let w = max(1, Int(canvasExtent.width.rounded()))
    let h = max(1, Int(canvasExtent.height.rounded()))
    let angle = grad.angleDegrees.isFinite ? grad.angleDegrees : 135
    let angleDeci = Int((angle * 10.0).rounded())
    let key = BackdropCacheKey(
      kind: .gradient(
        startHex: grad.startHex.uppercased(),
        midHex: grad.midHex?.uppercased(),
        endHex: grad.endHex.uppercased(),
        angleDeci: angleDeci
      ),
      width: w,
      height: h
    )

    if let cachedCG = cache.backdrop(for: key) {
      return CIImage(cgImage: cachedCG).cropped(to: canvasExtent)
    }

    let renderExtent = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
    let raw = renderGradient(grad, canvasExtent: renderExtent)
    let dithered = applyTPDFDither(to: raw, canvasExtent: renderExtent)

    if let cgImage = cache.createCGImage(dithered, from: renderExtent) {
      cache.storeBackdrop(cgImage, byteCount: w * h * 4, for: key)
      return CIImage(cgImage: cgImage).cropped(to: canvasExtent)
    }
    return dithered.cropped(to: canvasExtent)
  }

  private static func renderWallpaperCI(
    preset: MacWallpaperPreset,
    blurRadius: CGFloat,
    canvasExtent: CGRect,
    applyDither: Bool
  ) -> CIImage {
    let recipe = wallpaperRecipe(for: preset)
    let w = canvasExtent.width
    let h = canvasExtent.height
    let refDim = sqrt(max(1.0, w * h))

    // 1. Infinite-extent smooth 3-stop atmospheric base gradient.
    var field = renderThreeStopLinearField(
      startHex: recipe.baseStartHex,
      midHex: recipe.baseMidHex,
      endHex: recipe.baseEndHex,
      angleDegrees: recipe.baseAngleDegrees,
      canvasExtent: canvasExtent
    )

    // 2. Layered broad, sweeping silk-wave ribbons (same-RGB transparent edge falloff prevents dark fringing).
    for ribbon in recipe.ribbons {
      let rgb = parseHexRGB(ribbon.hex) ?? legacyDarkRGB
      let inner = rgb.ciColor(alpha: ribbon.alpha, colorSpace: sRGBColorSpace)
      let outer = rgb.ciColor(alpha: 0.0, colorSpace: sRGBColorSpace)
      guard let unitGauss = CIFilter(name: "CIGaussianGradient", parameters: [
        "inputCenter": CIVector(x: 0, y: 0),
        "inputRadius": 1.0,
        "inputColor0": inner,
        "inputColor1": outer,
      ])?.outputImage else { continue }

      let rx = max(1.0, ribbon.radiusX * refDim)
      let ry = max(1.0, ribbon.radiusY * refDim)
      let rad = ribbon.angleDegrees * .pi / 180.0
      let cx = canvasExtent.minX + ribbon.centerX * w
      let cy = canvasExtent.minY + ribbon.centerY * h

      let xform = CGAffineTransform(scaleX: rx, y: ry)
        .concatenating(CGAffineTransform(rotationAngle: rad))
        .concatenating(CGAffineTransform(translationX: cx, y: cy))
      let shaped = unitGauss.transformed(by: xform)

      if ribbon.screenBlend {
        field = shaped.applyingFilter("CIScreenBlendMode", parameters: [
          kCIInputBackgroundImageKey: field,
        ])
      } else {
        field = shaped.composited(over: field)
      }
    }

    // 3. Sweeping wide-radius silk-wave curvature bends ribbons into sculptural macOS satin folds.
    let warpRadius = max(w, h) * recipe.warpRadiusFactor
    if abs(recipe.warpAngleRadians) > 0.001, warpRadius > 1 {
      let warpCenter = CIVector(
        x: canvasExtent.minX + recipe.warpCenterX * w,
        y: canvasExtent.minY + recipe.warpCenterY * h
      )
      field = field.applyingFilter("CITwirlDistortion", parameters: [
        kCIInputCenterKey: warpCenter,
        kCIInputRadiusKey: Double(warpRadius),
        kCIInputAngleKey: Double(recipe.warpAngleRadians),
      ])
    }
    if let sx = recipe.secondaryWarpCenterX, let sy = recipe.secondaryWarpCenterY,
      abs(recipe.secondaryWarpAngleRadians) > 0.001, warpRadius > 1
    {
      let warpCenter2 = CIVector(
        x: canvasExtent.minX + sx * w,
        y: canvasExtent.minY + sy * h
      )
      field = field.applyingFilter("CITwirlDistortion", parameters: [
        kCIInputCenterKey: warpCenter2,
        kCIInputRadiusKey: Double(warpRadius * 0.88),
        kCIInputAngleKey: Double(recipe.secondaryWarpAngleRadians),
      ])
    }

    var cropped = field.cropped(to: canvasExtent)

    // 4. Optional user blur (matching LocalBackgroundImage unit scaling).
    let clampedBlur = blurRadius.isFinite ? min(24, max(0, blurRadius)) : 0
    if clampedBlur > 0.01 {
      let unit = max(0.25, min(w, h) / 1080.0)
      let sigma = Double(clampedBlur * unit)
      cropped = cropped
        .clampedToExtent()
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma])
        .cropped(to: canvasExtent)
    }

    // 5. Silent anti-banding TPDF dither applied last so blur never washes it out.
    if applyDither {
      cropped = applyTPDFDither(to: cropped, canvasExtent: canvasExtent)
    }
    return cropped.cropped(to: canvasExtent)
  }

  private static func wallpaperRecipe(for preset: MacWallpaperPreset) -> WallpaperRecipe {
    switch preset {
    case .sonomaMeadow:
      // Flagship default: softened chartreuse / sage-lime blended with broad, smooth Azure & warm Coral-Apricot flowing ribbons.
      return WallpaperRecipe(
        baseStartHex: "#1C5686",
        baseMidHex: "#5CA5CE",
        baseEndHex: "#B3CB7C",
        baseAngleDegrees: 42,
        ribbons: [
          SilkRibbonSpec(hex: "#123F5C", alpha: 0.56, centerX: 0.14, centerY: 0.18, radiusX: 1.12, radiusY: 0.28, angleDegrees: 22, screenBlend: false),
          SilkRibbonSpec(hex: "#2578BE", alpha: 0.78, centerX: 0.30, centerY: 0.68, radiusX: 1.24, radiusY: 0.26, angleDegrees: -18, screenBlend: false),
          SilkRibbonSpec(hex: "#E68964", alpha: 0.72, centerX: 0.46, centerY: 0.28, radiusX: 1.18, radiusY: 0.24, angleDegrees: 16, screenBlend: false),
          SilkRibbonSpec(hex: "#A2C468", alpha: 0.84, centerX: 0.78, centerY: 0.56, radiusX: 1.14, radiusY: 0.28, angleDegrees: -22, screenBlend: false),
          SilkRibbonSpec(hex: "#F5CFA4", alpha: 0.44, centerX: 0.58, centerY: 0.40, radiusX: 1.05, radiusY: 0.14, angleDegrees: 14, screenBlend: true),
          SilkRibbonSpec(hex: "#CBE09B", alpha: 0.34, centerX: 0.72, centerY: 0.76, radiusX: 0.96, radiusY: 0.14, angleDegrees: -18, screenBlend: true),
        ],
        warpCenterX: 0.52,
        warpCenterY: 0.48,
        warpRadiusFactor: 1.16,
        warpAngleRadians: 0.68,
        secondaryWarpCenterX: 0.20,
        secondaryWarpCenterY: 0.74,
        secondaryWarpAngleRadians: -0.34
      )

    case .tahoeGlass:
      return WallpaperRecipe(
        baseStartHex: "#194874",
        baseMidHex: "#5EAEDB",
        baseEndHex: "#D6ECF9",
        baseAngleDegrees: 34,
        ribbons: [
          SilkRibbonSpec(hex: "#143564", alpha: 0.62, centerX: 0.18, centerY: 0.20, radiusX: 1.16, radiusY: 0.28, angleDegrees: 26, screenBlend: false),
          SilkRibbonSpec(hex: "#3EBFE6", alpha: 0.78, centerX: 0.52, centerY: 0.42, radiusX: 1.22, radiusY: 0.24, angleDegrees: -20, screenBlend: false),
          SilkRibbonSpec(hex: "#9BB0F2", alpha: 0.68, centerX: 0.26, centerY: 0.76, radiusX: 1.14, radiusY: 0.24, angleDegrees: 16, screenBlend: false),
          SilkRibbonSpec(hex: "#EFF9FF", alpha: 0.56, centerX: 0.72, centerY: 0.66, radiusX: 1.10, radiusY: 0.14, angleDegrees: -24, screenBlend: true),
          SilkRibbonSpec(hex: "#7EE0EE", alpha: 0.40, centerX: 0.62, centerY: 0.24, radiusX: 1.02, radiusY: 0.13, angleDegrees: 14, screenBlend: true),
        ],
        warpCenterX: 0.48,
        warpCenterY: 0.52,
        warpRadiusFactor: 1.18,
        warpAngleRadians: -0.64,
        secondaryWarpCenterX: 0.82,
        secondaryWarpCenterY: 0.26,
        secondaryWarpAngleRadians: 0.34
      )

    case .sequoiaSunset:
      return WallpaperRecipe(
        baseStartHex: "#271E45",
        baseMidHex: "#B4535A",
        baseEndHex: "#F1B67C",
        baseAngleDegrees: 48,
        ribbons: [
          SilkRibbonSpec(hex: "#1E2B50", alpha: 0.64, centerX: 0.14, centerY: 0.78, radiusX: 1.14, radiusY: 0.28, angleDegrees: -22, screenBlend: false),
          SilkRibbonSpec(hex: "#D66540", alpha: 0.80, centerX: 0.44, centerY: 0.36, radiusX: 1.20, radiusY: 0.26, angleDegrees: 18, screenBlend: false),
          SilkRibbonSpec(hex: "#E6748E", alpha: 0.74, centerX: 0.64, centerY: 0.62, radiusX: 1.16, radiusY: 0.24, angleDegrees: -16, screenBlend: false),
          SilkRibbonSpec(hex: "#F7CE84", alpha: 0.56, centerX: 0.76, centerY: 0.34, radiusX: 1.08, radiusY: 0.15, angleDegrees: 22, screenBlend: true),
          SilkRibbonSpec(hex: "#FDE3BA", alpha: 0.36, centerX: 0.50, centerY: 0.78, radiusX: 0.94, radiusY: 0.12, angleDegrees: -10, screenBlend: true),
        ],
        warpCenterX: 0.46,
        warpCenterY: 0.46,
        warpRadiusFactor: 1.14,
        warpAngleRadians: 0.72,
        secondaryWarpCenterX: 0.78,
        secondaryWarpCenterY: 0.72,
        secondaryWarpAngleRadians: -0.34
      )

    case .venturaRibbon:
      return WallpaperRecipe(
        baseStartHex: "#102968",
        baseMidHex: "#235DB2",
        baseEndHex: "#62A8E8",
        baseAngleDegrees: 28,
        ribbons: [
          SilkRibbonSpec(hex: "#0C1F4E", alpha: 0.60, centerX: 0.18, centerY: 0.82, radiusX: 1.12, radiusY: 0.28, angleDegrees: -20, screenBlend: false),
          SilkRibbonSpec(hex: "#E75E32", alpha: 0.86, centerX: 0.52, centerY: 0.42, radiusX: 1.18, radiusY: 0.22, angleDegrees: 26, screenBlend: false),
          SilkRibbonSpec(hex: "#F59C3C", alpha: 0.82, centerX: 0.44, centerY: 0.54, radiusX: 1.14, radiusY: 0.20, angleDegrees: -14, screenBlend: false),
          SilkRibbonSpec(hex: "#FDD882", alpha: 0.58, centerX: 0.60, centerY: 0.56, radiusX: 0.96, radiusY: 0.12, angleDegrees: 18, screenBlend: true),
          SilkRibbonSpec(hex: "#58B2F4", alpha: 0.38, centerX: 0.82, centerY: 0.22, radiusX: 1.00, radiusY: 0.20, angleDegrees: -24, screenBlend: true),
        ],
        warpCenterX: 0.50,
        warpCenterY: 0.50,
        warpRadiusFactor: 1.10,
        warpAngleRadians: 0.76,
        secondaryWarpCenterX: 0.26,
        secondaryWarpCenterY: 0.34,
        secondaryWarpAngleRadians: -0.38
      )

    case .montereyAurora:
      return WallpaperRecipe(
        baseStartHex: "#1B113E",
        baseMidHex: "#682B88",
        baseEndHex: "#D878B6",
        baseAngleDegrees: 52,
        ribbons: [
          SilkRibbonSpec(hex: "#29206E", alpha: 0.68, centerX: 0.20, centerY: 0.26, radiusX: 1.16, radiusY: 0.28, angleDegrees: 22, screenBlend: false),
          SilkRibbonSpec(hex: "#B847A8", alpha: 0.82, centerX: 0.52, centerY: 0.56, radiusX: 1.20, radiusY: 0.24, angleDegrees: -18, screenBlend: false),
          SilkRibbonSpec(hex: "#EC7DA4", alpha: 0.72, centerX: 0.72, centerY: 0.32, radiusX: 1.14, radiusY: 0.22, angleDegrees: 16, screenBlend: false),
          SilkRibbonSpec(hex: "#F0CCF9", alpha: 0.46, centerX: 0.58, centerY: 0.72, radiusX: 1.02, radiusY: 0.13, angleDegrees: -14, screenBlend: true),
          SilkRibbonSpec(hex: "#7A66DC", alpha: 0.36, centerX: 0.26, centerY: 0.74, radiusX: 0.98, radiusY: 0.18, angleDegrees: 28, screenBlend: true),
        ],
        warpCenterX: 0.48,
        warpCenterY: 0.50,
        warpRadiusFactor: 1.14,
        warpAngleRadians: -0.74,
        secondaryWarpCenterX: 0.76,
        secondaryWarpCenterY: 0.36,
        secondaryWarpAngleRadians: 0.36
      )

    case .bigSurPrism:
      return WallpaperRecipe(
        baseStartHex: "#275CA6",
        baseMidHex: "#E68A96",
        baseEndHex: "#F6C88E",
        baseAngleDegrees: 44,
        ribbons: [
          SilkRibbonSpec(hex: "#358FC8", alpha: 0.78, centerX: 0.22, centerY: 0.72, radiusX: 1.18, radiusY: 0.26, angleDegrees: -22, screenBlend: false),
          SilkRibbonSpec(hex: "#EA6A80", alpha: 0.78, centerX: 0.54, centerY: 0.42, radiusX: 1.22, radiusY: 0.24, angleDegrees: 18, screenBlend: false),
          SilkRibbonSpec(hex: "#937ED8", alpha: 0.66, centerX: 0.26, centerY: 0.24, radiusX: 1.10, radiusY: 0.24, angleDegrees: 12, screenBlend: false),
          SilkRibbonSpec(hex: "#FCDD9C", alpha: 0.56, centerX: 0.74, centerY: 0.62, radiusX: 1.06, radiusY: 0.15, angleDegrees: -16, screenBlend: true),
          SilkRibbonSpec(hex: "#86D6E6", alpha: 0.40, centerX: 0.70, centerY: 0.22, radiusX: 0.98, radiusY: 0.14, angleDegrees: 20, screenBlend: true),
        ],
        warpCenterX: 0.52,
        warpCenterY: 0.48,
        warpRadiusFactor: 1.16,
        warpAngleRadians: 0.68,
        secondaryWarpCenterX: 0.22,
        secondaryWarpCenterY: 0.66,
        secondaryWarpAngleRadians: -0.34
      )

    case .silkPastel:
      return WallpaperRecipe(
        baseStartHex: "#D6E5F7",
        baseMidHex: "#EBDEF4",
        baseEndHex: "#FCE7DA",
        baseAngleDegrees: 38,
        ribbons: [
          SilkRibbonSpec(hex: "#A8C6F4", alpha: 0.72, centerX: 0.24, centerY: 0.30, radiusX: 1.18, radiusY: 0.26, angleDegrees: 20, screenBlend: false),
          SilkRibbonSpec(hex: "#F2BCD0", alpha: 0.70, centerX: 0.58, centerY: 0.62, radiusX: 1.20, radiusY: 0.26, angleDegrees: -16, screenBlend: false),
          SilkRibbonSpec(hex: "#C0E5D0", alpha: 0.68, centerX: 0.76, centerY: 0.28, radiusX: 1.12, radiusY: 0.24, angleDegrees: 14, screenBlend: false),
          SilkRibbonSpec(hex: "#D3C0F0", alpha: 0.58, centerX: 0.30, centerY: 0.78, radiusX: 1.08, radiusY: 0.22, angleDegrees: -22, screenBlend: false),
          SilkRibbonSpec(hex: "#FFFFFF", alpha: 0.52, centerX: 0.52, centerY: 0.48, radiusX: 1.04, radiusY: 0.14, angleDegrees: 12, screenBlend: true),
        ],
        warpCenterX: 0.48,
        warpCenterY: 0.52,
        warpRadiusFactor: 1.20,
        warpAngleRadians: 0.62,
        secondaryWarpCenterX: 0.76,
        secondaryWarpCenterY: 0.68,
        secondaryWarpAngleRadians: -0.30
      )

    case .cobaltSwirl:
      return WallpaperRecipe(
        baseStartHex: "#0D1E4A",
        baseMidHex: "#1C4DA6",
        baseEndHex: "#5AB2F0",
        baseAngleDegrees: 40,
        ribbons: [
          SilkRibbonSpec(hex: "#091432", alpha: 0.66, centerX: 0.16, centerY: 0.20, radiusX: 1.16, radiusY: 0.28, angleDegrees: 22, screenBlend: false),
          SilkRibbonSpec(hex: "#276AE2", alpha: 0.84, centerX: 0.48, centerY: 0.52, radiusX: 1.22, radiusY: 0.24, angleDegrees: -18, screenBlend: false),
          SilkRibbonSpec(hex: "#6AC6FA", alpha: 0.72, centerX: 0.76, centerY: 0.68, radiusX: 1.14, radiusY: 0.22, angleDegrees: 14, screenBlend: false),
          SilkRibbonSpec(hex: "#3A8AEC", alpha: 0.54, centerX: 0.66, centerY: 0.24, radiusX: 1.04, radiusY: 0.18, angleDegrees: -26, screenBlend: true),
          SilkRibbonSpec(hex: "#C4E9FF", alpha: 0.44, centerX: 0.38, centerY: 0.68, radiusX: 0.96, radiusY: 0.12, angleDegrees: 12, screenBlend: true),
        ],
        warpCenterX: 0.50,
        warpCenterY: 0.48,
        warpRadiusFactor: 1.12,
        warpAngleRadians: -0.76,
        secondaryWarpCenterX: 0.24,
        secondaryWarpCenterY: 0.70,
        secondaryWarpAngleRadians: 0.36
      )

    case .emeraldLagoon:
      return WallpaperRecipe(
        baseStartHex: "#0C393E",
        baseMidHex: "#1D7C72",
        baseEndHex: "#8CDAC0",
        baseAngleDegrees: 46,
        ribbons: [
          SilkRibbonSpec(hex: "#092A32", alpha: 0.60, centerX: 0.18, centerY: 0.22, radiusX: 1.14, radiusY: 0.28, angleDegrees: 18, screenBlend: false),
          SilkRibbonSpec(hex: "#22A08C", alpha: 0.82, centerX: 0.46, centerY: 0.50, radiusX: 1.22, radiusY: 0.26, angleDegrees: -16, screenBlend: false),
          SilkRibbonSpec(hex: "#64CFE2", alpha: 0.70, centerX: 0.28, centerY: 0.76, radiusX: 1.14, radiusY: 0.24, angleDegrees: 14, screenBlend: false),
          SilkRibbonSpec(hex: "#B8E69E", alpha: 0.66, centerX: 0.78, centerY: 0.62, radiusX: 1.10, radiusY: 0.22, angleDegrees: -20, screenBlend: false),
          SilkRibbonSpec(hex: "#D8F9EE", alpha: 0.42, centerX: 0.60, centerY: 0.34, radiusX: 1.00, radiusY: 0.13, angleDegrees: 12, screenBlend: true),
        ],
        warpCenterX: 0.52,
        warpCenterY: 0.50,
        warpRadiusFactor: 1.16,
        warpAngleRadians: 0.68,
        secondaryWarpCenterX: 0.78,
        secondaryWarpCenterY: 0.26,
        secondaryWarpAngleRadians: -0.34
      )

    case .velvetDusk:
      return WallpaperRecipe(
        baseStartHex: "#181C36",
        baseMidHex: "#4D3568",
        baseEndHex: "#A4677E",
        baseAngleDegrees: 44,
        ribbons: [
          SilkRibbonSpec(hex: "#1E2A52", alpha: 0.66, centerX: 0.20, centerY: 0.76, radiusX: 1.16, radiusY: 0.28, angleDegrees: -20, screenBlend: false),
          SilkRibbonSpec(hex: "#B86880", alpha: 0.76, centerX: 0.54, centerY: 0.48, radiusX: 1.20, radiusY: 0.24, angleDegrees: 16, screenBlend: false),
          SilkRibbonSpec(hex: "#D88D6C", alpha: 0.62, centerX: 0.76, centerY: 0.28, radiusX: 1.10, radiusY: 0.22, angleDegrees: -14, screenBlend: false),
          SilkRibbonSpec(hex: "#6B5298", alpha: 0.52, centerX: 0.34, centerY: 0.28, radiusX: 1.06, radiusY: 0.22, angleDegrees: 24, screenBlend: true),
          SilkRibbonSpec(hex: "#E2BED4", alpha: 0.38, centerX: 0.62, centerY: 0.70, radiusX: 0.98, radiusY: 0.13, angleDegrees: -10, screenBlend: true),
        ],
        warpCenterX: 0.48,
        warpCenterY: 0.52,
        warpRadiusFactor: 1.14,
        warpAngleRadians: -0.66,
        secondaryWarpCenterX: 0.22,
        secondaryWarpCenterY: 0.30,
        secondaryWarpAngleRadians: 0.32
      )

    case .studioTitanium:
      return WallpaperRecipe(
        baseStartHex: "#343A44",
        baseMidHex: "#7C8492",
        baseEndHex: "#D5D9E0",
        baseAngleDegrees: 36,
        ribbons: [
          SilkRibbonSpec(hex: "#404754", alpha: 0.64, centerX: 0.18, centerY: 0.24, radiusX: 1.16, radiusY: 0.28, angleDegrees: 20, screenBlend: false),
          SilkRibbonSpec(hex: "#B8B1A6", alpha: 0.68, centerX: 0.52, centerY: 0.44, radiusX: 1.22, radiusY: 0.24, angleDegrees: -16, screenBlend: false),
          SilkRibbonSpec(hex: "#C9D1DC", alpha: 0.72, centerX: 0.74, centerY: 0.68, radiusX: 1.14, radiusY: 0.24, angleDegrees: 14, screenBlend: false),
          SilkRibbonSpec(hex: "#606876", alpha: 0.50, centerX: 0.28, centerY: 0.76, radiusX: 1.08, radiusY: 0.22, angleDegrees: -22, screenBlend: false),
          SilkRibbonSpec(hex: "#F5F7FA", alpha: 0.46, centerX: 0.60, centerY: 0.34, radiusX: 1.02, radiusY: 0.13, angleDegrees: 12, screenBlend: true),
        ],
        warpCenterX: 0.50,
        warpCenterY: 0.50,
        warpRadiusFactor: 1.18,
        warpAngleRadians: 0.62,
        secondaryWarpCenterX: 0.78,
        secondaryWarpCenterY: 0.72,
        secondaryWarpAngleRadians: -0.30
      )
    }
  }

  // MARK: - Smooth 2-Stop & 3-Stop Gradients + Silent TPDF Dither

  private static func renderGradient(_ grad: CompositionGradient, canvasExtent: CGRect) -> CIImage {
    let angle = grad.angleDegrees.isFinite ? grad.angleDegrees : 135
    if let midHex = grad.midHex, !midHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return renderThreeStopLinearField(
        startHex: grad.startHex,
        midHex: midHex,
        endHex: grad.endHex,
        angleDegrees: angle,
        canvasExtent: canvasExtent
      ).cropped(to: canvasExtent)
    }

    let startColor = parseHexCIColor(grad.startHex) ?? legacyDarkColor
    let endColor = parseHexCIColor(grad.endHex) ?? legacyDarkColor
    let radians = angle * .pi / 180.0
    // In Core Image bottom-left coordinates (+Y up): 0° = up, 90° = right, 135° = top-left -> bottom-right.
    let dx = CGFloat(sin(radians))
    let dy = CGFloat(cos(radians))
    let halfSpan = 0.5 * (abs(canvasExtent.width * dx) + abs(canvasExtent.height * dy))
    let centerX = canvasExtent.midX
    let centerY = canvasExtent.midY
    let p0 = CIVector(x: centerX - dx * halfSpan, y: centerY - dy * halfSpan)
    let p1 = CIVector(x: centerX + dx * halfSpan, y: centerY + dy * halfSpan)

    let params: [String: Any] = [
      "inputPoint0": p0,
      "inputPoint1": p1,
      "inputColor0": startColor,
      "inputColor1": endColor,
    ]
    if let smooth = CIFilter(name: "CISmoothLinearGradient", parameters: params)?.outputImage {
      return smooth.cropped(to: canvasExtent)
    }
    if let linear = CIFilter(name: "CILinearGradient", parameters: params)?.outputImage {
      return linear.cropped(to: canvasExtent)
    }
    return CIImage(color: startColor).cropped(to: canvasExtent)
  }

  /// Renders a smooth, crease-free, seam-free infinite-extent 3-stop linear gradient field
  /// using an analytic `CILinearGradient` (0 -> 1) mapped through `CIColorMap` with a
  /// 32-bit float `512×1` monotone C¹ Hermite LUT.
  private static func renderThreeStopLinearField(
    startHex: String,
    midHex: String,
    endHex: String,
    angleDegrees: Double,
    canvasExtent: CGRect
  ) -> CIImage {
    let c0 = parseHexRGB(startHex) ?? legacyDarkRGB
    let c1 = parseHexRGB(midHex) ?? c0
    let c2 = parseHexRGB(endHex) ?? legacyDarkRGB

    let sampleCount = 512
    var floats = [Float](repeating: 1.0, count: sampleCount * 4)

    func monotoneMidTangent(_ a: Double, _ b: Double, _ c: Double) -> Double {
      let d0 = b - a
      let d1 = c - b
      guard d0 * d1 > 0 else { return 0 }
      return (2.0 * d0 * d1) / (d0 + d1)
    }

    func evalChannel(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ mMid: Double) -> Float {
      let u: Double
      let p0: Double
      let p1: Double
      let t0: Double
      let t1: Double
      if t <= 0.5 {
        u = t * 2.0
        p0 = a
        p1 = b
        t0 = 0.0
        t1 = mMid
      } else {
        u = (t - 0.5) * 2.0
        p0 = b
        p1 = c
        t0 = mMid
        t1 = 0.0
      }
      let u2 = u * u
      let u3 = u2 * u
      let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
      let h10 = u3 - 2.0 * u2 + u
      let h01 = -2.0 * u3 + 3.0 * u2
      let h11 = u3 - u2
      let val = h00 * p0 + h10 * t0 + h01 * p1 + h11 * t1
      return Float(min(1.0, max(0.0, val)))
    }

    let mr = monotoneMidTangent(Double(c0.r), Double(c1.r), Double(c2.r))
    let mg = monotoneMidTangent(Double(c0.g), Double(c1.g), Double(c2.g))
    let mb = monotoneMidTangent(Double(c0.b), Double(c1.b), Double(c2.b))

    let denom = Double(sampleCount - 1)
    for i in 0..<sampleCount {
      let t = Double(i) / denom
      let base = i * 4
      floats[base] = evalChannel(t, Double(c0.r), Double(c1.r), Double(c2.r), mr)
      floats[base + 1] = evalChannel(t, Double(c0.g), Double(c1.g), Double(c2.g), mg)
      floats[base + 2] = evalChannel(t, Double(c0.b), Double(c1.b), Double(c2.b), mb)
      floats[base + 3] = 1.0
    }

    let data = floats.withUnsafeBytes { Data($0) }
    let lutImage = CIImage(
      bitmapData: data,
      bytesPerRow: sampleCount * 4 * MemoryLayout<Float>.size,
      size: CGSize(width: sampleCount, height: 1),
      format: .RGBAf,
      colorSpace: sRGBColorSpace
    )

    let angle = angleDegrees.isFinite ? angleDegrees : 135
    let radians = angle * .pi / 180.0
    let dx = CGFloat(sin(radians))
    let dy = CGFloat(cos(radians))
    let halfSpan = max(0.5, 0.5 * (abs(canvasExtent.width * dx) + abs(canvasExtent.height * dy)))
    let p0 = CIVector(x: canvasExtent.midX - dx * halfSpan, y: canvasExtent.midY - dy * halfSpan)
    let p1 = CIVector(x: canvasExtent.midX + dx * halfSpan, y: canvasExtent.midY + dy * halfSpan)

    let black = CIColor(red: 0, green: 0, blue: 0, alpha: 1, colorSpace: sRGBColorSpace) ?? .black
    let white = CIColor(red: 1, green: 1, blue: 1, alpha: 1, colorSpace: sRGBColorSpace) ?? .white

    if let tField = CIFilter(name: "CILinearGradient", parameters: [
      "inputPoint0": p0,
      "inputPoint1": p1,
      "inputColor0": black,
      "inputColor1": white,
    ])?.outputImage,
      let mapped = CIFilter(name: "CIColorMap", parameters: [
        kCIInputImageKey: tField,
        kCIInputGradientImageKey: lutImage,
      ])?.outputImage
    {
      return mapped
    }

    // Fallback to analytic 2-stop gradient if CIColorMap is unavailable.
    let startColor = c0.ciColor(alpha: 1.0, colorSpace: sRGBColorSpace)
    let endColor = c2.ciColor(alpha: 1.0, colorSpace: sRGBColorSpace)
    if let smooth = CIFilter(name: "CISmoothLinearGradient", parameters: [
      "inputPoint0": p0,
      "inputPoint1": p1,
      "inputColor0": startColor,
      "inputColor1": endColor,
    ])?.outputImage {
      return smooth
    }
    return CIImage(color: startColor)
  }

  /// Applies a deterministic tileable `256×256` TPDF (triangular PDF) micro-dither via
  /// `CISoftLightBlendMode` to eliminate 8-bit H.264 banding without visible noise.
  private static func applyTPDFDither(to image: CIImage, canvasExtent: CGRect) -> CIImage {
    guard let tileCG = cache.ditherTile(build: buildTPDFDitherTileCGImage) else {
      return image.cropped(to: canvasExtent)
    }
    let tileCI = CIImage(cgImage: tileCG)
      .applyingFilter("CIAffineTile", parameters: [
        kCIInputTransformKey: CGAffineTransform.identity,
      ])
      .cropped(to: canvasExtent)
    return tileCI
      .applyingFilter("CISoftLightBlendMode", parameters: [
        kCIInputBackgroundImageKey: image.cropped(to: canvasExtent),
      ])
      .cropped(to: canvasExtent)
  }

  /// Generates a deterministic `256×256` SplitMix64 TPDF noise tile centered at `0.5` (~±1.5/255 output amplitude).
  private static func buildTPDFDitherTileCGImage() -> CGImage? {
    let dim = 256
    var pixels = [UInt8](repeating: 128, count: dim * dim * 4)
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    func nextUniform() -> Double {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      z = z ^ (z >> 31)
      return Double(z >> 11) * (1.0 / Double(1 << 53))
    }

    // Soft-light near 0.5 has ~0.5x gain, so ±3/255 in the tile produces ~±1.5/255 final output dither.
    let amplitude = 3.0
    for i in 0..<(dim * dim) {
      let tri = (nextUniform() + nextUniform()) - 1.0 // TPDF in (-1, 1), mean 0
      let byteVal = UInt8(min(255, max(0, Int((127.5 + tri * amplitude).rounded()))))
      let base = i * 4
      pixels[base] = byteVal
      pixels[base + 1] = byteVal
      pixels[base + 2] = byteVal
      pixels[base + 3] = 255
    }

    let data = Data(pixels)
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
      width: dim,
      height: dim,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: dim * 4,
      space: sRGBColorSpace,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: false,
      intent: .defaultIntent
    )
  }

  // MARK: - Private Image, Mask & Color Helpers

  private static func loadCachedCIImage(at url: URL) -> CIImage? {
    let standardized = url.standardizedFileURL
    let values = try? standardized.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    let key = ImageCacheKey(
      path: standardized.path,
      modificationTimestamp: values?.contentModificationDate?.timeIntervalSinceReferenceDate,
      fileSize: values?.fileSize.map(Int64.init)
    )

    if let cached = cache.image(for: key) {
      let image = CIImage(cgImage: cached.cgImage)
      return (2...8).contains(cached.orientation) ? image.oriented(forExifOrientation: cached.orientation) : image
    }

    guard let source = CGImageSourceCreateWithURL(standardized as CFURL, nil),
      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
      return nil
    }

    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
    let orientation = (properties?[kCGImagePropertyOrientation as String] as? NSNumber)?.int32Value ?? 1
    let entry = CachedImageEntry(cgImage: cgImage, orientation: orientation)
    cache.storeImage(entry, for: key)
    let image = CIImage(cgImage: cgImage)
    return (2...8).contains(orientation) ? image.oriented(forExifOrientation: orientation) : image
  }

  private static func shapeMask(
    canvasExtent: CGRect,
    frameRectCI: CGRect,
    cornerRadiusPx: CGFloat,
    shape: CameraShape
  ) -> CGImage? {
    let w = max(1, Int(canvasExtent.width.rounded()))
    let h = max(1, Int(canvasExtent.height.rounded()))
    let localRect = frameRectCI.offsetBy(dx: -canvasExtent.minX, dy: -canvasExtent.minY)
    let effectiveCorner: CGFloat = shape == .roundedRectangle ? max(0, cornerRadiusPx) : 0
    let key = MaskCacheKey(
      canvasWidth: w,
      canvasHeight: h,
      frameX: localRect.origin.x,
      frameY: localRect.origin.y,
      frameWidth: localRect.size.width,
      frameHeight: localRect.size.height,
      cornerRadiusPx: effectiveCorner,
      shape: shape
    )

    if let cached = cache.mask(for: key) {
      return cached
    }

    guard let ctx = CGContext(
      data: nil,
      width: w,
      height: h,
      bitsPerComponent: 8,
      bytesPerRow: w * 4,
      space: sRGBColorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
      return nil
    }

    ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)

    let path: CGPath
    switch shape {
    case .circle:
      let d = min(localRect.width, localRect.height)
      let circleRect = CGRect(
        x: localRect.midX - d * 0.5,
        y: localRect.midY - d * 0.5,
        width: d,
        height: d
      )
      path = CGPath(ellipseIn: circleRect, transform: nil)

    case .rectangle:
      path = CGPath(rect: localRect, transform: nil)

    case .roundedRectangle:
      let maxCorner = max(0, min(localRect.width, localRect.height) * 0.5 - 0.001)
      let safeCorner = min(maxCorner, max(0, effectiveCorner))
      if safeCorner > 0.01 {
        path = CGPath(roundedRect: localRect, cornerWidth: safeCorner, cornerHeight: safeCorner, transform: nil)
      } else {
        path = CGPath(rect: localRect, transform: nil)
      }
    }

    ctx.addPath(path)
    ctx.fillPath()

    guard let image = ctx.makeImage() else { return nil }
    cache.storeMask(image, for: key)
    return image
  }

  private static func resolvedFileExtension(for sourceURL: URL, imageSource: CGImageSource) -> String {
    let raw = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !raw.isEmpty, raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
      return raw
    }
    if let uti = CGImageSourceGetType(imageSource) as String? {
      switch uti {
      case "public.jpeg": return "jpg"
      case "public.heic": return "heic"
      case "public.tiff": return "tiff"
      case "org.webmproject.webp": return "webp"
      case "com.compuserve.gif": return "gif"
      default: break
      }
    }
    return "png"
  }

  private static func parseHexRGB(_ hex: String) -> RGBColor? {
    var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if digits.first == "#" { digits.removeFirst() }
    guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    if digits.count == 3 {
      digits = digits.map { "\($0)\($0)" }.joined()
    }
    guard digits.count == 6, let rgb = UInt32(digits, radix: 16) else { return nil }
    let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
    let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
    let b = CGFloat(rgb & 0xFF) / 255.0
    return RGBColor(r: r, g: g, b: b)
  }

  private static func parseHexCIColor(_ hex: String) -> CIColor? {
    parseHexRGB(hex)?.ciColor(alpha: 1.0, colorSpace: sRGBColorSpace)
  }
}
