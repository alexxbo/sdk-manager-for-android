#!/bin/zsh
# Builds "SDK Manager for Android.app" next to the package: universal (arm64 + x86_64), the whole bundle ad-hoc signed.
# VERSION is the marketing version (CFBundleShortVersionString), BUILD the build number (CFBundleVersion).
# No Developer ID signing: without notarization the first launch goes through Privacy & Security > Open Anyway.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.0.0-dev}"
BUILD="${BUILD:-0.0.0-dev}"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
APP="SDK Manager for Android.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/AndroidManager" "$APP/Contents/MacOS/AndroidManager"
# The fonts live in SwiftPM's resource bundle, whose layout differs between toolchains (flat or macOS-style).
# They are copied to Contents/Resources/Fonts because the app looks there; Bundle.module is not used since codesign
# rejects a bundle placed in the app root.
FONTS="$(find "$BIN" -maxdepth 4 -type d -name Fonts -path "*_AndroidManager.bundle*" | head -n 1)"
[[ -n "$FONTS" ]] || { echo "Fonts resource folder not found under $BIN" >&2; exit 1; }
cp -R "$FONTS" "$APP/Contents/Resources/Fonts"
cp -R Sources/AndroidManager/Resources/DeviceFrames "$APP/Contents/Resources/DeviceFrames"
# The icon is compiled from the layered SVG source in icon/AppIcon.icon. Only actool from Xcode 26 or later reads
# .icon, so with an older Xcode the build goes on with the generic app icon instead of failing. actool can resolve a
# relative path against a folder other than the current one, so every path it gets is absolute.
ICON_KEYS=""
if out=$(xcrun actool "$PWD/icon/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --app-icon AppIcon \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-partial-info-plist "$PWD/.build/AppIcon-partial.plist" 2>&1) && [[ -f "$APP/Contents/Resources/Assets.car" ]]; then
  ICON_KEYS="<key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>"
else
  print -r -- "$out" >&2
  echo "No app icon: compiling icon/AppIcon.icon needs actool from Xcode 26 or later" >&2
  # A CI or release build must not ship the generic icon while every check stays green.
  [[ -z "${CI:-}" ]] || exit 1
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.alexxbo.sdk-manager-for-android</string>
  <key>CFBundleName</key><string>SDK Manager</string>
  <key>CFBundleDisplayName</key><string>SDK Manager for Android</string>
  <key>CFBundleExecutable</key><string>AndroidManager</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSRequiresAquaSystemAppearance</key><false/>
  $ICON_KEYS
</dict></plist>
PLIST
# Signed last, after Info.plist and the icon are in: the linker only signs the bare binary, which leaves the bundle unsigned.
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP $VERSION ($BUILD)"
