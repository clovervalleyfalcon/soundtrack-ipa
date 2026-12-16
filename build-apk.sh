#!/usr/bin/env bash
set -euxo pipefail

SDK="${ANDROID_HOME:-/usr/local/lib/android/sdk}"
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)
PLATFORM=$(ls -d "$SDK"/platforms/android-* 2>/dev/null | sort -V | tail -1)
echo "SDK=$SDK"
echo "BUILD_TOOLS=$BT"
echo "PLATFORM=$PLATFORM"

AAPT2="$BT/aapt2"
ZIPALIGN="$BT/zipalign"
APKSIGNER="$BT/apksigner"
JAR="$PLATFORM/android.jar"

rm -rf build
mkdir -p build/gen build/classes build/dex

echo "== 1. compile resources =="
"$AAPT2" compile --dir android/res -o build/res.zip

echo "== 2. link resources + assets =="
"$AAPT2" link -o build/app-unsigned.apk \
  -I "$JAR" \
  --manifest android/AndroidManifest.xml \
  -R build/res.zip \
  -A android/assets \
  --java build/gen \
  --min-sdk-version 21 --target-sdk-version 33

echo "== 3. javac =="
javac -encoding UTF-8 -source 8 -target 8 \
  -bootclasspath "$JAR" -classpath "$JAR" \
  -d build/classes \
  $(find build/gen -name '*.java') \
  $(find android/src -name '*.java')

echo "== 4. dex =="
"$BT/d8" --lib "$JAR" --min-api 21 --output build/dex \
  $(find build/classes -name '*.class')
ls -la build/dex

echo "== 5. pack dex into apk =="
cp build/app-unsigned.apk build/app-with-dex.apk
(cd build/dex && zip -q ../app-with-dex.apk classes.dex)

echo "== 6. zipalign =="
"$ZIPALIGN" -f -p 4 build/app-with-dex.apk build/app-aligned.apk

echo "== 7. keystore =="
if [ ! -f keystore.jks ]; then
  keytool -genkeypair -keystore keystore.jks \
    -storepass android -keypass android \
    -alias soundtrack -keyalg RSA -keysize 2048 -validity 10950 \
    -dname "CN=SoundTrack, OU=App, O=SoundTrack, L=Chongqing, C=CN"
fi

echo "== 8. sign =="
"$APKSIGNER" sign --ks keystore.jks --ks-pass pass:android --key-pass pass:android \
  --v1-signing-enabled true --v2-signing-enabled true \
  --out SoundTrack-Android.apk build/app-aligned.apk

echo "== 9. verify =="
"$APKSIGNER" verify --print-certs SoundTrack-Android.apk
"$ZIPALIGN" -c 4 SoundTrack-Android.apk && echo "ZIPALIGN_OK"

ls -lh SoundTrack-Android.apk
unzip -l SoundTrack-Android.apk
