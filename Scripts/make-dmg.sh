#!/usr/bin/env bash
#
# make-dmg.sh — package a shareable DMG for ordinary users.
#
# Usage:  ./Scripts/make-dmg.sh
# Output: dist/LeoLauncher-<version>.dmg
#
# DMG contents:
#   LeoLauncher.app     ad-hoc signed; drag into Applications
#   Applications        symlink for drag-install
#   安装说明.txt         Gatekeeper first-open steps
#
# Signing: ad-hoc only. No Apple Developer ID, no notarization.
# First open from a downloaded DMG will be blocked by Gatekeeper;
# that is expected. The install note explains how to allow it.
#
set -euo pipefail

APP_NAME="LeoLauncher"
VOL_NAME="LeoLauncher"
if [[ "${1:-}" == "--preview" ]]; then
    APP_NAME="LeoLauncher Preview"
    VOL_NAME="$APP_NAME"
elif [[ "${1:-}" == "--navigation-preview" ]]; then
    APP_NAME="LeoLauncher Navigation Preview"
    VOL_NAME="$APP_NAME"
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Packaging/Info.plist")"
echo "==> version: ${VERSION}"

echo ""
echo "=== package app ==="
"$ROOT_DIR/Scripts/package-app.sh" "$@"

APP_SRC="$ROOT_DIR/dist/$APP_NAME.app"
if [[ ! -d "$APP_SRC" ]]; then
    echo "error: missing $APP_SRC" >&2
    exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD"
cp -R "$APP_SRC" "$PAYLOAD/"
if [[ "$APP_NAME" == "LeoLauncher Navigation Preview" ]]; then
    cat > "$PAYLOAD/试用说明.txt" <<'GUIDE'
打开 LeoLauncher Navigation Preview.app 即可试用。此版本使用独立的本机设置和图标缓存。
主界面：Control + Option + Shift + 空格。也可运行 open 'leolauncher-navigation-preview://show'。
单击空白或按一次 Esc 收起。设置 → 分类 → 查看所有应用（含已隐藏）可以检查完整清单。
需要 macOS 14 或更高。此本地构建使用临时签名。
GUIDE
elif [[ "$APP_NAME" == "LeoLauncher Preview" ]]; then
    cat > "$PAYLOAD/试用说明.txt" <<'GUIDE'
直接双击 LeoLauncher Preview.app，或先把它复制到你自己的文件夹再打开。
试用版首次启动时读取已有布局的副本，之后写入“应用程序支持/LeoLauncher Preview”。
试用版使用独立的 Bundle ID、缓存和快捷键。原有布局、壁纸和 iCloud 文件继续由正式版管理。
主界面：Control + Option + Shift + 空格。搜索：Control + Option + Shift + Command + 空格。
也可在终端运行 open 'leolauncher-preview://show'。退出试用版可使用它自己的菜单栏图标（实心方格）。
需要 macOS 14 或更高。此本地构建使用临时签名。
GUIDE
else
ln -s /Applications "$PAYLOAD/Applications"

cat > "$PAYLOAD/安装说明.txt" <<GUIDE
LeoLauncher — 安装说明 / Install
========================================

需要 macOS 14 或更高。


第 1 步：安装 App
----------------------------------------
把 LeoLauncher.app 拖到旁边的 Applications（应用程序）文件夹。


第 2 步：首次打开（重要）
----------------------------------------
本 App 没有购买 Apple 开发者证书、也未做公证，所以首次打开会被系统拦下，
提示「无法打开，因为无法验证开发者」。这是正常的，按下面任一种方式放行：

方式 A（推荐）
  1. 在「应用程序」里找到 LeoLauncher
  2. 按住 Control 键点击它，选择「打开」
  3. 弹窗里再点一次「打开」

方式 B
  先双击一次（会被拦），然后打开
  系统设置 ▸ 隐私与安全性，往下翻找到相关提示，点「仍要打开」

方式 C（命令行，最快）
  在「终端」里执行：
      xattr -dr com.apple.quarantine /Applications/LeoLauncher.app


第 3 步：呼出启动器
----------------------------------------
默认快捷键是 Option + Shift + Space（⌥⇧ Space）。弹出后直接打字搜索，支持拼音。
点空白或按 Esc 关闭。快捷键可在设置里改。
搜索优先：Option + Control + Space（⌥⌃ Space）。


English
----------------------------------------
1. Drag LeoLauncher.app into Applications.
2. First launch is blocked by Gatekeeper (unsigned / not notarized). That is expected.
   Control-click the app → Open → Open again.
   Or: xattr -dr com.apple.quarantine /Applications/LeoLauncher.app
3. Press Option-Shift-Space (⌥⇧ Space) to show the launcher.
   Search-first: Option-Control-Space (⌥⌃ Space).


项目主页 / Homepage
----------------------------------------
https://nzleo.github.io/LeoLauncher/
https://github.com/nzleo/LeoLauncher/releases/latest
GUIDE
fi

echo ""
echo "=== create DMG ==="
DIST_DIR="$ROOT_DIR/dist"
mkdir -p "$DIST_DIR"
DMG_PATH="$DIST_DIR/${APP_NAME// /-}-$VERSION.dmg"
rm -f "$DMG_PATH"

hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$PAYLOAD" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH" >/dev/null

echo ""
echo "Created $DMG_PATH"
echo "Size: $(du -h "$DMG_PATH" | cut -f1)"
echo "First-open guidance is included in the image."
