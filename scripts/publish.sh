#!/bin/bash
# Makes the build to hand to other people: universal, signed, notarised, checked.
#
#   NOTARY_PROFILE=name scripts/publish.sh     the real thing
#   ALLOW_UNNOTARISED=1 scripts/publish.sh     a dry run: everything except Apple's notary
#
# Save notary credentials once (asks for an app-specific password from appleid.apple.com):
#   xcrun notarytool store-credentials token-heist --apple-id <you@example.com> --team-id <TEAMID>
#
# Nothing is uploaded anywhere except to Apple's notary. Publishing the disk image
# (a GitHub release, a website) is a separate step you do yourself.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "✗ $1" >&2; exit 1; }
ok() { echo "✓ $1"; }

if [ -z "${NOTARY_PROFILE:-}" ] && [ -z "${ALLOW_UNNOTARISED:-}" ]; then
    fail "Set NOTARY_PROFILE (see the top of this script), or ALLOW_UNNOTARISED=1 for a dry run."
fi
[ -z "$(git status --porcelain)" ] || fail "Uncommitted changes: commit first, so the release matches a commit."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)"
grep -q "^## $VERSION" CHANGELOG.md || fail "CHANGELOG.md has no entry for $VERSION."

swift test >/tmp/token-heist-tests.$$ 2>&1 || { tail -20 /tmp/token-heist-tests.$$; rm -f /tmp/token-heist-tests.$$; fail "Tests fail."; }
rm -f /tmp/token-heist-tests.$$
ok "Tests pass"

UNIVERSAL=1 SKIP_INSTALL=1 ./scripts/release.sh
APP="build/Token Heist.app"

for binary in Sundown sundown-hook; do
    archs="$(lipo -archs "$APP/Contents/MacOS/$binary")"
    [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || fail "$binary is not universal ($archs)."
done
ok "Universal: Apple silicon and Intel"

codesign --verify --deep --strict "$APP" || fail "Signature does not verify."
# Read into a variable first: with pipefail, grep -q closing the pipe early would look like a failure.
SIGNATURE="$(codesign -d --verbose=4 "$APP" 2>&1)"
grep -q "flags=.*runtime" <<<"$SIGNATURE" || fail "Hardened runtime is off."
grep -q "^Timestamp=" <<<"$SIGNATURE" || fail "No secure timestamp."
ok "Signed with hardened runtime and a timestamp"

PATHS="$(strings "$APP/Contents/MacOS/Sundown" "$APP/Contents/MacOS/sundown-hook" | grep -c "/Users/" || true)"
[ "$PATHS" = "0" ] || fail "The build contains $PATHS home folder path(s)."
ok "No home folder paths in the build"

if [ -n "${NOTARY_PROFILE:-}" ]; then
    spctl --assess --type execute "$APP" || fail "Gatekeeper rejects the app even after notarising."
    xcrun stapler validate "$APP" >/dev/null || fail "The notarisation ticket is not stapled."
    ok "Notarised: Gatekeeper accepts it"
else
    echo "… Not notarised (dry run): other Macs will refuse to open this build."
fi

OUT="dist/TokenHeist-$VERSION.dmg"
cp dist/TokenHeist.dmg "$OUT"
echo
echo "Token Heist $VERSION (build $BUILD)"
echo "  $OUT"
echo "  sha256 $(shasum -a 256 "$OUT" | cut -d' ' -f1)"
echo
echo "To publish it on GitHub once the repository is pushed:"
echo "  git tag v$VERSION && git push origin v$VERSION"
echo "  gh release create v$VERSION \"$OUT\" --title \"Token Heist $VERSION\" --notes-file <(sed -n \"/^## $VERSION/,/^## /p\" CHANGELOG.md | sed '\$d')"
