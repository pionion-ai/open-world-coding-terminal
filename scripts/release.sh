#!/bin/bash
# Builds Token Heist, signs it with a Developer ID certificate and packages it.
#
#   scripts/release.sh                       sign, verify, make dist/TokenHeist.dmg,
#                                            and install into /Applications
#   SKIP_INSTALL=1 scripts/release.sh        the same, without installing
#   NOTARY_PROFILE=name scripts/release.sh   also notarise and staple
#
# SIGN_IDENTITY picks the certificate; by default the first "Developer ID
# Application" identity in the keychain is used.
#
# To notarise, save credentials once (you will be asked for an app-specific password):
#   xcrun notarytool store-credentials sundown --apple-id <you@example.com> --team-id <TEAMID>
# then run:  NOTARY_PROFILE=sundown scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
if [ -z "$IDENTITY" ]; then
    echo "No Developer ID Application certificate found in the keychain." >&2
    exit 1
fi

./scripts/bundle.sh
APP="build/Token Heist.app"

# Hardened runtime and a secure timestamp are both required for notarisation.
# The helper is signed first, then the app around it.
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/MacOS/sundown-hook"
codesign --force --options runtime --timestamp --entitlements Resources/Sundown.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

mkdir -p dist
DMG="dist/TokenHeist.dmg"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Token Heist" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler staple "$APP"
    echo "Signed, notarised and stapled: $DMG"
else
    echo "Signed (not notarised): $DMG"
    echo "Other Macs will block it until it is notarised; see the top of this script."
fi

if [ -z "${SKIP_INSTALL:-}" ]; then
    ./scripts/install.sh
fi
