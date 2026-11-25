#!/bin/bash
# Copies the signed build into /Applications. Run automatically by release.sh;
# set SKIP_INSTALL=1 to build without installing.
#
# The new copy is staged beside the old one and swapped in with a rename, so a
# running copy is never left looking at a half-written bundle. A running copy
# keeps using the old code until it is quit and reopened.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Token Heist.app"
SOURCE="build/$NAME"
TARGET="/Applications/$NAME"
STAGING="/Applications/.$NAME.installing"
OLD="/Applications/.$NAME.old"

[ -d "$SOURCE" ] || { echo "Nothing to install: $SOURCE is missing." >&2; exit 1; }
# Only Developer ID builds are installed: macOS ties granted permissions (microphone,
# music control) to the signature, and an ad-hoc build would lose them.
# Captured first: piping straight into `grep -q` can fail under pipefail when grep exits early.
SIGNATURE="$(codesign -dvv "$SOURCE" 2>&1 || true)"
if [[ "$SIGNATURE" != *"Authority=Developer ID Application"* ]]; then
    echo "Not installing: $SOURCE is not signed with a Developer ID (run scripts/release.sh)." >&2
    exit 1
fi

rm -rf "$STAGING" "$OLD"
ditto "$SOURCE" "$STAGING"
if [ -e "$TARGET" ]; then mv "$TARGET" "$OLD"; fi
mv "$STAGING" "$TARGET"
rm -rf "$OLD"
codesign --verify --deep --strict "$TARGET"

if pgrep -f "$TARGET/Contents/MacOS/" >/dev/null; then
    echo "Installed $TARGET. It is running: quit and reopen it to get this version."
else
    echo "Installed $TARGET"
fi
