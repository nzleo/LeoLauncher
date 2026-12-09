#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="LeoLauncher"
if [[ "${1:-}" == "--preview" ]]; then APP_NAME="LeoLauncher Preview"; fi
CONFIGURATION="${CONFIGURATION:-release}"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"
build_args=(-c "$CONFIGURATION")
if [[ -n "${SDKROOT:-}" ]]; then build_args+=(--sdk "$SDKROOT"); fi
if [[ "$APP_NAME" == "LeoLauncher Preview" ]]; then
    build_args+=(--arch arm64 --arch x86_64)
fi
swift build "${build_args[@]}"
BUILD_DIR="$(swift build "${build_args[@]}" --show-bin-path)"
if [[ ! -f "$ROOT_DIR/Packaging/AppIcon.icns" || "$APP_NAME" == "LeoLauncher" ]]; then
    "$ROOT_DIR/Scripts/make-icon.sh"
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BUILD_DIR/LeoLauncher" "$MACOS_DIR/LeoLauncher"
cp "$ROOT_DIR/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ "$APP_NAME" == "LeoLauncher Preview" ]]; then
    plist="$CONTENTS_DIR/Info.plist"
    plutil -replace CFBundleIdentifier -string com.leo.leolauncher.preview "$plist"
    plutil -replace CFBundleName -string "$APP_NAME" "$plist"
    plutil -replace CFBundleDisplayName -string "$APP_NAME" "$plist"
    plutil -replace CFBundleURLTypes.0.CFBundleURLName -string com.leo.leolauncher.preview "$plist"
    plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json '["leolauncher-preview"]' "$plist"
fi
cp "$ROOT_DIR/Packaging/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null
fi

echo "Created $APP_DIR"
