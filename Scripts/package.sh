#!/bin/bash
# Builds Tribar.app and a DMG into dist/. Usage: Scripts/package.sh [version]
set -euo pipefail
VERSION="${1:-0.1.0}"
BUILD="${TRIBAR_BUILD_NUMBER:-1}"
# Where the app looks for updates: the GitHub repository whose releases carry the DMG.
REPOSITORY="${TRIBAR_REPOSITORY:-jfinsmith/tribar}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ARCH_FLAGS=(--arch arm64 --arch x86_64)
if ! swift build -c release "${ARCH_FLAGS[@]}"; then
    echo "warning: universal build failed; building for this Mac's architecture only" >&2
    ARCH_FLAGS=()
    swift build -c release
fi
BIN="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/Tribar"

APP="dist/Tribar.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tribar"
sed -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD__/$BUILD/g" -e "s#__REPOSITORY__#$REPOSITORY#g" \
    Resources/Info.plist > "$APP/Contents/Info.plist"
cp CHANGELOG.md "$APP/Contents/Resources/CHANGELOG.md"

mkdir -p .build/tools
swiftc -O Scripts/make-icon.swift -o .build/tools/make-icon
.build/tools/make-icon dist/Tribar.iconset
iconutil -c icns dist/Tribar.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf dist/Tribar.iconset

# Ad hoc signature with a fixed designated requirement, so the Accessibility and Screen
# Recording grants survive an update instead of being tied to one build's hash.
codesign --force --sign - --identifier app.tribar.Tribar \
    -r='designated => identifier "app.tribar.Tribar"' "$APP"
codesign --verify --strict --verbose=2 "$APP"
lipo -archs "$APP/Contents/MacOS/Tribar"

STAGE="dist/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Tribar" -srcfolder "$STAGE" -ov -format UDZO "dist/Tribar-$VERSION.dmg"
rm -rf "$STAGE"
ls -la dist
