# Sundown art direction

Status: style locked by two key images in `Art/style/`. Nothing here is
wired into the app yet; the app still draws its art in code.

## The look in one line

A 1980s coastal crime-drama poster set on the Tel Aviv Tayelet: black ink
outlines, flat cel-shaded colour, hard-edged shadows, a huge striped sun
setting into the Mediterranean, white Bauhaus balconies and neon.

## Key images (the source of truth)

| File | What it fixes |
|---|---|
| `style/style-key.png` | The world: the Tel Aviv promenade at sunset |
| `style/mascot-sheet.png` | The flamingo's design and its ten poses |

Every later asset is generated with these attached as references. That,
not the wording of a prompt, is what keeps the set consistent.

Drafts are not kept in the repository: the first key image
(`style/style-key-boulevard.png`), two earlier attempts at the promenade,
and the earlier versions of the splash pictures (`assets/earlier/`). Two
prompts in `Art/prompts.json` still name a draft as a reference (`style-key`
and `splash-locals`), so those two cannot be regenerated from a fresh clone.

## Rules

**Line and colour**
- Black ink outlines of varying weight on everything; thicker on silhouettes.
- Flat fills with one hard-edged shadow tone. Halftone dots in shadows only.
- No photorealism, no 3D-render look, no soft airbrush gradients.

**Palette** (same values as the app's `Theme.swift`)

| Role | Hex |
|---|---|
| Night indigo (backgrounds) | `#140B2E` |
| Hot pink | `#FF3EA5` |
| Teal | `#19E3D1` |
| Sunset orange | `#FF8A3C` |
| Violet | `#9B6BFF` |
| Sun yellow | `#FFD23F` |
| Warm cream | `#FFF1E0` |

**The world: Tel Aviv Tayelet**

Drawn from two Wikimedia Commons photographs (see `reference/SOURCES.md`), so
the place is recognisable:
- The hotel strip, in its real order: the long low hotel with a rainbow-panelled
  facade, the tall tower behind it, the slim cylindrical tower with a round
  crown, the white hotel with arched windows and a stepped top, the
  wedge-shaped terraced tower. No Bauhaus houses: those are inland.
- Promenade paving in large two-tone swirls, white globe lamp posts, the low
  wall above the sand.
- Wooden shade pavilions and a small square lifeguard hut on the beach;
  paddle-ball players as tiny silhouettes.
- Jaffa low on its hill across the bay, with its tower in silhouette.
- The sun sets into the sea on the right (west), which is true to the place.
- A beach-cruiser bicycle and an electric scooter stand in for cars.
- No hotel names or other lettering on buildings.

**The flamingo**
- Bright pink body, darker pink wing, long S-curved neck.
- Cream beak with a black tip; black wayfarer sunglasses with a teal glint.
- Coral-orange legs. Cool and slightly smug, never cute-baby.
- Chicks are small, round, no sunglasses.

**Readability comes first**
- Art behind terminal text is dimmed to roughly 15% strength and keeps its
  detail at the bottom and edges (`backdrop-terminal` is drawn for this).
- All lettering, numbers and live data stay drawn by the app. Image models
  cannot be trusted with text, so every prompt says "no text".

**Originality**
- No game logos, lettering, characters, maps or vehicles, and no real
  brands or people. Prompts describe the style in plain words and never
  name a game.

## Asset list

Prompts live in `Art/prompts.json`. Generate with
`scripts/generate-art.sh <name> …`; `--list` shows what exists.

| Asset | Replaces in the app | Status |
|---|---|---|
| `style-key` | reference only | done |
| `mascot-sheet` | reference only | done |
| `ui-concept` | layout sketch, reference only | not kept in the repository |
| `backdrop-terminal` | the dusk scene behind the terminal | to generate |
| `intro-card` | launch splash, slide 2 | done |
| `splash-locals` | launch splash: three flamingos down on one knee before an elegant flamingo, asking "Where are you from?" (the one asset with lettering) | done |
| `splash-athlete` | launch splash: the athletic flamingo running by the beach | done |
| `splash-crew` | launch splash: the scooter crew | done |
| `game-over` | Game Over background | to generate |
| `wipeout` | Wipeout card art | to generate |
| `phone-frame` | the incoming-call phone | to generate |
| `crew-chicks` | helper-agent chicks in Crew and on the phone | to generate |
| `map-blocks` | the towers on the map | to generate |
| `radio-dial` | the radio dial | to generate |
| `loadout-crew` | a character per model in the Loadout menu | to generate |
| `app-icon` | the app icon | to generate |

## Known issues to handle when producing final assets

- `mascot-sheet.png` has a faint copy of the first key image in its centre, leaked
  from the reference image. It is fine as a reference, not as a sprite source.
- Sheets are for consistency only. Each in-app sprite should be generated as
  its own image on the flat indigo background, then have the background
  removed, so edges are clean.
- The mascot is animated in code today (legs, bobbing, surfing). Generated
  art gives better drawings but fewer frames: plan on 2 to 4 frames per pose,
  or keep code animation for motion and use generated art for the big moments.
- The concept shows a Windows-style title bar and placeholder icons; treat it
  as a mood and layout guide, not a specification.

## How the app will use them (next step, not done)

Images go in `Resources/Art/`, are copied into the app bundle by
`scripts/bundle.sh`, and each view falls back to its code-drawn version when
an image is missing, so the app keeps working while art is filled in.

## Interface style

Set on 2026-11-26. A first restyle looked too much like Claude Code's own panels, and paper
slips on every screen were too much. The rule that came out of that:

**Dark neon is the base; paper is the accent.**

- **Base (most things):** dark cut plates with slanted ends (`Slip`) and a
  coloured outline. Selected means the pink-to-orange gradient bar, or a
  pink outline on a card. No rounded boxes, pills or hairline borders.
- **Paper (sparingly, at most one per screen):** cream with dark ink and a
  hard pink shadow, only for what the informant "hands you": today's
  weapon, a tip-off, and the yellow "Are you sure?" notice. Never for
  whole panels, lists or selection.
- **One loud button per screen:** the way forward (START, FIRE) is a pink
  cut plate with a hard yellow shadow. Other buttons are quiet dark plates.
- **Depth** is a hard offset shadow, not a glow, on plates and buttons.

**Type** (all ship with macOS; nothing is bundled)
- `Theme.poster`: Futura Condensed ExtraBold, for names and titles.
- `Theme.prose`: Avenir Next, for sentences. Italic for advice.
- `Theme.script`: Brush Script, for one hand-lettered accent per element.
- `Theme.mono`: only for real terminal text: commands, keys, paths, numbers.

**Writing:** sentence case; no tracked-out capital labels; no "A · B · C"
strings; buttons say what happens.

**Converted so far:** the Stash, tip-offs, today's weapon, the start
screen, the Loadout, the big bottom-strip buttons.
**Still in the first neon style (glows, monospace labels):** the title
strip, the job text, Intel sidebar, phone, command wheel, radio, Job Done,
Wipeout and Game Over cards.

## Splash pictures with laptops (2026-11-26)

The three splash pictures were redrawn from themselves with one change each
(`splash-*-laptop` in `Art/prompts.json`): the athlete runs with an open
laptop, a feather wedged in the lid so it cannot close; the lady in the sun
hat codes on a stickered laptop while being asked where she is from; the
boss and the chicks ride with laptops open. The versions without laptops
are drafts and are not kept in the repository.
