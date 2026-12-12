#!/usr/bin/env zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DefaultAppsManager"
DISPLAY_NAME="默认应用管理"
BUNDLE_ID="com.local.DefaultAppsManager"
BUILD_APP_DIR="$PROJECT_DIR/dist/${APP_NAME}.app"
MASTER_ICON="$PROJECT_DIR/Resources/AppIcon.png"
SHOULD_INSTALL=0
TARGET_DIR="/Applications"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)
      SHOULD_INSTALL=1
      shift
      ;;
    --target-dir)
      TARGET_DIR="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: ./scripts/build_app.sh [--install] [--target-dir <dir>]"
      echo "  Default: builds and packages a signed runnable bundle at dist/${APP_NAME}.app without touching /Applications."
      echo "  --install: validates and installs dist/${APP_NAME}.app into TARGET_DIR (default: /Applications) with rollback protection."
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

echo "==> Building Release binary..."
cd "$PROJECT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

if [[ ! -f "$MASTER_ICON" ]]; then
  echo "Error: master icon not found at $MASTER_ICON" >&2
  exit 1
fi

echo "==> Generating macOS app icon (.icns) from Resources/AppIcon.png..."
ICONSET_DIR="$PROJECT_DIR/dist/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

typeset -a ICON_SPECS
ICON_SPECS=(
  "icon_16x16.png:16"
  "icon_16x16@2x.png:32"
  "icon_32x32.png:32"
  "icon_32x32@2x.png:64"
  "icon_128x128.png:128"
  "icon_128x128@2x.png:256"
  "icon_256x256.png:256"
  "icon_256x256@2x.png:512"
  "icon_512x512.png:512"
  "icon_512x512@2x.png:1024"
)

for entry in "${ICON_SPECS[@]}"; do
  filename="${entry%%:*}"
  px="${entry##*:}"
  if [[ "$px" == "1024" ]]; then
    cp "$MASTER_ICON" "$ICONSET_DIR/$filename"
  else
    sips -z "$px" "$px" "$MASTER_ICON" --out "$ICONSET_DIR/$filename" >/dev/null
  fi
done

iconutil -c icns "$ICONSET_DIR" -o "$PROJECT_DIR/dist/AppIcon.icns"

echo "==> Assembling runnable .app bundle at ${BUILD_APP_DIR}..."
rm -rf "$BUILD_APP_DIR"
mkdir -p "$BUILD_APP_DIR/Contents/MacOS" "$BUILD_APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$BUILD_APP_DIR/Contents/MacOS/${APP_NAME}"
cp "$PROJECT_DIR/dist/AppIcon.icns" "$BUILD_APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$BUILD_APP_DIR/Contents/Info.plist" <<EOF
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
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.1.1</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

xattr -cr "$BUILD_APP_DIR" >/dev/null 2>&1 || true
codesign --force --deep --sign - "$BUILD_APP_DIR"

echo "==> Validating built bundle..."
plutil -lint "$BUILD_APP_DIR/Contents/Info.plist" >/dev/null
codesign --verify --deep --strict "$BUILD_APP_DIR"

echo "Build complete! Runnable bundle ready at ${BUILD_APP_DIR}"

if [[ "$SHOULD_INSTALL" -eq 1 ]]; then
  "$PROJECT_DIR/scripts/install_app.sh" --source "$BUILD_APP_DIR" --target-dir "$TARGET_DIR"
fi
