#!/bin/sh
# Build, install and relaunch Sora. Permissions are left alone.
set -e
cd "$(dirname "$0")"
if ! security find-identity -v -p codesigning | grep -q "Apple Development"; then
    echo "No Apple Development certificate, so macOS would ask for every permission again after this install."
    echo "Create one in Xcode (Settings > Accounts > Manage Certificates), or run: ./install.sh --anyway"
    [ "$1" = "--anyway" ] || exit 1
fi
./build.sh
app=/Applications/Sora.app
pkill -f "^$app/Contents/MacOS/VoiceAssistant" || true
sleep 1
rm -rf "$app"
ditto build/Sora.app "$app"
open "$app"
echo "Sora installed."
