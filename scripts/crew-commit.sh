#!/bin/bash
# Commits the staged changes credited to the whole flamingo crew (see CREW.md).
#
#   scripts/crew-commit.sh "Add the thing"            authored by Flo
#   scripts/crew-commit.sh "Add the thing" sprint     authored by Sprint
#
# The named member is the author; the rest are added as co-authors. You remain
# the committer, so the history still shows who really made the commit.
set -euo pipefail
cd "$(dirname "$0")/.."

MESSAGE="${1:?usage: scripts/crew-commit.sh \"message\" [author]}"
LEAD="${2:-flo}"
CREW=("flo:Flo the Flamingo" "goldie:Goldie" "bucket:Bucket" "pouch:Pouch" "lady:Lady Tayelet" "sprint:Sprint" "byte:Byte" "wrench:Wrench")

AUTHOR=""
TRAILERS=""
for member in "${CREW[@]}"; do
    id="${member%%:*}"; name="${member#*:}"
    if [ "$id" = "$LEAD" ]; then
        AUTHOR="$name <$id@sundown.invalid>"
    else
        TRAILERS+="Co-authored-by: $name <$id@sundown.invalid>"$'\n'
    fi
done
[ -n "$AUTHOR" ] || { echo "unknown crew member: $LEAD" >&2; exit 1; }

git commit --author="$AUTHOR" -m "$MESSAGE" -m "${TRAILERS%$'\n'}"
