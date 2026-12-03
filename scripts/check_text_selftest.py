#!/usr/bin/env python3
"""Self-test of scripts/check_text.py: the text check must refuse a file holding any character below, and name it.
It also holds the cases for a file that isn't valid UTF-8 and for the tracked-secret grep in .github/workflows/ci.yml
(CI_YML=<copy> reads another workflow).

A check that was never seen to fail can't hold (RULE-FEEDBACK 2026-10-16, "a check that was never seen to fail").
Each case is a temporary git repository with one tracked file; the check runs there as CI's hygiene job runs it.
A case counts as refused only when the check exits 1 AND prints the file, the line and the code point. The
characters are written from their numbers, so this file holds none of them.

    python3 -I scripts/check_text_selftest.py
    CHECK_TEXT=path/to/another/check_text.py python3 scripts/check_text_selftest.py   (to see it fail on a weakened check)
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CHECK = Path(os.environ.get("CHECK_TEXT", ROOT / "scripts" / "check_text.py"))
CI = Path(os.environ.get("CI_YML", ROOT / ".github" / "workflows" / "ci.yml"))

# (what it is, code point): one for each clause of `invisible`, and both ends of two ranges.
REFUSED = [
    ("a bidirectional override (Cf; Trojan Source)", 0x202E),
    ("a zero-width space (Cf)", 0x200B),
    ("a format character outside the ignorable ranges (Cf)", 0x0600),
    ("a line separator (Zl)", 0x2028),
    ("a paragraph separator (Zp)", 0x2029),
    ("a no-break space (Zs)", 0x00A0),
    ("an ideographic space (Zs)", 0x3000),
    ("a control character (Cc)", 0x0007),
    ("a braille blank (the BLANKS set)", 0x2800),
    ("a Hangul filler (the IGNORABLE ranges; a letter, usable in an identifier)", 0x3164),
    ("a combining grapheme joiner (the IGNORABLE ranges; a mark)", 0x034F),
    ("a variation selector (the IGNORABLE ranges; a mark)", 0xFE0F),
    ("a Hangul choseong filler (the IGNORABLE ranges; a letter)", 0x115F),
]
# What the check must let through: ordinary text with a tab, CR LF and non-ASCII letters.
# A file that is not valid UTF-8 is refused by name: one stray byte must not take it out of the check. The override
# character is built from its number; a stray 0xFF follows it, as it would in a script bash still runs.
PNG = b"\x89PNG\r\n\x1a\n"
NOT_UTF8 = [
    ("a script holding an override character and a stray byte", "a.sh", ("# " + chr(0x202E)).encode() + b"\xff\necho hi\n"),
    ("a workflow holding a stray byte in a comment", "a.yml", b"# \xff\nname: x\n"),
    ("a .png without the PNG signature, holding an override character and a stray byte", "a.png", chr(0x202E).encode() + b"\xff"),
    ("a script that starts with the PNG signature, then holds an override character", "a.sh", PNG + chr(0x202E).encode() + b"\n"),
]
# The tracked-secret grep in ci.yml: names it must match and names it must let through.
REFUSED_FILE_NAMES = [
    "key.pem", "KEY.PEM", "AuthKey_X.p8", "dev.P12", "server.key", "cert.pfx", ".env", "a/b/.env", "id_ed25519",
    "x.mobileprovision", ".env.local", "a/.env.production", ".envrc", "Dir/.ENVRC", "caf\u00e9.key", 'a"b.pem', "tab\tx.p8",
    "a/config.json", "tokens.json", "history.sqlite", "Config/Local.xcconfig", ".claude/private-terms",
]
PLAIN_NAMES = ["Config/Base.xcconfig", "Contracts/apple/device.json", "docs/keys.md", "Sources/Vault/Key.swift", "scripts/environment.py", "Sources/envelope.swift"]
ALLOWED = "let name = " + chr(0x22) + "caf" + chr(0xE9) + chr(0x22) + chr(0x09) + "// " + chr(0x65E5) + chr(0x672C) + chr(0x0D) + chr(0x0A) + "done" + chr(0x0A)


def run(files: dict[str, bytes]) -> tuple[int, str]:
    """The check's exit status and output in a new repository holding `files`, all tracked."""
    with tempfile.TemporaryDirectory() as scratch:
        git = ["git", "-c", "core.autocrlf=false", "-c", "init.defaultBranch=main"]
        subprocess.run([*git, "init", "-q", scratch], check=True, capture_output=True)
        for name, data in files.items():
            path = Path(scratch) / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        subprocess.run([*git, "-C", scratch, "add", "-A"], check=True, capture_output=True)
        done = subprocess.run([sys.executable, "-I", str(CHECK)], cwd=scratch, capture_output=True, text=True)
        return done.returncode, done.stdout + done.stderr


