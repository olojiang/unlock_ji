#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Unlock 纪"
OLD_APP_NAME="Unlock Me"
APP_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
OLD_APP_DIR="$ROOT_DIR/dist/${OLD_APP_NAME}.app"
EXECUTABLE_NAME="UnlockMe"
ICON_NAME="AppIcon"
RESOURCES_DIR="$APP_DIR/Contents/Resources"
ENTITLEMENTS_FILE="$ROOT_DIR/Resources/UnlockMe.entitlements"
BUILD_NUMBER_FILE="$ROOT_DIR/Resources/build_number.txt"
APP_VERSION="${APP_VERSION:-0.1.0}"
APP_BUILD="$(tr -d '[:space:]' < "$BUILD_NUMBER_FILE" 2>/dev/null || printf '1')"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
CODESIGN_TIMESTAMP="${CODESIGN_TIMESTAMP:-auto}"

cd "$ROOT_DIR"
swift build -c release --product UnlockMeApp

rm -rf "$APP_DIR"
rm -rf "$OLD_APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$RESOURCES_DIR"

cp "$ROOT_DIR/.build/release/UnlockMeApp" "$APP_DIR/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$EXECUTABLE_NAME"

generate_icon() {
  local iconset_dir="$APP_DIR/Contents/Resources/${ICON_NAME}.iconset"
  local renderer
  renderer="$(mktemp "${TMPDIR:-/tmp}/unlock-ji-icon.XXXXXX.swift")"
  rm -rf "$iconset_dir"
  mkdir -p "$iconset_dir"

  cat > "$renderer" <<'SWIFT'
import AppKit
import Foundation

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let images: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func writeIcon(named name: String, size: CGFloat) throws {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high

    let bounds = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor.clear.setFill()
    bounds.fill()

    let inset = max(2, size * 0.08)
    let tile = bounds.insetBy(dx: inset, dy: inset)
    let radius = size * 0.19
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)
    NSColor(calibratedRed: 0.05, green: 0.16, blue: 0.28, alpha: 1).setFill()
    tilePath.fill()

    let glow = NSGradient(colors: [
        NSColor(calibratedRed: 0.12, green: 0.62, blue: 0.95, alpha: 1),
        NSColor(calibratedRed: 0.16, green: 0.78, blue: 0.52, alpha: 1)
    ])!
    glow.draw(in: tilePath, angle: 35)

    let shackleRect = NSRect(
        x: size * 0.31,
        y: size * 0.47,
        width: size * 0.38,
        height: size * 0.31
    )
    let shackle = NSBezierPath(roundedRect: shackleRect, xRadius: size * 0.18, yRadius: size * 0.18)
    shackle.lineWidth = max(2, size * 0.065)
    NSColor.white.withAlphaComponent(0.92).setStroke()
    shackle.stroke()

    let maskRect = NSRect(x: size * 0.22, y: size * 0.18, width: size * 0.56, height: size * 0.37)
    let body = NSBezierPath(roundedRect: maskRect, xRadius: size * 0.1, yRadius: size * 0.1)
    NSColor.white.withAlphaComponent(0.96).setFill()
    body.fill()

    NSColor(calibratedRed: 0.03, green: 0.18, blue: 0.22, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: size * 0.46, y: size * 0.34, width: size * 0.08, height: size * 0.08)).fill()
    NSBezierPath(roundedRect: NSRect(x: size * 0.485, y: size * 0.25, width: size * 0.03, height: size * 0.12), xRadius: size * 0.015, yRadius: size * 0.015).fill()

    image.unlockFocus()

    guard
        let tiff = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiff),
        let png = bitmap.representation(using: .png, properties: [:])
    else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: outputDirectory.appendingPathComponent(name))
}

for image in images {
    try writeIcon(named: image.0, size: image.1)
}
SWIFT

  swift "$renderer" "$iconset_dir"
  rm -f "$renderer"
  iconutil -c icns "$iconset_dir" -o "$RESOURCES_DIR/${ICON_NAME}.icns"
  rm -rf "$iconset_dir"
}

generate_icon

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>${EXECUTABLE_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>local.unlock-ji</string>
  <key>CFBundleIconFile</key>
  <string>${ICON_NAME}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${APP_BUILD}</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>Unlock 纪 uses Apple Events only when administrator authorization is required to terminate a process that is locking a selected file.</string>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key>
      <dict>
        <key>default</key>
        <string>Unlock With Unlock 纪</string>
      </dict>
      <key>NSMessage</key>
      <string>unlockSelection</string>
      <key>NSPortName</key>
      <string>${APP_NAME}</string>
      <key>NSRequiredContext</key>
      <dict>
        <key>NSApplicationIdentifier</key>
        <string>com.apple.finder</string>
      </dict>
      <key>NSSendFileTypes</key>
      <array>
        <string>public.item</string>
        <string>public.directory</string>
      </array>
      <key>NSSendTypes</key>
      <array>
        <string>NSFilenamesPboardType</string>
        <string>public.file-url</string>
      </array>
      <key>NSUserData</key>
      <string>finder-selection</string>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign_args=(--force --sign "$CODESIGN_IDENTITY" --entitlements "$ENTITLEMENTS_FILE" --options runtime)
if [[ "$CODESIGN_TIMESTAMP" == "true" || ( "$CODESIGN_TIMESTAMP" == "auto" && "$CODESIGN_IDENTITY" != "-" ) ]]; then
  codesign_args+=(--timestamp)
fi

codesign "${codesign_args[@]}" "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "Built and signed $APP_DIR"
