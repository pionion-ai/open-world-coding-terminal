#!/bin/bash
# Records a demo of Token Heist: the app plays a script on itself (see Sources/Sundown/DemoReel.swift)
# against a stand-in for Claude Code, in a throwaway home folder, while the screen is recorded.
#
#   scripts/demo/record.sh [reel.json] [out.mp4]
#
# Nothing real is used: no Claude Code, no account, none of your settings, recents or Stash progress.
# Leave the Mac alone while it runs. Needs ffmpeg and permission to record the screen.
# KEEP_RAW=1 keeps the uncropped recording (it shows the whole screen for a moment before the app covers it).
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"
REEL="${1:-scripts/demo/reel.json}"
OUT="${2:-dist/demo.mp4}"
APP="$ROOT/build/Token Heist.app"
WORK="/tmp/token-heist-demo"
[ -d "$APP" ] || { echo "Build the app first: scripts/bundle.sh" >&2; exit 1; }

rm -rf "$WORK"
mkdir -p "$WORK/home/Projects/my-app" "$WORK/home/Projects/website" "$(dirname "$OUT")"
sed "s|~|$WORK/home|g" "$REEL" > "$WORK/reel.json"
LENGTH=$(python3 -c "
import json,sys
total=0.2
for s in json.load(open(sys.argv[1]))['steps']:
    total += s.get('then',0) + s.get('wait',0) + (s.get('over',0.55) if 'move' in s else 0) + (0.16 if 'click' in s else 0) + len(s.get('type',''))*s.get('per',0.05)
print(round(total,2))" "$WORK/reel.json")

screencapture -v -x -V "$(python3 -c "print(int($LENGTH)+6)")" "$WORK/raw.mov" &
RECORDER=$!
sleep 1.5
open -n -W --env "CFFIXED_USER_HOME=$WORK/home" --env "DEMO_HOME=$WORK/home" \
    --env "SUNDOWN_CLAUDE=$ROOT/scripts/demo/claude-stand-in" --env "SUNDOWN_DEMO=$WORK/reel.json" \
    --stdout "$WORK/app.log" --stderr "$WORK/app.err" "$APP"
wait $RECORDER || true

read -r _ X Y W H < <(grep demo-stage "$WORK/app.log")
SCALE=$(python3 -c "
import subprocess,sys
w=subprocess.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=width','-of','csv=p=0',sys.argv[1]]).decode().strip()
print(int(w)/float(sys.argv[2]))" "$WORK/raw.mov" "$(python3 -c "import AppKit;print(AppKit.NSScreen.mainScreen().frame().size.width)" 2>/dev/null || echo 1680)")
crop() { python3 -c "import sys;print(int(round(float(sys.argv[1])*float(sys.argv[2])/2))*2)" "$1" "$SCALE"; }
# START is where the app appears in the recording; the clip ends just before the app quits.
ffmpeg -v error -y -ss "${START:-2.6}" -t "$(python3 -c "print($LENGTH - ${TAIL:-0.5})")" -i "$WORK/raw.mov" \
    -vf "crop=$(crop "$W"):$(crop "$H"):$(crop "$X"):$(crop "$Y"),scale=1920:-2:flags=lanczos" \
    -an -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -movflags +faststart "$OUT"
[ -n "${KEEP_RAW:-}" ] || rm -f "$WORK/raw.mov"
echo "$OUT"
