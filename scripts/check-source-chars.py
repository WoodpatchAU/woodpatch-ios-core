#!/usr/bin/env python3
# check-source-chars.py: no raw invisible or bidi characters in committed text
# (BOS #6309, Trojan Source, CVE-2021-42574; ported to ios-core by BOS #6311).
#
# PROVENANCE: a port of woodpatch-pos-app's ios/scripts/check-source-chars.py at
# pos-app main 636574cedc13fa3d42493ad455755e514b50a175 (sha256 68a7e9db...c274),
# mailed byte for byte by frontend-pos on 2026-12-19. The checking code is
# unchanged; only these comments (paths, this repo's trees) and MIN_FILES differ.
# The softphone carries the same port (woodpatch-mobile-app #178).
#
#   python3 -I scripts/check-source-chars.py [<repo root>]   (default: .)
#
# A raw bidi override (U+202E) can make code DISPLAY differently from how it
# parses, and a raw zero-width or format character hides what a string or a
# regex holds. A GitHub diff shows neither, so review can't catch them by
# reading. On 2026-12-09 an agent's file-write tool turned typed \uXXXX escapes
# into raw characters (storefront#342), and any instance can do it unseen. So
# a character the code means to hold is written as an escape ("\u{202E}" in
# Swift, "\u202E" in JSON), never raw. This file is ASCII on purpose, and so is
# its test: the characters it plants are made at run time with chr().
#
# What it refuses, in every file git tracks (the reference is the storefront's
# scripts/check-source-chars.mjs at f3d72cc):
#   - Unicode category Cf: bidi embeddings, overrides and isolates, zero-width
#     characters, the word joiner, soft hyphen, BOM, tag characters, ...;
#   - Zl and Zp (line and paragraph separators: Swift and JSON read them
#     differently from an editor);
#   - Cc other than tab, LF and CR (escape, backspace, DEL, C1 controls, ...),
#     and a CR that isn't followed by LF: Swift reads a lone CR as a line
#     break, and a terminal lets it overprint the line it's on (reviewer N1);
#   - a text file that isn't UTF-8 (it can't be checked, so it isn't passed).
# What it skips: binary files only (a NUL byte: the DER certificate fixtures).
# Every other tracked file is read: Sources/, Tests/ and their fixtures, and
# these scripts. The till and the softphone vendor Sources/ byte for byte (their
# vendor-checks), so this guard is where a raw character in core is caught
# first; both apps' own guards read their vendored copies too.
#
# Unicode categories come from the running Python's unicodedata, so the CI job
# prints its Python and Unicode versions before it runs this (the tables move
# between versions; written against Python 3.12 / Unicode 15.0).
#
# It fails, too, if it read fewer than MIN_FILES text files, so a walk that
# finds nothing (a wrong root, a broken git call) can't pass.
#
# Output: "path:line:col U+XXXX <category>" per hit, never the character
# itself. A path is printed with anything outside printable ASCII replaced, so
# a PR-chosen file name can't start a line the runner reads as a workflow
# command. CI runs the BASE ref's copy (source-chars-guard.yml), so a PR can't
# loosen what it refuses.
import subprocess
import sys
import unicodedata

# About 50 text files are tracked today (2026-12-19).
MIN_FILES = 30
REFUSED = ("Cf", "Zl", "Zp")
CONTROLS_OK = ("\t", "\n", "\r")


def safe(path):
    return "".join(c if " " <= c <= "~" else "?" for c in path)


def refused(ch):
    cat = unicodedata.category(ch)
    if cat in REFUSED or (cat == "Cc" and ch not in CONTROLS_OK):
        return cat
    return None


def main(root):
    listed = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True).stdout
    read = 0
    hits = []
    for raw in filter(None, listed.split(b"\0")):
        path = raw.decode("utf-8", "replace")
        try:
            with open(f"{root}/{path}", "rb") as f:
                data = f.read()
        except OSError as e:
            # A tracked file that can't be read can't be passed.
            hits.append(f"{safe(path)}: unreadable ({type(e).__name__})")
            continue
        if b"\0" in data:
            continue
        read += 1
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError as e:
            hits.append(f"{safe(path)}: not UTF-8 at byte {e.start}")
            continue
        # Lines split on LF only, so a raw U+2028 is reported, not split on.
        lines = text.split("\n")
        last = len(lines)  # the final line has no LF after it, so it can't end CRLF
        for ln, line in enumerate(lines, 1):
            for col, ch in enumerate(line, 1):
                cat = refused(ch)
                # A CR is fine only as the CR of a CRLF: the last character of
                # a line split on LF (a final line with no LF can't end CRLF).
                if ch == "\r" and not (col == len(line) and ln < last):
                    cat = "Cc (CR without LF)"
                if cat:
                    hits.append(f"{safe(path)}:{ln}:{col} U+{ord(ch):04X} {cat}")
    for h in hits:
        print(h)
    if read < MIN_FILES:
        print(f"check-source-chars: read only {read} text files (at least {MIN_FILES} expected): refusing")
        return 1
    if hits:
        print(f"check-source-chars: {len(hits)} raw invisible or bidi character(s) in {read} files: "
              "write each as an escape (Swift \"\\u{{202E}}\", JSON \"\\u202E\"), never delete the test data")
        return 1
    print(f"check-source-chars: {read} text files, no raw invisible or bidi characters: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "."))
