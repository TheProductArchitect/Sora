#!/bin/sh
# Makes a disk image that opens without security warnings.
# Usage: VERSION=1.0 ./release.sh          (add --skip-notary to try it without Apple)
# Needs a "Developer ID Application" certificate, and once: xcrun notarytool store-credentials wilma-notary
set -e
cd "$(dirname "$0")"
export APP_NAME="${APP_NAME:-Wilma}" VERSION="${VERSION:-1.0}"
kind="Developer ID Application"
if [ "$1" = --skip-notary ]; then kind="Apple Development"; fi
SIGN_ID=$(security find-identity -v -p codesigning | awk -v k="$kind" 'index($0, k) {print $2; exit}')
export SIGN_ID
if [ -z "$SIGN_ID" ]; then echo "No \"$kind\" certificate found. In Xcode: Settings > Accounts > Manage Certificates > + > $kind."; exit 1; fi

./build.sh release
app="build-release/$APP_NAME.app"; dmg="build-release/$APP_NAME-$VERSION.dmg"
codesign --verify --strict "$app"
stage=$(mktemp -d)
ditto "$app" "$stage/$APP_NAME.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname "$APP_NAME" -srcfolder "$stage" -format UDZO "$dmg"
codesign --force --timestamp --sign "$SIGN_ID" "$dmg"
if [ "$1" = --skip-notary ]; then echo "Test image, not for sharing: $dmg"; exit; fi

xcrun notarytool submit "$dmg" --keychain-profile wilma-notary --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
echo "Ready to share: $dmg"
