#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/local-environment.sh"
CONFIGURATION="${CONFIGURATION:-release}"
BUILD_ARGS=(--build-system native --sdk "$SDK_PATH" -c "$CONFIGURATION")
if [[ "${1:-}" == --universal ]]; then BUILD_ARGS+=(--arch arm64 --arch x86_64); fi
swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
DIST_DIR="${REMOTE_MIC_DIST_DIR:-$ROOT/dist/builds}"
APP_DIR="$DIST_DIR/无线麦 Mac.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/XiaomiRemoteBridgeMac" "$APP_DIR/Contents/MacOS/"
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Contents/"
for resource in LICENSE COPYRIGHT THIRD_PARTY_NOTICES.md ATTRIBUTION.local.md README.md VALIDATION.md; do
    cp "$ROOT/$resource" "$APP_DIR/Contents/Resources/"
done
for resource in RC003-remote-photo.png ARN9-remote-photo.png; do
    if [[ -f "$ROOT/Resources/$resource" ]]; then cp "$ROOT/Resources/$resource" "$APP_DIR/Contents/Resources/"; fi
done
mkdir -p "$APP_DIR/Contents/Resources/device-profiles"
cp "$ROOT/device-profiles/"*.json "$APP_DIR/Contents/Resources/device-profiles/"
# Use a native symbol rendered locally rather than the upstream application's brand.
if [[ -f "$ROOT/Resources/RemoteMic.icns" ]]; then cp "$ROOT/Resources/RemoteMic.icns" "$APP_DIR/Contents/Resources/"; fi
# Distribution builds omit debug-symbol paths; executable code is unchanged by strip.
strip -S "$APP_DIR/Contents/MacOS/XiaomiRemoteBridgeMac"
codesign --force --options runtime --entitlements "$ROOT/Resources/XiaomiRemoteBridgeMac.entitlements" --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")"
ditto -c -k --keepParent "$APP_DIR" "$DIST_DIR/RemoteMicMac-$VERSION.zip"
(cd "$DIST_DIR" && shasum -a 256 "RemoteMicMac-$VERSION.zip" > SHA256SUMS.txt)
echo "已构建：$APP_DIR"
