#!/usr/bin/env bash
#
# 一键出 ipa（必须在 macOS + Xcode 27 上跑，Linux/Windows 编译不了 iOS 工程）
#
# 用法：
#   ./build-ipa.sh unsigned   # 不签名，产出可直接丢给「全能签」重签名的 ipa（默认）
#   ./build-ipa.sh signed     # 用你 Xcode 登录的开发者证书签名导出 ipa
#
# 产物：build/ipa/ 目录
#

set -euo pipefail

MODE="${1:-unsigned}"
PROJECT="ChessCapture.xcodeproj"
SCHEME="ChessCapture"
BUILD_DIR="build"
OUT_DIR="$BUILD_DIR/ipa"

echo "==> 清理旧产物"
rm -rf "$BUILD_DIR"
mkdir -p "$OUT_DIR"

if [ "$MODE" = "unsigned" ]; then
  echo "==> 编译（不签名）"
  # CODE_SIGNING_ALLOWED=NO：完全跳过签名，得到一个未签名的 .app
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration Release \
    -sdk iphoneos \
    -derivedDataPath "$BUILD_DIR/dd" \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    build

  APP_PATH="$BUILD_DIR/dd/Build/Products/Release-iphoneos/$SCHEME.app"
  if [ ! -d "$APP_PATH" ]; then
    echo "!! 找不到编译产物：$APP_PATH"; exit 1
  fi

  echo "==> 组装 ipa（Payload 目录 + 压缩）"
  rm -rf "$BUILD_DIR/Payload"
  mkdir -p "$BUILD_DIR/Payload"
  cp -R "$APP_PATH" "$BUILD_DIR/Payload/"
  ( cd "$BUILD_DIR" && zip -qry "$SCHEME-unsigned.ipa" Payload )
  mv "$BUILD_DIR/$SCHEME-unsigned.ipa" "$OUT_DIR/"

  echo "==> 完成：$OUT_DIR/$SCHEME-unsigned.ipa"
  echo "    把这个 ipa 传到手机，用「全能签」选证书重签名即可安装。"

else
  echo "==> 归档（用开发者证书自动签名）"
  # 先确认 ExportOptions.plist 里的 teamID 已填
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$BUILD_DIR/$SCHEME.xcarchive" \
    -allowProvisioningUpdates \
    archive

  echo "==> 导出 ipa"
  xcodebuild -exportArchive \
    -archivePath "$BUILD_DIR/$SCHEME.xcarchive" \
    -exportOptionsPlist ExportOptions.plist \
    -exportPath "$OUT_DIR" \
    -allowProvisioningUpdates

  echo "==> 完成：$OUT_DIR"
fi
