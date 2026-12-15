#!/usr/bin/env bash
# 在任意一台 Mac 上跑这个脚本，就能得到 SoundTrack-unsigned.ipa
# 用法： bash build-mac.sh
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo ">> 安装 xcodegen ..."
  if command -v brew >/dev/null 2>&1; then
    brew install xcodegen
  else
    echo "没有 Homebrew，请先装：/bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
    exit 1
  fi
fi

echo ">> 生成工程"
xcodegen generate

echo ">> 编译（不签名）"
xcodebuild \
  -project SoundTrack.xcodeproj \
  -scheme SoundTrack \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  build

APP_PATH="build/Build/Products/Release-iphoneos/SoundTrack.app"
rm -rf Payload SoundTrack-unsigned.ipa
mkdir Payload
cp -R "$APP_PATH" Payload/
zip -qry SoundTrack-unsigned.ipa Payload

echo ">> 完成：$(pwd)/SoundTrack-unsigned.ipa"
ls -lh SoundTrack-unsigned.ipa
