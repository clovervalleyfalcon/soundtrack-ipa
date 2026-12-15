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
APP="build/Payload/SoundTrack.app"
mkdir -p "$APP"

clang -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -fobjc-arc -O2 -Wall \
  -c objc/main.m -o build/main.o

clang -target arm64-apple-ios15.0 -isysroot "$SDK" \
  -miphoneos-version-min=15.0 -fuse-ld=lld \
  build/main.o -o "$APP/SoundTrack" \
  -framework UIKit -framework WebKit -framework AVFoundation \
  -framework Foundation -framework CoreGraphics -framework Security

cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>zh_CN</string>
	<key>CFBundleDisplayName</key>
	<string>声轨</string>
	<key>CFBundleExecutable</key>
	<string>SoundTrack</string>
	<key>CFBundleIdentifier</key>
	<string>com.soundtrack.player</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>SoundTrack</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>2.0</string>
	<key>CFBundleVersion</key>
	<string>2</string>
	<key>CFBundleIcons</key>
	<dict>
		<key>CFBundlePrimaryIcon</key>
		<dict>
			<key>CFBundleIconFiles</key>
			<array>
				<string>AppIcon60x60</string>
			</array>
			<key>CFBundleIconName</key>
			<string>AppIcon</string>
		</dict>
	</dict>
	<key>LSRequiresIPhoneOS</key>
	<true/>
	<key>MinimumOSVersion</key>
	<string>15.0</string>
	<key>UIDeviceFamily</key>
	<array>
		<integer>1</integer>
		<integer>2</integer>
	</array>
	<key>UILaunchScreen</key>
	<dict>
		<key>UIColorName</key>
		<string></string>
	</dict>
	<key>UIRequiresFullScreen</key>
	<true/>
	<key>UIStatusBarHidden</key>
	<true/>
	<key>UIBackgroundModes</key>
	<array>
		<string>audio</string>
	</array>
	<key>UISupportedInterfaceOrientations</key>
	<array>
		<string>UIInterfaceOrientationPortrait</string>
		<string>UIInterfaceOrientationLandscapeLeft</string>
		<string>UIInterfaceOrientationLandscapeRight</string>
	</array>
	<key>UISupportedInterfaceOrientations~ipad</key>
	<array>
		<string>UIInterfaceOrientationPortrait</string>
		<string>UIInterfaceOrientationPortraitUpsideDown</string>
		<string>UIInterfaceOrientationLandscapeLeft</string>
		<string>UIInterfaceOrientationLandscapeRight</string>
	</array>
	<key>UIViewControllerBasedStatusBarAppearance</key>
	<true/>
	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSAllowsArbitraryLoads</key>
		<true/>
		<key>NSAllowsArbitraryLoadsInWebContent</key>
		<true/>
		<key>NSAllowsArbitraryLoadsForMedia</key>
		<true/>
	</dict>
	<key>ITSAppUsesNonExemptEncryption</key>
	<false/>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/PkgInfo"
cp ios/index.html ios/app.js ios/style.css "$APP/"
if [ -f ios/AppIcon60x60@2x.png ]; then
  cp "ios/AppIcon60x60@2x.png" "$APP/AppIcon60x60@2x.png"
fi
if [ -f ios/AppIcon60x60@3x.png ]; then
  cp "ios/AppIcon60x60@3x.png" "$APP/AppIcon60x60@3x.png"
fi

file "$APP/SoundTrack" || true
ls -la "$APP"

cd build
zip -qry ../SoundTrack-standalone.ipa Payload
cd ..
ls -lh SoundTrack-standalone.ipa
unzip -l SoundTrack-standalone.ipa
