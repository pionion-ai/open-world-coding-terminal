#!/usr/bin/env python3
"""Keeps personal things out of the repository.

It refuses a commit or a push that carries:

  * an author or committer address that is not a GitHub no-reply address
  * an e-mail address in a file or a commit message
  * a home folder path that names a real account (/Users/<name>)
  * a link to a social network
  * talk of somebody's family
  * a note about what the project's owner said, liked or asked for
  * text in Cyrillic or Hebrew (this project is written in English; text in
    another script here has so far only ever been a personal note or a post)
  * a file that belongs to the launch posts or to the private working notes
    (the handbook, design notes, plans and reviews), an art draft, a personal
    photo, a local environment file, a repository backup or a signing key

Each owner can add private patterns of their own (a real name, an address, a
handle) to `.git/info/private-patterns`, one regular expression per line.
That file lives inside `.git`, so it can never be committed.

    scripts/privacy-check.py --all             every commit on this branch
    scripts/privacy-check.py --staged          what is about to be committed
    scripts/privacy-check.py --message FILE    a commit message
    scripts/privacy-check.py --commits ARGS    commits picked as by `git rev-list ARGS`

The hooks in `scripts/hooks/` run it on every commit and push once
`git config core.hooksPath scripts/hooks` has been set. A rule that turns out
to be wrong for the project is changed here, in the open, not skipped.
"""
import os
import re
import subprocess
import sys

# Who may appear as the author or committer of a commit.
ALLOWED_IDENTITY = re.compile(r"(@users\.noreply\.github\.com|^noreply@github\.com)$", re.I)

EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
ALLOWED_EMAIL = re.compile(
    r"(@users\.noreply\.github\.com"
    r"|^noreply@(anthropic|github)\.com"
    r"|^git@github\.com"
    r"|@sundown\.invalid"
    r"|[@.]example\.(com|org|net)"
    r"|\.(example|invalid|test|localhost)"
    r"|\.(png|jpe?g|gif|svg|pdf|icns))$",  # name@2x.png is a file, not an address
    re.I,
)

HOME = re.compile(r"(?<![\w.$}-])/(?:Users|home)/([A-Za-z0-9._-]+)")
ALLOWED_HOME = {"someone", "me", "you", "name", "user", "username", "example", "shared", "runner"}

SOCIAL = re.compile(
    r"(?<![A-Za-z0-9.-])(?:www\.)?"
    r"(?:twitter\.com|x\.com|linkedin\.com|instagram\.com|facebook\.com|fb\.com"
    r"|threads\.net|tiktok\.com|t\.me|bsky\.app|vk\.com)/",
    re.I,
)

FAMILY = re.compile(
    r"\b(?:my|our)\s+(?:son|daughter|kids?|child(?:ren)?|wife|husband|family|mom|mum|dad)\b", re.I
)

# Cyrillic and Hebrew, written as code points so that this file holds neither.
# Working notes used to record who asked for what. The decision and its reason
# are worth keeping; who said it is not.
ABOUT_OWNER = re.compile(r"\bthe owner\b|\bfrom the user:", re.I)

OTHER_SCRIPT = re.compile("[%s-%s%s-%s]{2,}" % (chr(0x0400), chr(0x04FF), chr(0x0590), chr(0x05FF)))

FORBIDDEN_PATHS = [
    (re.compile(r"(^|/)notes(/|$)"), "part of the private working notes"),
    (re.compile(r"(^|/)docs/(superpowers|reviews)(/|$)"), "a design note, plan or review: those go in notes/"),
    (re.compile(r"(^|/)docs/(PROJECT|PUBLISHING)\.md$"), "the handbook: it lives in notes/"),
    (re.compile(r"(^|/)site/social(/|$)"), "launch posts and their attachments"),
    (re.compile(r"(^|/)Art/(assets/earlier(/|$)|style/style-key-[^/]+$)"), "an art draft: those stay on your own machine"),
    (re.compile(r"(^|/)\.env(\.|$)"), "a local environment file"),
    (re.compile(r"\.bundle$"), "a repository backup"),
    (re.compile(r"\.(p12|pfx|mobileprovision|keychain|keychain-db)$", re.I), "a signing key"),
    (
        re.compile(
            r"(^|/)[^/]*(avatar|selfie|headshot|profile-photo|linkedin)[^/]*\.(png|jpe?g|heic|gif|mp4|mov)$",
            re.I,
        ),
        "a personal photo or a picture of a personal account",
    ),
]

# The checker's own test has to contain the very things it looks for.
EXEMPT_PATHS = {"scripts/privacy-check-test.sh"}


