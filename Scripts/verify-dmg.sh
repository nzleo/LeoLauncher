#!/usr/bin/env bash
# Verify the distribution image without installing or launching the app.
set -euo pipefail

dmg=${1:?Pass the path to the release DMG}
source_plist="$(dirname "$0")/../Packaging/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$source_plist")
test "$(basename "$dmg")" = "LeoLauncher-$version.dmg"

hdiutil verify "$dmg"
# Let Disk Arbitration choose the mount point. External scratch volumes may
# reject nested mounts, and another copy may already occupy /Volumes/LeoLauncher.
mount_dir=$(hdiutil attach -readonly -nobrowse -plist "$dmg" | python3 -c '
import plistlib, sys
entities = plistlib.loads(sys.stdin.buffer.read())["system-entities"]
mount, = [item["mount-point"] for item in entities if "mount-point" in item]
print(mount)
')
trap 'hdiutil detach "$mount_dir"' EXIT

ls -la "$mount_dir"
test "$(readlink "$mount_dir/Applications")" = /Applications
test -s "$mount_dir/安装说明.txt"
apps=("$mount_dir"/*.app)
test "${#apps[@]}" = 1
app="$mount_dir/LeoLauncher.app"
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/LeoLauncher"
test -x "$binary"
test -s "$app/Contents/Resources/AppIcon.icns"

for key in CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
    value=$(plutil -extract "$key" raw "$plist")
    echo "$key=$value"
    test "$value" = "$(plutil -extract "$key" raw "$source_plist")"
done
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = com.leo.leolauncher
test "$(plutil -extract CFBundleExecutable raw "$plist")" = LeoLauncher
test "$(plutil -extract CFBundleName raw "$plist")" = LeoLauncher
test "$(plutil -extract CFBundleDisplayName raw "$plist")" = LeoLauncher

file "$binary"
minimum=$(plutil -extract LSMinimumSystemVersion raw "$plist")
for arch in arm64 x86_64; do
    lipo "$binary" -verify_arch "$arch"
    test "$(vtool -arch "$arch" -show-build "$binary" | awk '$1 == "minos" {print $2}')" = "$minimum"
    signature=$(codesign -dvv --arch "$arch" "$app" 2>&1)
    echo "$signature"
    grep -Fxq 'Identifier=com.leo.leolauncher' <<< "$signature"
    grep -Fxq 'Signature=adhoc' <<< "$signature"
done
codesign --verify --deep --strict --all-architectures --verbose=2 "$app"
python3 "$(dirname "$0")/../Tests/Launch/check_binary.py" "$binary"
shasum -a 256 "$dmg"
