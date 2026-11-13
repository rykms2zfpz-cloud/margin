#!/bin/zsh
# Margin build script — no network needed.
#   ./build.sh            fast local build (this Mac's chip) → build/Margin.app
#   ./build.sh release    universal build (Apple silicon + Intel) → build/Margin-<version>.zip and .dmg for sharing
set -e
cd "$(dirname "$0")"
VERSION="0.2.0"
MODE="${1:-local}"

if [[ "$MODE" == "release" ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Margin
else
  swift build -c release
  BIN=.build/release/Margin
fi

APP=build/Margin.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Margin"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Templates "$APP/Contents/Resources/Templates"
cp -R Resources/Baseline "$APP/Contents/Resources/Baseline"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Margin</string>
  <key>CFBundleDisplayName</key><string>Margin</string>
  <key>CFBundleIdentifier</key><string>app.margin.writer</string>
  <key>CFBundleExecutable</key><string>Margin</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>Open source under the MIT licence.</string>
</dict></plist>
PLIST

# Signing: ad-hoc by default. Set MARGIN_SIGN_ID="Developer ID Application: …" to sign for distribution,
# and MARGIN_NOTARY_PROFILE=<keychain profile from `xcrun notarytool store-credentials`> to notarize.
SIGN_ID="${MARGIN_SIGN_ID:--}"
codesign --force --deep --options runtime --sign "$SIGN_ID" "$APP" >/dev/null 2>&1 || codesign --force --deep --sign - "$APP"
echo "Built $APP"

if [[ "$MODE" == "release" ]]; then
  ZIP="build/Margin-$VERSION.zip"; DMG="build/Margin-$VERSION.dmg"
  rm -f "$ZIP" "$DMG"
  ditto -c -k --keepParent "$APP" "$ZIP"
  STAGE=$(mktemp -d); cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Margin $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  if [[ -n "$MARGIN_NOTARY_PROFILE" ]]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$MARGIN_NOTARY_PROFILE" --wait && xcrun stapler staple "$DMG"
  fi
  echo "Release files: $ZIP  $DMG"
fi