def git(*args, check=True):
    result = subprocess.run(
        ("git", "-c", "core.quotepath=off") + args,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if check and result.returncode != 0:
        sys.exit("privacy check: git %s failed: %s" % (" ".join(args), result.stderr.decode(errors="replace").strip()))
    return result.stdout.decode("utf-8", errors="replace")


def private_patterns():
    """Private patterns, kept inside .git so they are never published."""
    path = os.path.join(git("rev-parse", "--git-common-dir").strip(), "info", "private-patterns")
    patterns = []
    if os.path.exists(path):
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if line and not line.startswith("#"):
                    patterns.append(re.compile(line, re.I))
    return patterns


def masked(text):
    """Enough of a find to locate it, without printing it whole into a log."""
    text = text.strip()
    return text[:3] + "…" if len(text) > 3 else "…"


class Check:
    def __init__(self):
        self.private = private_patterns()
        self.findings = []

    def report(self, where, rule, found=""):
        self.findings.append("  %s: %s%s" % (where, rule, " (%s)" % masked(found) if found else ""))

    def identity(self, where, role, email):
        if not ALLOWED_IDENTITY.search(email.strip()):
            self.report(where, "%s address is not a GitHub no-reply address" % role, email)

    def text(self, where, line):
        for match in EMAIL.finditer(line):
            if not ALLOWED_EMAIL.search(match.group(0)):
                self.report(where, "an e-mail address", match.group(0))
        for match in HOME.finditer(line):
            if match.group(1).lower() not in ALLOWED_HOME:
                self.report(where, "a home folder path that names an account", match.group(1))
        match = SOCIAL.search(line)
        if match:
            self.report(where, "a link to a social network", match.group(0))
        match = FAMILY.search(line)
        if match:
            self.report(where, "talk of somebody's family", match.group(0))
        match = ABOUT_OWNER.search(line)
        if match:
            self.report(where, "a note about the project's owner", match.group(0))
        match = OTHER_SCRIPT.search(line)
        if match:
            self.report(where, "text in Cyrillic or Hebrew", match.group(0))
        self.personal(where, line)

    def personal(self, where, line):
        for pattern in self.private:
            match = pattern.search(line)
            if match:
                self.report(where, "one of your private patterns", match.group(0))

    def path(self, where, path):
        for pattern, what in FORBIDDEN_PATHS:
            if pattern.search(path):
                self.report(where, "the file %s is %s" % (path, what))
        self.personal("%s, the name of %s" % (where, path), path)

    def diff(self, where, diff):
        """Checks the names of the files a diff touches and the lines it adds."""
        path = None
        line_number = 0
        for line in diff.split("\n"):
            if line.startswith("diff --git "):
                path = None
            elif line.startswith("+++ "):
                name = line[4:].strip()
                path = None if name == "/dev/null" else (name[2:] if name.startswith("b/") else name)
                if path:
                    self.path(where, path)
            elif line.startswith("Binary files ") or line.startswith("rename to ") or line.startswith("copy to "):
                if line.startswith("Binary files "):
                    name = line[len("Binary files "):].rsplit(" and ", 1)[-1]
                    name = name[: -len(" differ")] if name.endswith(" differ") else name
                else:
                    name = line.split(" to ", 1)[1]
                name = name.strip()
                if name != "/dev/null":
                    self.path(where, name[2:] if name.startswith("b/") else name)
            elif line.startswith("@@ "):
                match = re.match(r"@@ -\S+ \+(\d+)", line)
                line_number = int(match.group(1)) - 1 if match else 0
            elif line.startswith("+") and path:
                line_number += 1
                if path not in EXEMPT_PATHS:
                    self.text("%s, %s line %d" % (where, path, line_number), line[1:])

    def message(self, where, message):
        for line in message.split("\n"):
            if not line.startswith("#"):
                self.text(where, line)

    def commit(self, sha):
        where = "commit " + sha[:9]
        fields = git("show", "-s", "--format=%ae%x00%ce%x00%B", sha).split("\x00", 2)
        self.identity(where, "the author's", fields[0])
        self.identity(where, "the committer's", fields[1])
        self.message(where + ", its message", fields[2])
        self.diff(where, git("show", "--format=", "--diff-merges=first-parent", "-U0", "--no-color", "--no-ext-diff", sha))

    def staged(self):
        ident = re.compile(r"<([^>]*)>")
        for role, variable in (("the author's", "GIT_AUTHOR_IDENT"), ("the committer's", "GIT_COMMITTER_IDENT")):
            match = ident.search(git("var", variable, check=False))
            self.identity("this commit", role, match.group(1) if match else "")
        self.diff("staged", git("diff", "--cached", "-U0", "--no-color", "--no-ext-diff"))


def main(arguments):
    check = Check()
    mode = arguments[0] if arguments else "--all"
    if mode == "--staged":
        check.staged()
    elif mode == "--message" and len(arguments) == 2:
        with open(arguments[1], encoding="utf-8", errors="replace") as handle:
            check.message("the commit message", handle.read())
    elif mode in ("--all", "--commits"):
        selection = ["HEAD"] if mode == "--all" else arguments[1:]
        if not selection:
            sys.exit(__doc__)
        commits = git("rev-list", *selection).split()
        for sha in commits:
            check.commit(sha)
        if not check.findings:
            print("privacy check: %d commit%s clean" % (len(commits), "" if len(commits) == 1 else "s"))
    else:
        sys.exit(__doc__)

    if check.findings:
        print("privacy check: something personal is about to go into the repository.", file=sys.stderr)
        print("\n".join(check.findings), file=sys.stderr)
        print(
            "Take it out and try again. If the rule is wrong for the project, change it in scripts/privacy-check.py.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
