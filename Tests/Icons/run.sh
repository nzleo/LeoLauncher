#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
temp=$(mktemp -d "${TMPDIR:-/tmp}/launcher-check.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
    Sources/LeoLauncher/{IconCache,IconColor,Models,LauncherProfile,HotKeyCenter,Search,Theme,Quotes}.swift \
    Tests/Icons/Checks.swift -o "$temp/check"
"$temp/check"
