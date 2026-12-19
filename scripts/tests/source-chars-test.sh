#!/bin/bash
# source-chars-test.sh: the guard's own test (BOS #6309; ported by BOS #6311).
# Run from the repo root: bash scripts/tests/source-chars-test.sh
#
# PROVENANCE: a port of woodpatch-pos-app's ios/scripts/test-source-chars.sh at
# pos-app main 636574cedc13fa3d42493ad455755e514b50a175 (sha256 e9c2ff02...eae7).
# The checks are unchanged except: the guard's path, the Swift file planted
# into (Sources/), and the "ios/Vendor/ is read" check, which here plants into
# a NEW nested Sources/ file instead (core has no Vendor/ tree).
#
# The real tree must pass, and each mutant must go red:
#   1. a raw U+202E planted in a tracked Swift file;
#   2. one of each other kind: U+200B (zero-width space), U+2028 (line
#      separator), U+001B (escape), a CR without LF, U+FEFF as a leading BOM,
#      and a file that isn't UTF-8 (while a CRLF line passes);
#   3. the guard with Cf taken out of what it refuses, against mutant 1;
#   4. a walk that reads nothing (an empty repo) and one under MIN_FILES.
# And a binary file (with a NUL) stays skipped, while a new nested file is read.
# The planted characters are made at run time with chr(); none is typed here.
set -euo pipefail

repo=$(git rev-parse --show-toplevel)
guard="$repo/scripts/check-source-chars.py"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
ok()  { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fail=1; }

# The real tree.
python3 -I "$guard" "$repo" >/dev/null && ok "the tree passes" || bad "the tree doesn't pass"

# A throwaway copy of the tracked tree to plant into (tracked files only).
copy="$work/copy"; mkdir "$copy"
git -C "$repo" archive HEAD | tar -x -C "$copy"
git -C "$copy" init -q && git -C "$copy" add -A && git -C "$copy" -c user.name=t -c user.email=t@t commit -qm t
victim=$(git -C "$copy" ls-files 'Sources/*.swift' | sed -n 1p)  # sed reads it all: head would SIGPIPE git under pipefail
[ -n "$victim" ] || { echo "no Swift file to plant into"; exit 1; }

# plant <codepoint> [bom|latin1]: appends it to the victim on a new line (or
# prepends it, or writes a non-UTF-8 byte), and leaves the copy otherwise as is.
plant() {
  git -C "$copy" checkout -q -- .
  python3 -I - "$copy/$victim" "$1" "${2:-}" <<'PY'
import sys
path, cp, how = sys.argv[1], int(sys.argv[2], 16), sys.argv[3]
data = open(path, "rb").read()
if how == "latin1":
    data += b"// caf\xe9\n"
else:
    ch = chr(cp).encode("utf-8")
    data = ch + data if how == "bom" else data + b'let s = "a' + ch + b'b"\n'
open(path, "wb").write(data)
PY
}
expect_red() {  # <label> <expected output fragment>
  if out=$(python3 -I "${G:-$guard}" "$copy"); then bad "$1 passed"
  elif grep -q -- "$2" <<<"$out"; then ok "$1 is refused ($2)"
  else bad "$1 refused without naming it: $out"; fi
}

plant 202E;        expect_red "a raw U+202E" "$victim:.* U+202E Cf"
plant 200B;        expect_red "a raw U+200B" "U+200B Cf"
plant 2028;        expect_red "a raw U+2028" "U+2028 Zl"
plant 1B;          expect_red "a raw ESC" "U+001B Cc"
plant 0D;          expect_red "a CR without LF" "U+000D Cc (CR without LF)"
plant FEFF bom;    expect_red "a leading BOM" "$victim:1:1 U+FEFF Cf"
plant 0 latin1;    expect_red "a non-UTF-8 file" "not UTF-8"

# Mutant: the guard without Cf.
plant 202E
sed 's/REFUSED = ("Cf", /REFUSED = (/' "$guard" > "$work/no-cf.py"
grep -q 'REFUSED = ("Zl"' "$work/no-cf.py" || { echo "the no-Cf mutant wasn't made"; exit 1; }
if python3 -I "$work/no-cf.py" "$copy" >/dev/null; then ok "the guard without Cf misses U+202E (so the test above has teeth)"
else bad "the no-Cf mutant still refused: the U+202E test doesn't prove Cf is checked"; fi

# A CRLF line passes; a binary file is skipped; a new nested file is read.
git -C "$copy" checkout -q -- .
printf 'let crlf = 1\r\n' >> "$copy/$victim"
python3 -I "$guard" "$copy" >/dev/null && ok "a CRLF line passes" || bad "a CRLF line was refused"
git -C "$copy" checkout -q -- .
python3 -I -c 'import sys; open(sys.argv[1],"wb").write(b"\0" + chr(0x202E).encode())' "$copy/blob.der"
git -C "$copy" add -A
python3 -I "$guard" "$copy" >/dev/null && ok "a binary file is skipped" || bad "a binary file was refused"
mkdir -p "$copy/Sources/X" && python3 -I -c 'import sys; open(sys.argv[1],"wb").write(b"let s = 1" + chr(0x202E).encode() + b"\n")' "$copy/Sources/X/a.swift"
git -C "$copy" add -A
expect_red "a raw U+202E in a new nested file" "Sources/X/a.swift:1:10 U+202E Cf"

# An empty walk and a small one.
mkdir "$work/empty" && git -C "$work/empty" init -q
expect_empty=$(python3 -I "$guard" "$work/empty" || true)
grep -q "read only 0 text files" <<<"$expect_empty" && ok "an empty walk is refused" || bad "an empty walk passed: $expect_empty"
mkdir "$work/small" && git -C "$work/small" init -q && echo ok > "$work/small/a.md" && git -C "$work/small" add a.md
grep -q "read only 1 text files" <<<"$(python3 -I "$guard" "$work/small" || true)" && ok "a walk under MIN_FILES is refused" || bad "a small walk passed"

[ "$fail" = 0 ] && echo "test-source-chars: all passed" || { echo "test-source-chars: FAILED"; exit 1; }
