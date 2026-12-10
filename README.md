# Token Heist

**TLV Edition.** A Mac terminal made for one job: running Claude Code inside a
game-style HUD, set on the Tel Aviv Tayelet at sunset.

All artwork, characters and lettering are original. This project is not
affiliated with or endorsed by Anthropic, Spotify or Apple; "Claude" and
"Claude Code" are Anthropic's trademarks, and Spotify and Apple Music are
their owners'. In the source code the project goes by its codename,
Sundown.

**[Download for Mac](https://github.com/pionion-ai/token-heist/releases/latest)** · [Project page](https://pionion-ai.github.io/token-heist/) · [Privacy](PRIVACY.md)

[![Thirty seconds of a Token Heist session: a job runs, the HUD follows it, a weapon is acquired](docs/screenshots/demo.gif)](https://pionion-ai.github.io/token-heist/)

The same half minute plays in full quality on the [project page](https://pionion-ai.github.io/token-heist/).

| | |
|---|---|
| ![The Stash](docs/screenshots/stash.jpg) | ![The radio](docs/screenshots/radio.jpg) |
| ![Start screen](docs/screenshots/start.jpg) | ![A weapon acquired](docs/screenshots/celebration.jpg) |

## Install

1. Download `TokenHeist-<version>.dmg` from the
   [latest release](https://github.com/pionion-ai/token-heist/releases/latest), open it and drag Token Heist to Applications.
2. Open it, click a folder (or choose one), set the Loadout and press Start.

**You need:** macOS 14 or later, on Apple silicon or Intel, and
[Claude Code](https://claude.com/claude-code) installed and signed in. Without
Claude Code the app still opens, as a plain terminal.

**macOS will ask you three things, each the first time it matters:**
- *Files in Desktop, Documents or Downloads:* when a session runs in one of them.
- *Microphone:* when you first use Claude Code's voice mode (hold Space).
- *Control Spotify or Music:* when you first open the radio.

Decline any of them and the rest of the app keeps working. What the app does
and does not do with your data is in [PRIVACY.md](PRIVACY.md).

There is no automatic update: new versions appear on the
[releases page](https://github.com/pionion-ai/token-heist/releases). Releases and the project page are kept in their own
repository, [pionion-ai/token-heist](https://github.com/pionion-ai/token-heist).

## Build it yourself

```sh
./scripts/bundle.sh          # builds build/Token Heist.app
open "build/Token Heist.app"
```

Needs Xcode's Swift toolchain. Drop a folder on the dock icon, or
`open -a "Token Heist" ~/some/folder`, to skip the folder chooser.

`scripts/release.sh` makes the Developer ID-signed build and disk image and
copies the app into `/Applications` (`SKIP_INSTALL=1` to skip that). A copy
that is running keeps the old version until you quit and reopen it.

On the start screen, the small ✕ on a folder row removes it from the recent
list; the folder itself is not touched.

## What the HUD shows

| Element | Meaning |
|---|---|
| Heat (five diamonds) | Claude's context window in use, one per 20%. The fifth pulses. |
| Cost | Claude Code's own estimate of the session cost. |
| Radar | Sweeps while Claude works. Blips are tool calls: teal read, pink edit, orange shell, cream web, violet helper agent, yellow other. They fade over 20 seconds. |
| NOW ▸ | What Claude is doing. `NO SIGNAL` means no events have arrived (plain shell, or hooks not loaded). |
| Flamingo | the app's mascot acts out what Claude is doing: dozing (no signal), standing by, thinking, reading, pecking at an edit, running (shell), surfing (web), leading chicks (helper agents), jumping with a "!" (your move) and celebrating (job done). |
| 5H / WEEK dials | Your usage limits, as Claude Code reports them: share used, with the reset time in the tooltip. They turn red and throb from 90%. Shown only when Claude sends limit figures (subscription accounts, after the first reply). |
| JOB DONE | Shown when Claude finishes a turn that ran 30 seconds or longer: time, tool calls, cost of the turn. Gone after 3 seconds or on any key. Quick turns finish quietly. |
| Pink title strip | Claude is waiting on you. If Token Heist is in the background the dock icon bounces and a notification is posted. |

## Loadout menu

Picking a folder opens the Loadout: choose model, effort, permission mode and
which conversation to use, then Start. Use ↑↓ to select, ←→ to change, Return
to start, Esc to go back; the mouse works too. The command that will run is
shown at the bottom. "Default" passes no flag, so your own Claude settings
decide. Each folder remembers its last loadout; ⌥-click a folder (or drop one
on the dock icon) to start with it straight away.

⌘P opens the same menu over a running session as a pause menu. Changing a
value there only takes effect through "Restart with this loadout", which ends
Claude and continues the same conversation, or "New session". After Claude
exits, Run Again opens the menu too.

The permission modes that switch checks off (`bypassPermissions`, `dontAsk`)
are deliberately not on the menu.

## Command wheel

⌘K opens a radial menu of Claude Code commands over the session: Model,
Effort, Mode (cycles the permission mode), Compact, Clear, Resume, Context,
and Mine (your own commands, found by name in `.claude/commands` and
`.claude/skills` in the project and your home folder). Turn with the arrow
keys or the mouse, pick with Return or a click, Esc goes back a ring and
then closes.

A pick types the slash command into Claude Code and presses Return, as if
you had typed it. Things to know:

- In the Mine ring, a panel beside the wheel shows what the selected command
  says it does, read from the `description` in the header of its file.
- If Claude is mid-turn the pick is queued, shown at the bottom right, and
  typed when the turn ends. Click the queued label to cancel it.
- Clear asks for confirmation first.
- `/model` also saves the choice as your default for new sessions; that is
  how Claude Code's own command behaves.
- The wheel types into whatever is already in Claude's input box, so use it
  with an empty prompt.
- The slices are listed in `Sources/SundownCore/CommandWheel.swift`; edit
  that file if a Claude Code update renames a command.

## Intel sidebar, phone, wipeout and game over

⌘I (or the INTEL button) shows a panel to the right of the terminal:

- **Mission:** your latest prompt, with Claude's to-do list as objectives.
  When Claude keeps no to-do list it shows Claude's latest moves instead.
- **Crew:** each helper agent Claude starts, as a chick that trots while the
  helper is out and stands still once it is back. Hover for its report.
- **Map:** a tower per top-level folder Claude has touched. Taller is busier,
  pink means edited, teal means read, lit windows are recent files, and the
  pin marks where Claude is now.

The sidebar hides itself when the window is narrower than 900 points.

When a helper reports back, a phone rings at the bottom right showing who is
calling. Accept opens the helper's report on the phone, where you can scroll
and select it; Decline or Hang up puts the phone away. There is only ever one phone. Calls that arrive while it is busy wait in a
queue (the phone shows "+2 waiting") and ring in turn when you decline, hang
up, or let a call ring out after 10 seconds. The ⌄ button hides the phone as
a small "3 calls" tab; calls keep queuing behind it and never ring out while
hidden; click the tab to bring the phone back. View ▸ Phone Calls From
Helpers turns the phone off entirely. Reports always stay in the Crew list's
tooltips. A turn that dies on an error (rate limit, sign-in,
server trouble) shows a WIPEOUT card; a single failed command only makes the
flamingo stumble. When the session ends (`/exit`, Ctrl-D) you get a GAME OVER
card with the session's totals; if Claude Code crashes you get WIPEOUT.

Known gap: pressing Esc to interrupt Claude sends no event, so the strip can
keep saying THINKING until your next prompt.

## Text

Text is SF Mono Medium 14 by default (View ▸ Font… to change). **View ▸ Smooth Text**
(on by default) cross-fades new output in rather than snapping it.
**View ▸ GPU Text Rendering** (off by default) draws text on the GPU with
weight-corrected blending; try it if text looks thin or ragged.

Claude Code draws a grid of fixed-width characters, so Token Heist cannot use a
proportional font or animate individual letters.

## Voice mode

Claude Code's voice dictation (hold Space) works here. The first time, macOS
asks whether Token Heist may use the microphone; if you declined, turn
it on in System Settings ▸ Privacy & Security ▸ Microphone.

## Radio

⌘R (or the ♪ button in the bottom strip) opens the radio dial. It controls
Spotify or Apple Music on this Mac through AppleScript: play/pause, next,
previous, what is playing, and a dial of stations. There is no account
link, API key or network access; the music app must be installed.

- The station ring turns under a fixed needle like a tuner, a record spins in
  the middle while music plays, and tuning in throws a burst of static. The
  dancing spectrum is decoration: Token Heist cannot hear the music.
- **Now-playing line:** ⌘⇧R (or "Show top line" in the dial) pins a line under
  the title strip with an on-air light, the station, the scrolling track and
  play, next and previous buttons. It appears by itself the first time you
  tune in; ✕ hides it.
- **Spotify stations** are links you save: in Spotify use Share ▸ Copy link
  on a playlist, album or artist, then press "+ Add copied link" and name it.
  Up to 10, stored in `~/Library/Application Support/Sundown/stations.json`.
- **Apple Music stations** are your first 10 playlists.
- The first use makes macOS ask whether Token Heist may control the music app.
  If you decline, the dial and the now-playing line show a button that
  opens System Settings ▸ Privacy & Security ▸ Automation directly.
- Nothing is asked of either app until you open the radio for the first time.

The bottom strip has COMMANDS and LOADOUT buttons that open the wheel and the
Loadout menu; clicking the flamingo opens the wheel too.

**Song scoreboard.** While a song plays, the radio credits it with what gets
done: lines written, money spent, tokens, tool calls and time played. Beside
the dial, "On this track" shows the current song's totals and "The charts"
ranks the songs most code was written to. It counts only while the radio is
running and a song is playing, and is stored in
`~/Library/Application Support/Sundown/soundtrack.json`.

**Scratch.** Drag the record round: the music pauses, the app plays its own
scratch noise, and on release the track jumps (six seconds per turn,
clockwise forward). The app never touches the player's audio.

## The Stash, tip-offs and levels

**⌘J** opens the Stash: every Claude Code command and shortcut worth knowing,
as cards in classes (Getaway, Crew, Recon, Heavy, Hustle, Keys), plus your own
commands. Type to search by what you want ("undo" finds rewind). Return or
the FIRE button types the command into Claude.

- Nothing is locked. Six rare cards start face down; Return turns them over.
- Commands with a lasting effect (`/clear`, `/compact`, cloud jobs) ask first.
- The app never types into a prompt that already has text: the pick waits,
  with a SEND NOW button if you want it anyway.
- **⌘D** pins up to eight weapons; **⌘1–⌘8** fire them, and they lead the
  wheel's Yours ring.
- **Tip-offs:** a slip appears in the bottom strip when a command would help
  right now (context nearly full, a long-running command, a pile of edits).
  **⌘⏎** uses it; ✕ dismisses it; right-click silences that tip for good.
- **Levels:** first uses, stars (1, 5 and 20 uses), levels and eleven
  achievements each play a short banner over the terminal.
- The Stash menu turns tip-offs off, goes quiet for an hour, switches to
  Plain style (no game layer) or resets progress, which is kept in
  `~/Library/Application Support/Sundown/stash.json`.

To know which commands you use, the app watches the keys sent to Claude's
prompt. That is held in memory only and never written anywhere.

## MCP servers

**⌘⇧S** (View ▸ MCP Servers) opens a panel of every MCP server Claude Code
knows in this folder, with its status: connected, needs sign-in, failed (with
Claude's reason) or waiting for approval. They are grouped as yours, from
plugins, and claude.ai connectors.

- **R** checks again. Claude Code tests each server, so it takes a few seconds.
- **A** adds a server from a form: a name, a command or an address, who it is
  for (this folder, all your projects, or shared with the project), and
  optional environment or header lines.
- **⌫** removes one of your own, after asking.
- **⏎** hands over to Claude's own `/mcp` in the session, which is where
  signing in and reconnecting happen.

Everything goes through Claude Code's own `claude mcp` command. The app
never opens Claude's settings files, and anything secret you type into the
form is stored by Claude Code, not by Token Heist.

## Tabs and plain shells

- **⌘T** opens another Claude session in the same folder as a tab of the
  current window, with the same loadout and a fresh conversation. Each tab
  has its own HUD, mission, crew, map and phone.
- **⌘⇧T** opens a plain login shell as a tab: no Claude, so tmux, vim, ssh
  and the like run as in any terminal. The HUD shows NO SIGNAL there.
- In the Loadout, set **Session** to **Plain shell** to start a window that
  way. If you start `claude` yourself inside a plain shell, the HUD stays
  silent, because the app's hooks are only added when it starts Claude.
- Window ▸ Move Tab to New Window, Merge All Windows and Show Tab Bar are the
  standard macOS tab commands.
- ⌘N still opens a separate window through the folder chooser.

## Shortcuts

| Keys | Action |
|---|---|
| ⌘N | New session (folder chooser) |
| ⌘K | Command wheel |
| ⌘I | Intel sidebar |
| ⌘R | Radio dial |
| ⌘⇧R | Show or hide the now-playing line |
| ⌘J | The Stash |
| ⌘1–⌘8 | Fire a pinned weapon |
| ⌘⏎ | Use the tip-off showing |
| ⌘⇧M | Trip: visuals for the wait; ends when Claude finishes or on any key |
| ⌘⇧S | MCP servers |
| ⌘P | Loadout / pause menu |
| ⌘⇧B | Compact or normal bottom strip |
| ⌘⇧U | Show or hide the HUD |
| ⌘+ / ⌘− | Bigger or smaller text |
| ⌘T | New tab (same folder and loadout) |
| ⌘⇧T | New plain-shell tab |
| View ▸ Play Intro at Launch | Turn the title card on or off |

## What Token Heist does to Claude Code

- It starts Claude through your login shell with
  `claude --settings ~/Library/Application Support/Sundown/claude-settings.json`.
  Your own Claude settings files are never read or changed.
- That file adds hooks that forward events to the window. Checked against
  Claude Code 2.1.332: these are added to your own hooks, which keep running.
- It sets a status line that feeds the HUD and prints the folder name. Inside
  Token Heist this replaces your own status line.
- Claude draws most of its interface in fixed colours. To make it follow the
  Token Heist palette, run `/theme` in Claude and pick "dark (ANSI colors)".
- Claude Code is looked for in `~/.local/bin`, `/opt/homebrew/bin`,
  `/usr/local/bin` and `~/.claude/local`, then wherever your login shell
  finds `claude`. If none works you get a plain shell.

## Artwork

The launch splash and the start screen use illustrations generated with
Gemini and kept in `Art/`. `Art/STYLE.md` is the style guide,
`Art/prompts.json` holds every prompt, and `scripts/generate-art.sh`
regenerates an asset. `scripts/bundle.sh` copies scaled JPEGs into the app.
If an image is missing the app falls back to its code-drawn art.

View ▸ Play Intro at Launch turns the splash off; any key skips it.

## Development

```sh
swift test                                   # event parsing, session state, launcher, socket, hook helper
swift run Sundown --snapshot /tmp/sundown    # render the HUD, intro and chooser to PNGs with sample data
```

Setting `SUNDOWN_DEBUG_CAPTURE=<folder>` makes the app save a picture of its
windows there on `SIGUSR1`. The terminal's background is drawn by a layer and
shows as transparent in those pictures.

`scripts/privacy-check.py` keeps personal details out of commits. Switch its
hooks on once in a new clone: `git config core.hooksPath scripts/hooks`.

## Licence

MIT, see `LICENSE`. It covers the code and the artwork made for this project.
The two reference photographs in `Art/reference/` keep their own
CC BY-SA 2.0 licences (see `Art/reference/SOURCES.md`), and the libraries the
app builds on keep theirs (see `THIRD-PARTY-NOTICES.md`).
