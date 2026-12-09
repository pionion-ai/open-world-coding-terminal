# Token Heist (codename Sundown)

A macOS terminal for Claude Code with a game-style HUD. Read
`notes/PROJECT.md` first: it holds the architecture, verified facts about
Claude Code's hooks, past bugs and their causes, known gaps and open decisions.

Rules for working here:

- Finish every app change with `scripts/release.sh`. It signs with the
  Developer ID certificate and installs to `/Applications`; then tell the
  user to quit and reopen the app.
- `swift test` must pass. Logic belongs in `SundownCore` with a test.
- Check looks with `swift run Sundown --snapshot <dir>` (set
  `SUNDOWN_ART=build/art`). Screen capture is not available, so say plainly
  what was not seen on screen.
- Never read or write the user's Claude settings files; hooks go through the
  app-owned `--settings` file.
- Keep the art original: no game logos, lettering, characters or artwork.
  Style rules are in `Art/STYLE.md`.
- Commits credit the flamingo crew: `scripts/crew-commit.sh "message"`
  (see `CREW.md`).
- User-facing name is "Token Heist"; "Sundown" stays in code only.
- `notes/` is a separate private repository (`pionion-ai/sundown-notes`)
  checked out inside this folder and ignored here. The handbook, design
  notes, plans and reviews are written there (`notes/superpowers/specs/`,
  not `docs/superpowers/`) and committed there; nothing in this repository
  quotes them.
- Nothing personal goes into the repository, a commit message or a
  screenshot: no personal e-mail address, real name, home folder path,
  family, social accounts, launch posts, or notes on who asked for what. `scripts/privacy-check.py` checks
  every commit and push through the hooks in `scripts/hooks`
  (`git config core.hooksPath scripts/hooks` in a new clone). Never use
  `--no-verify`; if a rule is wrong, change the rule and say so.
