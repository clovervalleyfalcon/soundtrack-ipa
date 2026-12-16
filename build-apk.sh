#!/usr/bin/env bash
set -euxo pipefail

SDK="${ANDROID_HOME:-/usr/local/lib/android/sdk}"

BT=""
for v in 35.0.1 35.0.0 34.0.0 36.0.0 33.0.2; do
  if [ -d "$SDK/build-tools/$v" ]; then BT="$SDK/build-tools/$v"; break; fi
done
if [ -z "$BT" ]; then BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1); fi

PLATFORM=""
for v in android-35 android-34 android-36 android-33; do
  if [ -d "$SDK/platforms/$v" ]; then PLATFORM="$SDK/platforms/$v"; break; fi
done
if [ -z "$PLATFORM" ]; then
  PLATFORM=$(ls -d "$SDK"/platforms/android-* 2>/dev/null | grep -v -i beta | sort -V | tail -1)
fi

echo "SDK=$SDK"
echo "BUILD_TOOLS=$BT"
echo "PLATFORM=$PLATFORM"

AAPT2="$BT/aapt2"
ZIPALIGN="$BT/zipalign"
APKSIGNER="$BT/apksigner"
JAR="$PLATFORM/android.jar"

rm -rf build
mkdir -p build/gen build/classes build/dex

echo "== 1. compile + link resources =="
"$AAPT2" compile --dir android/res -o build/res.zip

"$AAPT2" link -o build/app-unsigned.apk \
  -I "$JAR" \
  --manifest android/AndroidManifest.xml \
  -R build/res.zip \
  --auto-add-overlay \
  -A android/assets \
  --java build/gen \
  --min-sdk-version 21 --target-sdk-version 33

echo "== 2. javac =="
javac -encoding UTF-8 -source 8 -target 8 \
  -bootclasspath "$JAR" -classpath "$JAR" \
  -d build/classes \
  $(find build/gen -name '*.java') \
  $(find android/src -name '*.java')

echo "== 3. dex =="
"$BT/d8" --lib "$JAR" --min-api 21 --output build/dex \
  $(find build/classes -name '*.class')
ls -la build/dex

echo "== 4. pack dex into apk =="
cp build/app-unsigned.apk build/app-with-dex.apk
(cd build/dex && zip -q ../app-with-dex.apk classes.dex)

echo "== 5. zipalign =="
"$ZIPALIGN" -f -p 4 build/app-with-dex.apk build/app-aligned.apk

echo "== 6. keystore =="
KS=keystore.jks
if [ -f android/soundtrack.jks ]; then
  KS=android/soundtrack.jks
  echo "using pinned keystore android/soundtrack.jks"
elif [ ! -f keystore.jks ]; then
  keytool -genkeypair -keystore keystore.jks \
    -storepass android -keypass android \
    -alias soundtrack -keyalg RSA -keysize 2048 -validity 10950 \
    -dname "CN=SoundTrack, OU=App, O=SoundTrack, L=Chongqing, C=CN"
fi

echo "== 7. sign =="
"$APKSIGNER" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
  --v1-signing-enabled true --v2-signing-enabled true \
  --out SoundTrack-Android.apk build/app-aligned.apk

echo "== 8. verify =="
"$APKSIGNER" verify --print-certs SoundTrack-Android.apk
"$ZIPALIGN" -c 4 SoundTrack-Android.apk && echo "ZIPALIGN_OK"

ls -lh SoundTrack-Android.apk
unzip -l SoundTrack-Android.apk
