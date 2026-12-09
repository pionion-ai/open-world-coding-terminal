#!/bin/bash
# Proves that the privacy guard (scripts/privacy-check.py and scripts/hooks)
# refuses what it should and lets ordinary work through. It works in a
# throwaway repository with made-up people; nothing here is real.
#
#   scripts/privacy-check-test.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

passed=0
failed=0
ok() { passed=$((passed + 1)); echo "  ok    $1"; }
bad() { failed=$((failed + 1)); echo "  FAIL  $1"; }
refused() { local name="$1"; shift; if "$@" >"$WORK/out" 2>&1; then bad "$name: was let through"; else ok "$name"; fi; }
allowed() { local name="$1"; shift; if "$@" >"$WORK/out" 2>&1; then ok "$name"; else bad "$name: was refused"; sed 's/^/        /' "$WORK/out"; fi; }

repo="$WORK/repo"
mkdir -p "$repo/scripts"
cd "$repo" || exit 1
git init -q -b main
cp "$ROOT/scripts/privacy-check.py" scripts/
cp -R "$ROOT/scripts/hooks" scripts/
git config core.hooksPath scripts/hooks
git config user.name "Jane Roe"
git config user.email "1+janeroe@users.noreply.github.com"

# Stages one file with the given text and tries to commit it.
commit_file() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" >"$1"; git add -f "$1"; git commit -q -m "Add a file"; }
undo() { git reset -q --hard; git clean -q -fd; }

echo "On commit:"
git add scripts
allowed "ordinary work is committed" git commit -q -m "Add the guard"

allowed "harmless look-alikes are committed" commit_file notes.md 'Write to you@example.com or flo@sundown.invalid; icons are icon@2x.png.
The tool lives in /Users/someone/bin. <meta name="twitter:card">. See https://x.y and linux.com/kernel.
Go and see your family.'

refused "a personal address as the author" git -c user.email=jane.roe@gmail.com commit -q --allow-empty -m "Empty"
refused "an e-mail address in a file" commit_file a.md "Ask jane.roe@gmail.com about it."; undo
refused "a home folder path" commit_file a.md "It is in /Users/janeroe/Projects/app."; undo
refused "a link to a social network" commit_file a.md "Follow https://x.com/janeroe for news."; undo
refused "another social network" commit_file a.md "See linkedin.com/in/janeroe."; undo
refused "talk of family" commit_file a.md "Thanks to our kids, who drew the first icon."; undo
# Two Cyrillic words, spelt as bytes so that this file holds none.
cyrillic="$(printf '\320\277\321\200\320\270\320\262\320\265\321\202 \320\274\320\270\321\200')"
refused "text in Cyrillic" commit_file a.md "$cyrillic"; undo
refused "a note about the owner" commit_file a.md "The owner found the first version too busy."; undo
refused "a design note outside the private notes" commit_file docs/superpowers/specs/idea.md "A harmless line."; undo
refused "a file from the private notes" commit_file notes/PROJECT.md "A harmless line."; undo
refused "a file among the launch posts" commit_file site/social/POST.md "A harmless line."; undo
refused "an art draft" commit_file Art/assets/earlier/splash-big.png "not really a picture"; undo
refused "an earlier key image" commit_file Art/style/style-key-first.png "not really a picture"; undo
allowed "the final key image is committed" commit_file Art/style/style-key.png "not really a picture"
refused "a local environment file" commit_file .env "KEY=value"; undo
refused "a personal photo" commit_file site/avatar-me.jpg "not really a picture"; undo
refused "an e-mail address in the commit message" git commit -q --allow-empty -m "Thanks to jane.roe@gmail.com"

echo "roe-private-handle" >.git/info/private-patterns
refused "a private pattern" commit_file a.md "Find me as Roe-Private-Handle."; undo
refused "a private pattern in a file's name" commit_file roe-private-handle.txt "Nothing here."; undo

echo "On push:"
git init -q --bare "$WORK/remote.git"
git remote add origin "$WORK/remote.git"
allowed "clean commits are pushed" git push -q origin main

printf '%s\n' "Ask jane.roe@gmail.com about it." >a.md
git add a.md
git commit -q --no-verify -m "Slip past the commit hooks"
refused "a commit made around the commit hooks" git push -q origin main
git reset -q --hard origin/main

git -c user.email=jane.roe@gmail.com commit -q --no-verify --allow-empty -m "Slip a personal address past"
refused "a commit with a personal address as its author" git push -q origin main
refused "the same commit, found by a check of the whole history" python3 scripts/privacy-check.py --all
git reset -q --hard origin/main

allowed "the whole clean history passes" python3 scripts/privacy-check.py --all
[ "$(git -C "$WORK/remote.git" rev-list --count main)" = "$(git rev-list --count main)" ] \
    && ok "nothing refused ever reached the remote" || bad "the remote holds commits it should not"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
