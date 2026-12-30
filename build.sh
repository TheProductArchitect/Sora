#!/bin/sh
set -e
cd "$(dirname "$0")"
app="build/Sora.app"
flags=""
# "./build.sh test" makes a separate copy with test shortcuts; the installed app has none.
if [ "$1" = test ]; then app="build-test/Sora.app"; flags="-D TESTHOOKS"; fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Repair/repair.sh "$app/Contents/Resources/repair.sh"
swiftc -O $flags -swift-version 5 -parse-as-library -target arm64-apple-macosx26.0 Sources/*/*.swift -o "$app/Contents/MacOS/VoiceAssistant"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.voiceassistant</string>
<key>CFBundleName</key><string>Sora</string>
<key>CFBundleExecutable</key><string>VoiceAssistant</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>SoraSource</key><string>$(pwd)</string>
<key>NSMicrophoneUsageDescription</key><string>Sora listens only while you hold Left Option or Right Command.</string>
</dict></plist>
PLIST
# A stable signing identity keeps the Screen Recording permission across rebuilds.
id=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
# Hardened runtime stops other software injecting code to borrow Sora's permissions. The microphone needs an entitlement.
codesign --force --options runtime --entitlements Sora.entitlements --sign "${id:--}" "$app"
echo "signed with ${id:-ad-hoc signature}"
