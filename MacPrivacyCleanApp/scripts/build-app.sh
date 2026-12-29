#!/bin/bash
# 一键编译并打包成可直接双击运行或拖入 /Applications 的 MacPrivacyClean.app（无需 Apple 开发者账号）。
# 用法：
#   ./MacPrivacyCleanApp/scripts/build-app.sh            # 打包到 MacPrivacyCleanApp/dist/MacPrivacyClean.app
#   ./MacPrivacyCleanApp/scripts/build-app.sh --install  # 打包并安装到 /Applications/MacPrivacyClean.app
#   SIGN_IDENTITY="My Local Cert" ./MacPrivacyCleanApp/scripts/build-app.sh --install
set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "错误：此构建脚本仅支持在 macOS 上运行。" >&2
    exit 1
fi

INSTALL_TO_APPLICATIONS=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL_TO_APPLICATIONS=1 ;;
        -h|--help)
            echo "用法：$0 [--install]"
            echo "环境变量：SIGN_IDENTITY（默认 '-' 即本地 Ad-hoc 签名；可传入钥匙串中的自签名证书名以持久化权限）"
            exit 0
            ;;
        *)
            echo "错误：未知参数 $arg" >&2
            exit 2
            ;;
    esac
done

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PKG_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
DIST_DIR="$PKG_DIR/dist"
APP_NAME="MacPrivacyClean"
BUNDLE_DIR="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP_VERSION="1.0.0"

echo "==> [1/5] 运行核心引擎单元测试…"
swift test --package-path "$PKG_DIR"

echo "==> [2/5] 编译 Release 二进制…"
swift build --package-path "$PKG_DIR" -c release
BIN_DIR="$(swift build --package-path "$PKG_DIR" -c release --show-bin-path)"
EXECUTABLE="$BIN_DIR/MacPrivacyCleanApp"

if [ ! -x "$EXECUTABLE" ]; then
    echo "错误：未找到编译产物 $EXECUTABLE" >&2
    exit 1
fi

echo "==> [3/5] 组装 ${APP_NAME}.app 目录结构…"
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$EXECUTABLE" "$MACOS_DIR/MacPrivacyCleanApp"
chmod +x "$MACOS_DIR/MacPrivacyCleanApp"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>隐私清理工具</string>
    <key>CFBundleExecutable</key>
    <string>MacPrivacyCleanApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.fcoderstar.mac-privacy-clean</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> [4/5] 生成应用图标（AppIcon.icns）…"
generate_icon() {
    local tmp_icon_dir
    tmp_icon_dir="$(mktemp -d)"
    local iconset_dir="$tmp_icon_dir/AppIcon.iconset"
    mkdir -p "$iconset_dir"

    /usr/bin/swift - "$tmp_icon_dir/icon_1024.png" <<'SWIFT'
import AppKit

let outputPath = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()

let rect = NSRect(origin: .zero, size: size)
let bgPath = NSBezierPath(roundedRect: rect.insetBy(dx: 72, dy: 72), xRadius: 200, yRadius: 200)
let gradient = NSGradient(
    starting: NSColor(calibratedRed: 0.12, green: 0.45, blue: 0.95, alpha: 1.0),
    ending: NSColor(calibratedRed: 0.06, green: 0.24, blue: 0.68, alpha: 1.0)
)
gradient?.draw(in: bgPath, angle: -45)

if let symbol = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil) {
    let config = NSImage.SymbolConfiguration(pointSize: 470, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let configured = symbol.withSymbolConfiguration(config) {
        let symSize = configured.size
        let symRect = NSRect(
            x: (size.width - symSize.width) / 2,
            y: (size.height - symSize.height) / 2,
            width: symSize.width,
            height: symSize.height
        )
        configured.draw(in: symRect)
    }
}

image.unlockFocus()
if let tiff = image.tiffRepresentation,
   let bitmap = NSBitmapImageRep(data: tiff),
   let png = bitmap.representation(using: .png, properties: [:]) {
    try png.write(to: URL(fileURLWithPath: outputPath))
}
SWIFT

    for s in 16 32 128 256 512; do
        sips -z "$s" "$s" "$tmp_icon_dir/icon_1024.png" --out "$iconset_dir/icon_${s}x${s}.png" >/dev/null
        local s2=$((s * 2))
        sips -z "$s2" "$s2" "$tmp_icon_dir/icon_1024.png" --out "$iconset_dir/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset_dir" -o "$RESOURCES_DIR/AppIcon.icns"
    rm -rf "$tmp_icon_dir"
}

if ! generate_icon 2>/dev/null; then
    echo "提示：跳过图标生成（不影响应用运行）。"
fi

echo "==> [5/5] 对应用进行本地签名（SIGN_IDENTITY=${SIGN_IDENTITY}）…"
codesign --force --deep --sign "$SIGN_IDENTITY" "$BUNDLE_DIR"

echo ""
echo "✅ 打包完成：$BUNDLE_DIR"

if [ "$INSTALL_TO_APPLICATIONS" -eq 1 ]; then
    DEST="/Applications/${APP_NAME}.app"
    echo "==> 正在安装到 $DEST …"
    rm -rf "$DEST"
    cp -R "$BUNDLE_DIR" "$DEST"
    echo "✅ 已安装到 $DEST"
    echo "首次清理微信前，请在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中勾选 隐私清理工具（MacPrivacyClean）。"
else
    echo "运行方式："
    echo "  open \"$BUNDLE_DIR\""
    echo "或直接安装到应用程序目录："
    echo "  $0 --install"
fi
