#!/bin/bash
# 打包「甲方快乐器」：编译 Release → 组装 .app → 生成图标 → 签名 → 制作 DMG
# 用法：bash Scripts/build_app.sh [--install] [--dmg-only] [--app-only]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="甲方快乐器"
APP_PATH="build/${APP_NAME}.app"
DMG_PATH="build/${APP_NAME}.dmg"
ICON_SRC="build/icon/AppIcon.icns"
INSTALL_DIR="/Applications"
DO_INSTALL=0
DO_DMG=1
DO_APP=1

for arg in "$@"; do
  case "$arg" in
    --install) DO_INSTALL=1 ;;
    --dmg-only) DO_APP=0; DO_DMG=1 ;;
    --app-only) DO_APP=1; DO_DMG=0 ;;
    *) echo "未知参数：$arg" >&2; exit 2 ;;
  esac
done

VERSION=$(tr -d '[:space:]' < VERSION)
echo "==> 打包 ${APP_NAME} v${VERSION}"

if [ "$DO_APP" = "1" ]; then
  echo "==> [1/5] 编译 Release"
  swift build -c release
  BIN_PATH="$(swift build -c release --show-bin-path)/JiafangApp"

  echo "==> [2/5] 生成图标"
  rm -rf build/icon
  mkdir -p build/icon
  swift Scripts/generate_icon.swift build/icon/AppIcon.iconset >/dev/null
  iconutil -c icns build/icon/AppIcon.iconset -o "$ICON_SRC"

  echo "==> [3/5] 组装 .app"
  rm -rf "$APP_PATH"
  mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
  cp "$BIN_PATH" "$APP_PATH/Contents/MacOS/JiafangApp"
  cp Resources/Info.plist "$APP_PATH/Contents/Info.plist"
  cp "$ICON_SRC" "$APP_PATH/Contents/Resources/AppIcon.icns"
  # SwiftPM 资源包（收款码图片等）
  RESOURCE_BUNDLE="$(dirname "$BIN_PATH")/JiafangKuaileqi_JiafangUI.bundle"
  if [ -d "$RESOURCE_BUNDLE" ]; then
    cp -R "$RESOURCE_BUNDLE" "$APP_PATH/Contents/Resources/"
  else
    echo "缺少资源包：$RESOURCE_BUNDLE" >&2
    exit 1
  fi
  printf 'APPL????' > "$APP_PATH/Contents/PkgInfo"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$APP_PATH/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${VERSION}" "$APP_PATH/Contents/Info.plist"

  echo "==> [4/5] 签名"
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'GerbeeTranslate Local Signing' | sed -E 's/.*"(.+)".*/\1/' || true)"
  if [ -n "$SIGN_IDENTITY" ]; then
    codesign --force --deep --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP_PATH"
    echo "    已用本地证书签名：$SIGN_IDENTITY"
  else
    codesign --force --deep --sign - "$APP_PATH"
    echo "    已用 ad-hoc 签名"
  fi
  codesign --verify --verbose "$APP_PATH"
fi

if [ "$DO_DMG" = "1" ]; then
  echo "==> [5/5] 制作 DMG"
  STAGE="build/dmg-stage"
  rm -rf "$STAGE" "$DMG_PATH"
  mkdir -p "$STAGE"
  cp -R "$APP_PATH" "$STAGE/${APP_NAME}.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "${APP_NAME}" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
  rm -rf "$STAGE"
  echo "    DMG：$DMG_PATH"
fi

if [ "$DO_INSTALL" = "1" ]; then
  echo "==> 安装到 ${INSTALL_DIR}"
  rm -rf "${INSTALL_DIR}/${APP_NAME}.app"
  cp -R "$APP_PATH" "${INSTALL_DIR}/${APP_NAME}.app"
  codesign --verify --verbose "${INSTALL_DIR}/${APP_NAME}.app"
  xattr -dr com.apple.quarantine "${INSTALL_DIR}/${APP_NAME}.app" 2>/dev/null || true
  echo "    已安装：${INSTALL_DIR}/${APP_NAME}.app"
fi

echo "==> 完成"
