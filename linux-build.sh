#!/usr/bin/env bash
set -euxo pipefail

SDK=""
for d in "${GITHUB_WORKSPACE}"/sdks/iPhoneOS*.sdk; do
  if [ -d "$d" ]; then SDK="$d"; fi
done
if [ -z "$SDK" ]; then
  echo "no SDK"; ls -la "${GITHUB_WORKSPACE}/sdks" || true; exit 1
fi
echo "USING_SDK=$SDK"

rm -rf build
mkdir -p build/Payload/SoundTrack.app

clang -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -fobjc-arc -O2 -Wall \
  -c objc/main.m -o build/main.o

clang -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -fuse-ld=lld \
  build/main.o -o build/Payload/SoundTrack.app/SoundTrack \
  -framework UIKit -framework WebKit -framework AVFoundation \
  -framework Foundation -framework CoreGraphics -framework Security

cp objc/Info.plist build/Payload/SoundTrack.app/Info.plist
printf 'APPL????' > build/Payload/SoundTrack.app/PkgInfo
cp ios/index.html ios/app.js ios/style.css build/Payload/SoundTrack.app/

file build/Payload/SoundTrack.app/SoundTrack || true
ls -la build/Payload/SoundTrack.app

cd build
zip -qry ../SoundTrack-standalone.ipa Payload
cd ..
ls -lh SoundTrack-standalone.ipa
