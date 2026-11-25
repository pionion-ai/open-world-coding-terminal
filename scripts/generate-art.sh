#!/bin/bash
# Generates Sundown's artwork with Gemini from Art/prompts.json.
#
#   scripts/generate-art.sh style-key mascot-sheet     generate the named assets
#   scripts/generate-art.sh --list                      list asset names
#
# Each asset's prompt is its own text plus the shared style block (and the
# mascot description where the asset features the flamingo). Assets that name
# reference images are generated with those attached, which is what keeps the
# set consistent: generate style-key first, then mascot-sheet, then the rest.
#
# Needs GEMINI_API_KEY (read from ./.env or ~/.env) and the gemini-image skill.
set -euo pipefail
cd "$(dirname "$0")/.."

GENERATOR="$HOME/.claude/skills/gemini-image/scripts/generate_image.py"
for env in .env "$HOME/.env"; do
    if [ -f "$env" ]; then set -a; . "$env"; set +a; fi
done

python3 - "$GENERATOR" "$@" <<'PY'
import json, os, subprocess, sys

generator, names = sys.argv[1], sys.argv[2:]
spec = json.load(open("Art/prompts.json"))
assets = {a["name"]: a for a in spec["assets"]}

if not names or names == ["--list"]:
    for a in spec["assets"]:
        done = "x" if os.path.exists(f"Art/{a['dir']}/{a['name']}.png") else " "
        print(f"[{done}] {a['name']:<18} {a['aspect']:<5} refs: {', '.join(a['refs']) or '-'}")
    sys.exit(0)

for name in names:
    if name not in assets:
        sys.exit(f"unknown asset '{name}' (try --list)")
    a = assets[name]
    missing = [r for r in a["refs"] if not os.path.exists(f"Art/{r}")]
    if missing:
        sys.exit(f"{name}: generate its reference image(s) first: {', '.join(missing)}")
    style = spec["style"]
    if a.get("allowText"):
        # This asset carries lettering on purpose; drop the blanket ban but keep the rest.
        style = style.replace("No text, no letters, no numbers, no logos,", "No logos,")
    prompt = a["prompt"] + " " + (spec["mascot"] + " " if a.get("mascot") else "") + style
    if a["refs"]:
        prompt = "Match the attached reference image(s) exactly in art style, line weight, palette and character design. " + prompt
    out = f"Art/{a['dir']}/{name}.png"
    command = ["python3", generator]
    for ref in a["refs"]:
        command += ["-f", f"Art/{ref}"]
    command += [prompt, "-o", out, "--aspect", a["aspect"], "--resolution", a["resolution"]]
    if a.get("pro"):
        command.append("--pro")
    print(f"generating {name} …", flush=True)
    subprocess.run(command, check=True)
PY
