#!/usr/bin/env python3
"""Cuts the full demo recording down to a short clip: scripts/demo/cut.py in.mp4 out.mp4

Each segment is (start, end, speed) in seconds of the full take. Gaps between segments are dropped.
The times match scripts/demo/reel.json as recorded; change the reel and these need measuring again.
"""
import subprocess
import sys

SEGMENTS = [
    (0.3, 2.9, 1.3),     # start screen, pick the folder
    (2.9, 5.4, 2.0),     # loadout
    (7.1, 7.7, 1.0),     # session opens
    (7.7, 10.2, 1.5),    # the prompt is typed
    (10.2, 15.0, 1.6),   # coding; the Intel sidebar opens
    (15.0, 21.5, 1.4),   # the phone: accept, read, hang up
    (21.5, 24.6, 3.0),   # the job finishes
    (24.6, 28.3, 1.2),   # command wheel, pick a model
    (28.3, 31.3, 1.3),   # weapon acquired
    (34.7, 40.3, 1.6),   # the Stash: search, fire
    (40.3, 43.3, 1.3),   # weapon acquired
    (46.9, 48.3, 1.0),   # /exit
    (48.3, 52.1, 1.0),   # game over
]
source, out = sys.argv[1], sys.argv[2]
parts = []
for i, (start, end, speed) in enumerate(SEGMENTS):
    parts.append(f"[0:v]trim={start}:{end},setpts=(PTS-STARTPTS)/{speed}[s{i}]")
joined = "".join(f"[s{i}]" for i in range(len(SEGMENTS)))
graph = ";".join(parts) + f";{joined}concat=n={len(SEGMENTS)}:v=1:a=0,fps=30,scale=1280:-2:flags=lanczos[v]"
subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", source, "-filter_complex", graph, "-map", "[v]", "-an",
                "-c:v", "libx264", "-preset", "slow", "-crf", "24", "-pix_fmt", "yuv420p", "-movflags", "+faststart", out],
               check=True)
print(out, round(sum((e - s) / v for s, e, v in SEGMENTS), 1), "s")
