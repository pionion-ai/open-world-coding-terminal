#!/bin/bash
# Commits the staged changes as you, with the whole flamingo crew credited as
# co-authors (see CREW.md).
#
#   scripts/crew-commit.sh "Add the thing"            Flo listed first
#   scripts/crew-commit.sh "Add the thing" sprint     Sprint listed first
#
# You are the author and the committer, under the name and address in git's
# configuration. Further trailers, such as an assistant's Co-Authored-By line,
# can be passed as extra arguments after the crew member.
set -euo pipefail
cd "$(dirname "$0")/.."

MESSAGE="${1:?usage: scripts/crew-commit.sh \"message\" [crew member] [extra trailer...]}"
LEAD="${2:-flo}"
CREW=("flo:Flo the Flamingo" "goldie:Goldie" "bucket:Bucket" "pouch:Pouch" "lady:Lady Tayelet" "sprint:Sprint" "byte:Byte" "wrench:Wrench")

EMAIL="$(git config user.email || true)"
[ -n "$EMAIL" ] || { echo "git has no user.email set for this repository" >&2; exit 1; }
case "$EMAIL" in
    *@users.noreply.github.com) ;;
    *) echo "warning: committing as $EMAIL, which will be public once pushed" >&2 ;;
esac

FIRST=""
REST=""
for member in "${CREW[@]}"; do
    id="${member%%:*}"; name="${member#*:}"
    line="Co-authored-by: $name <$id@sundown.invalid>"$'\n'
    if [ "$id" = "$LEAD" ]; then FIRST="$line"; else REST+="$line"; fi
done
[ -n "$FIRST" ] || { echo "unknown crew member: $LEAD" >&2; exit 1; }

TRAILERS="$FIRST$REST"
for extra in "${@:3}"; do TRAILERS+="$extra"$'\n'; done

git commit -m "$MESSAGE" -m "${TRAILERS%$'\n'}"
