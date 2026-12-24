#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Auto Frame Studio"
BUNDLE_ID="com.autoframestudio.dev"
if [[ "${AFS_PACKAGE_MODE:-}" == "distribution" ]]; then
  BUNDLE_ID="com.autoframestudio.mac"
fi
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "==> Building Release arm64 binary..."
cd "$ROOT_DIR"
swift build -c release --arch arm64

BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/AutoFrameStudio"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Release binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling standalone bundle at $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/AutoFrameStudio"
chmod +x "$MACOS_DIR/AutoFrameStudio"

# Generate an original Signal Chartreuse + Charcoal vector app icon (.icns) using Swift/AppKit.
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sizes: [(Int, String)] = [
  (16, "icon_16x16.png"),
  (32, "icon_16x16@2x.png"),
  (32, "icon_32x32.png"),
  (64, "icon_32x32@2x.png"),
  (128, "icon_128x128.png"),
  (256, "icon_128x128@2x.png"),
  (256, "icon_256x256.png"),
  (512, "icon_256x256@2x.png"),
  (512, "icon_512x512.png"),
  (1024, "icon_512x512@2x.png"),
]

for (px, filename) in sizes {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: px,
    pixelsHigh: px,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
  )!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(px)

  // Work in a 1024-unit artboard for consistent light, edges and negative space.
  let ctx = NSGraphicsContext.current!.cgContext
  ctx.scaleBy(x: s / 1024, y: s / 1024)
  func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
  }
  func shade(_ path: NSBezierPath, _ colors: [Int], angle: CGFloat = -62) {
    NSGradient(colors: colors.map(color))!.draw(in: path, angle: angle)
  }
  let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 190, yRadius: 190)
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
  color(0x121518).setFill()
  tile.fill()
  ctx.restoreGState()
  shade(tile, [0x42464D, 0x1E2126, 0x101215, 0x202328])
  tile.lineWidth = 4
  NSColor.white.withAlphaComponent(0.15).setStroke()
  tile.stroke()

  // Two opposing folded corners leave a diagonal opening around the shutter.
  func corner() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 242, y: 383))
    path.line(to: NSPoint(x: 242, y: 633))
    path.curve(to: NSPoint(x: 391, y: 782), controlPoint1: NSPoint(x: 242, y: 726), controlPoint2: NSPoint(x: 298, y: 782))
    path.line(to: NSPoint(x: 641, y: 782))
    path.curve(to: NSPoint(x: 653, y: 751), controlPoint1: NSPoint(x: 659, y: 782), controlPoint2: NSPoint(x: 666, y: 764))
    path.line(to: NSPoint(x: 563, y: 661))
    path.line(to: NSPoint(x: 413, y: 661))
    path.curve(to: NSPoint(x: 363, y: 611), controlPoint1: NSPoint(x: 380, y: 661), controlPoint2: NSPoint(x: 363, y: 644))
    path.line(to: NSPoint(x: 363, y: 461))
    path.line(to: NSPoint(x: 273, y: 371))
    path.curve(to: NSPoint(x: 242, y: 383), controlPoint1: NSPoint(x: 260, y: 358), controlPoint2: NSPoint(x: 242, y: 365))
    path.close()
    return path
  }
  let upper = corner()
  let lower = corner()
  lower.transform(using: AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: 1024, tY: 1024))
  let shutter = NSBezierPath(ovalIn: NSRect(x: 412, y: 412, width: 200, height: 200))
  for path in [upper, lower, shutter] {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 22, color: NSColor.black.withAlphaComponent(0.65).cgColor)
    color(0x131617).setFill()
    path.fill()
    ctx.restoreGState()
    shade(path, path === shutter ? [0xFFFFFF, 0xF5F7F3, 0xCDD2D8] : [0xF1FFAB, 0xC8E94A, 0x92BF17], angle: -75)
    path.lineWidth = 3
    NSColor.white.withAlphaComponent(0.24).setStroke()
    path.stroke()
  }

  NSGraphicsContext.restoreGraphicsState()
  if let data = rep.representation(using: .png, properties: [:]) {
    try data.write(to: iconsetURL.appendingPathComponent(filename))
  }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Auto Frame Studio</string>
  <key>CFBundleExecutable</key>
  <string>AutoFrameStudio</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Auto Frame Studio</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.14.0</string>
  <key>CFBundleVersion</key>
  <string>19</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSCameraUseContinuityCameraDeviceType</key>
  <true/>
  <key>NSCameraUsageDescription</key>
  <string>Auto Frame Studio uses your camera to frame and record your webcam alongside your screen.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Auto Frame Studio uses your microphone to record narration in sync with your screen and camera.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Auto Frame Studio transcribes your recorded voice locally on-device to generate editable subtitles.</string>
</dict>
</plist>
PLIST

# Remove debug maps containing build paths before the distribution copy is signed.
if [[ "${AFS_PACKAGE_MODE:-}" == "distribution" ]]; then
  codesign --remove-signature "$MACOS_DIR/AutoFrameStudio"
  strip -S -x "$MACOS_DIR/AutoFrameStudio"
fi

# Reuse a local development identity across rebuilds. No publishing or notarization.
identity="${AFS_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2}' | head -n 1)"
fi
if [[ -n "$identity" && "$identity" != "-" ]]; then
  echo "==> Signing with a local Apple Development identity..."
else
  echo "==> Ad-hoc signing. macOS may require fresh capture consent after rebuilding."
  identity="-"
fi
codesign --force --timestamp=none --sign "$identity" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built standalone app: $APP_BUNDLE"
du -sh "$APP_BUNDLE"
