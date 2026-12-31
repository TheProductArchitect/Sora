#!/bin/sh
set -e
cd "$(dirname "$0")"
app="build/Wilma.app"
flags=""
name="${APP_NAME:-Wilma}"
bundle="local.voiceassistant"
source="$(pwd)"
# "./build.sh test" makes a separate copy with test shortcuts; the installed app has none.
if [ "$1" = test ]; then app="build-test/Wilma.app"; flags="-D TESTHOOKS"; fi
# "./build.sh release" makes the copy other people download. It leaves out this Mac's source folder, so self-repair stays off.
if [ "$1" = release ]; then
  app="build-release/$name.app"; bundle="${BUNDLE_ID:-me.venugopinath.voiceassistant}"; source=""
  flags="-gnone -file-prefix-map $(pwd)=."
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Repair/repair.sh "$app/Contents/Resources/repair.sh"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
swiftc -O $flags -swift-version 5 -parse-as-library -target arm64-apple-macosx26.0 Sources/*/*.swift -o "$app/Contents/MacOS/VoiceAssistant"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleExecutable</key><string>VoiceAssistant</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleShortVersionString</key><string>${VERSION:-1.0}</string>
<key>CFBundleVersion</key><string>${VERSION:-1.0}</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>SourceFolder</key><string>$source</string>
<key>NSMicrophoneUsageDescription</key><string>$name listens only while you hold Left Option or Right Command.</string>
</dict></plist>
PLIST
if [ "$1" = release ]; then
  codesign --force --options runtime --timestamp --entitlements Wilma.entitlements --sign "$SIGN_ID" "$app"
  exit
fi
# A stable signing identity keeps the Screen Recording permission across rebuilds.
id=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
# Hardened runtime stops other software injecting code to borrow Wilma's permissions. The microphone needs an entitlement.
codesign --force --options runtime --entitlements Wilma.entitlements --sign "${id:--}" "$app"
echo "signed with ${id:-ad-hoc signature}"
