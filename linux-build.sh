#!/usr/bin/env bash
set -euxo pipefail

SDK=""
for d in "${GITHUB_WORKSPACE}"/sdks/iPhoneOS*.sdk; do
  if [ -d "$d" ]; then SDK="$d"; fi
done
if [ -z "$SDK" ]; then
  echo "=== no SDK found, listing sdks dir ==="
  ls -la "${GITHUB_WORKSPACE}/sdks" || true
  exit 1
fi
echo "USING_SDK=$SDK"

which clang; clang --version
which ld64.lld || which ld.lld || true

rm -rf build
mkdir -p build/Payload/SoundTrack.app

clang -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -fobjc-arc -O2 -Wall \
  -c objc/main.m -o build/main.o

clang -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -fuse-ld=lld \
  build/main.o -o build/Payload/SoundTrack.app/SoundTrack \
  -framework UIKit -framework WebKit -framework AVFoundation \
  -framework Foundation -framework CoreGraphics

cp objc/Info.plist build/Payload/SoundTrack.app/Info.plist
printf 'APPL????' > build/Payload/SoundTrack.app/PkgInfo

file build/Payload/SoundTrack.app/SoundTrack || true

cd build
zip -qry ../SoundTrack-unsigned.ipa Payload
cd ..
ls -lh SoundTrack-unsigned.ipa
