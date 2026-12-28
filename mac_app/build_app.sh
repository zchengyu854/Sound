#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="BreezeVoice"
DISPLAY_NAME="声语"
DIST_DIR="$SCRIPT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> 1/4 编译原生 Swift 应用 (arm64 release)..."
cd "$SCRIPT_DIR"
swift build -c release

BIN_PATH="$SCRIPT_DIR/.build/release/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  BIN_PATH="$SCRIPT_DIR/.build/arm64-apple-macosx/release/$APP_NAME"
fi
if [[ ! -f "$BIN_PATH" ]]; then
  echo "错误：未找到编译产物 $APP_NAME" >&2
  exit 1
fi

echo "==> 2/4 组装 $APP_BUNDLE ..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# Generate a clean native macOS AppIcon (.icns) using Swift/CoreGraphics if iconutil is available
if command -v iconutil >/dev/null 2>&1; then
  ICONSET_DIR="$DIST_DIR/AppIcon.iconset"
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"
  swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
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

func renderIcon(px: Int) -> Data? {
    let size = CGFloat(px)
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
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.08
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let corner = size * 0.22
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Deep midnight-blue rounded square background
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.05, green: 0.11, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.08, green: 0.20, blue: 0.44, alpha: 1.0),
        CGColor(red: 0.03, green: 0.07, blue: 0.16, alpha: 1.0),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0, 0.5, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
    }

    // Glowing aurora sphere in center
    let center = CGPoint(x: size * 0.5, y: size * 0.5)
    let haloColors = [
        CGColor(red: 0.20, green: 0.78, blue: 1.0, alpha: 0.85),
        CGColor(red: 0.18, green: 0.42, blue: 0.98, alpha: 0.45),
        CGColor(red: 0.18, green: 0.42, blue: 0.98, alpha: 0.0),
    ] as CFArray
    if let halo = CGGradient(colorsSpace: space, colors: haloColors, locations: [0, 0.55, 1]) {
        ctx.drawRadialGradient(halo, startCenter: center, startRadius: size * 0.05, endCenter: center, endRadius: size * 0.42, options: [])
    }

    let orbR = size * 0.27
    let orbRect = CGRect(x: center.x - orbR, y: center.y - orbR, width: orbR * 2, height: orbR * 2)
    let orbPath = CGPath(ellipseIn: orbRect, transform: nil)
    ctx.addPath(orbPath)
    ctx.clip()
    let orbColors = [
        CGColor(red: 0.84, green: 0.98, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.16, green: 0.72, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.28, green: 0.30, blue: 0.94, alpha: 1.0),
    ] as CFArray
    if let orbGrad = CGGradient(colorsSpace: space, colors: orbColors, locations: [0, 0.5, 1]) {
        ctx.drawRadialGradient(
            orbGrad,
            startCenter: CGPoint(x: center.x - orbR * 0.3, y: center.y + orbR * 0.3),
            startRadius: orbR * 0.05,
            endCenter: center,
            endRadius: orbR * 1.15,
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp rim highlight on sphere
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.65))
    ctx.setLineWidth(max(1.0, size * 0.014))
    ctx.addPath(orbPath)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (px, name) in sizes {
    if let data = renderIcon(px: px) {
        try? data.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns" || true
  rm -rf "$ICONSET_DIR"
fi

echo "==> 3/4 写入 Info.plist（含麦克风、语音识别与本地通信配置）..."
cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.breezevoice.desktop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>声语需要使用麦克风实时聆听你说话，实现与 AI 人物的自然语音聊天。</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>声语使用 Mac 系统本地语音识别将你的语音实时转为字幕，提升对话响应速度。</string>
    <key>BreezeProjectRoot</key>
    <string>${PROJECT_ROOT}</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "==> 4/4 本地签名并完成打包..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo ""
echo "打包成功：$APP_BUNDLE"
echo "可直接双击运行，或拖进 /Applications 使用。"
