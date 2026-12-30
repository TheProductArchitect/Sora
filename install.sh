#!/bin/sh
# Build, install and relaunch Wilma. Permissions are left alone.
set -e
cd "$(dirname "$0")"
if ! security find-identity -v -p codesigning | grep -q "Apple Development"; then
    echo "No Apple Development certificate, so macOS would ask for every permission again after this install."
    echo "Create one in Xcode (Settings > Accounts > Manage Certificates), or run: ./install.sh --anyway"
    [ "$1" = "--anyway" ] || exit 1
fi
./build.sh
app=/Applications/Wilma.app
pkill -f "^$app/Contents/MacOS/VoiceAssistant" || true
# The app used to be called Sora. Only move it aside if it really is this app.
old=/Applications/Sora.app
if [ "$(plutil -extract CFBundleIdentifier raw "$old/Contents/Info.plist" 2>/dev/null)" = local.voiceassistant ]; then
    pkill -f "^$old/Contents/MacOS/VoiceAssistant" || true
    mv "$old" "$HOME/.Trash/Sora $(date +%Y%m%d-%H%M%S).app"
fi
sleep 1
rm -rf "$app"
ditto build/Wilma.app "$app"
open "$app"
echo "Wilma installed."
