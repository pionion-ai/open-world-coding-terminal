#!/bin/bash
# Builds the app (codename Sundown) and assembles "build/Token Heist.app".
set -euo pipefail
cd "$(dirname "$0")/.."

# UNIVERSAL=1 builds for Apple silicon and Intel together (slower; used for publishing).
ARCHS=()
if [ -n "${UNIVERSAL:-}" ]; then ARCHS=(--arch arm64 --arch x86_64); fi
# Source paths are rewritten so the build never carries this Mac's home folder name.
FLAGS=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} "${FLAGS[@]}"
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} "${FLAGS[@]}" --show-bin-path)"
FINAL="build/Token Heist.app"
# Assemble next to the final place, then swap it in with one rename, so a copy of
# Sundown that is running never sees a half-built bundle.
APP="build/.Sundown.staging.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Sundown" "$BIN/sundown-hook" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Icon: drawn by the app itself, then scaled into an .icns.
ICONSET="$(mktemp -d)/Sundown.iconset"
mkdir -p "$ICONSET"
"$BIN/Sundown" --icon "$ICONSET/base.png"
for size in 16 32 128 256 512; do
    sips -z $size $size "$ICONSET/base.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z $double $double "$ICONSET/base.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
rm "$ICONSET/base.png"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Sundown.icns"

# Artwork: scaled-down JPEG copies of the generated illustrations the app uses.
# Missing files are skipped; the app falls back to its code-drawn art.
ART="build/art"
mkdir -p "$ART" "$APP/Contents/Resources/Art"
art() {
    if [ -f "$1" ]; then
        sips -s format jpeg -s formatOptions 82 -Z 2200 "$1" --out "$ART/$2.jpg" >/dev/null
        cp "$ART/$2.jpg" "$APP/Contents/Resources/Art/"
    fi
}
art Art/style/style-key.png tayelet
art Art/assets/intro-card.png hero
art Art/assets/splash-crew.png crew
art Art/assets/splash-locals.png locals
art Art/assets/splash-athlete.png athlete
for class in getaway crew recon heavy hustle keys yours tricks; do
    art "Art/assets/stash-$class.png" "stash-$class"
done

codesign --force --sign - "$APP/Contents/MacOS/sundown-hook"
codesign --force --sign - "$APP"

OLD="build/.Sundown.old.app"
rm -rf "$OLD"
if [ -e "$FINAL" ]; then mv "$FINAL" "$OLD"; fi
mv "$APP" "$FINAL"
rm -rf "$OLD"
echo "Built $FINAL"