def main() -> int:
    if not CHECK.is_file():
        raise SystemExit(f"check_text_selftest: no check at {CHECK}")
    status, output = run({"clean.swift": ALLOWED.encode()})
    if status != 0:
        print(output, file=sys.stderr)
        raise SystemExit("check_text_selftest: the check refuses ordinary text (a tab, CR LF, non-ASCII letters)")
    # The fuzzer's seed inputs are the one exemption: a seed separates its strings with NUL bytes.
    status, output = run({"Fuzz/corpus/seed": b"\x00A" + chr(0x202E).encode()})
    if status != 0:
        print(output, file=sys.stderr)
        raise SystemExit("check_text_selftest: the check refuses a fuzz seed input, which is exempt")
    missed = []
    for what, point in REFUSED:
        # On the second line, so the line number the check prints is checked too.
        status, output = run({"Sources/a.swift": ("let a = 1\nlet b = 2 " + chr(point) + "\n").encode()})
        wanted = f"Sources/a.swift:2: U+{point:04X}"
        if status != 1 or wanted not in output:
            missed.append(what)
            print(f"NOT REFUSED AS EXPECTED: {what}, U+{point:04X} (exit {status}; wanted {wanted!r})", file=sys.stderr)
        else:
            print(f"refused: U+{point:04X} {what}")
    # The exemption is the corpus folder only: the same bytes anywhere else are refused.
    status, output = run({"Fuzz/seed": b"A" + chr(0x202E).encode()})
    if status != 1 or "Fuzz/seed:1: U+202E" not in output:
        missed.append("outside Fuzz/corpus")
        print(f"NOT REFUSED AS EXPECTED: a bidirectional override in Fuzz/, outside Fuzz/corpus/ (exit {status})", file=sys.stderr)
    else:
        print("refused: U+202E outside Fuzz/corpus/")
    # A file that isn't UTF-8 can't be read by the check, so it must say so and fail rather than be skipped.
    for what, name, data in NOT_UTF8:
        status, output = run({name: data})
        if status != 1 or f"{name}: not valid UTF-8" not in output:
            missed.append(what)
            print(f"NOT REFUSED AS EXPECTED: {what} (exit {status})", file=sys.stderr)
        else:
            print(f"refused: {what}")
    # A binary seed under Fuzz/corpus/ is still exempt.
    status, output = run({"Fuzz/corpus/seed": b"a\x00b\xff"})
    if status != 0:
        missed.append("a binary fuzz seed")
        print(f"NOT REFUSED AS EXPECTED: a binary fuzz seed under Fuzz/corpus/ was refused, and it is exempt (exit {status})", file=sys.stderr)
    # A PNG is binary by content and name together: the signature and a .png name, both, pass (in either case).
    for name in ("shot.png", "SHOT.PNG"):
        status, output = run({name: PNG + b"\x00\xff\xfe"})
        if status != 0:
            missed.append(f"a real {name}")
            print(f"NOT REFUSED AS EXPECTED: a real PNG named {name} was refused, and it is exempt (exit {status})", file=sys.stderr)
    # The tracked-secret grep, read from the workflow that runs it.
    text = CI.read_text()
    block = re.search(r"      - name: No key, secret or local-only file is tracked\n(.*?)(?=\n      - name: |\Z)", text, re.S)
    if not block:
        raise SystemExit(f"check_text_selftest: no tracked-secret step in {CI}")
    run_text = block.group(1)
    live = [line for line in run_text.split("\n") if not line.lstrip().startswith("#")]
    greps = re.findall(r"grep (-z\w+) '([^']*)'", "\n".join(live))
    if len(greps) != 1:
        raise SystemExit(f"check_text_selftest: wanted one uncommented tracked-secret grep -z in {CI}, found {len(greps)}")
    flags, pattern = greps[0]
    # The step itself, not only its pattern: names read NUL-terminated, a failing git stops the step, and a match fails it.
    for what, wanted in [
        ("pipefail", r"^\s*set -o pipefail\s*$"),
        ("names read with git ls-files -z", r"^\s*git ls-files -z > "),
        ("the grep inside an if ... ; then", r"^\s*if grep -z\w+ '[^']*' \S+ \| tr '\\0' '\\n'; then\s*$"),
        ("exit 1 on a match", r"^\s*exit 1\s*$"),
        ("the closing fi", r"^\s*fi\s*$"),
    ]:
        if not any(re.search(wanted, line) for line in live):
            missed.append(f"the step lacks {what}")
            print(f"NOT REFUSED AS EXPECTED: the tracked-secret step lacks {what}", file=sys.stderr)

    def matches(name: str) -> bool:
        # NUL-terminated, the way the step reads `git ls-files -z`.
        return subprocess.run(["grep", flags, pattern], input=name.encode() + b"\0", capture_output=True).returncode == 0

    for name in REFUSED_FILE_NAMES:
        if not matches(name):
            missed.append(f"refused file name {name}")
            print(f"NOT REFUSED AS EXPECTED: the tracked-secret grep lets {name} through", file=sys.stderr)
    for name in PLAIN_NAMES:
        if matches(name):
            missed.append(f"plain name {name}")
            print(f"NOT REFUSED AS EXPECTED: the tracked-secret grep refuses {name}, an ordinary file", file=sys.stderr)
    total = len(REFUSED) + 1 + len(NOT_UTF8) + 3 + len(REFUSED_FILE_NAMES) + len(PLAIN_NAMES) + 5
    if missed:
        print(f"check_text_selftest: {len(missed)} of {total} cases were not refused as expected", file=sys.stderr)
        return 1
    print(f"check_text_selftest: ok ({total} cases: files refused naming their line and character, files that aren't UTF-8, "
          "file names the workflow's grep must match and ordinary names it must let through)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
