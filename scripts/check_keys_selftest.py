#!/usr/bin/env python3
"""Self-test of scripts/check_keys.sh: the key check must refuse what it says and pass what it should.
Each case is a temporary git repository holding a copy of the script (its PIN replaced by the hash of that
repository's own throwaway files) and the four files the script pins. Keys and headers are built here at run time
from pieces, so this file holds none of them (and does not match the check it tests).

    python3 -I scripts/check_keys_selftest.py
    CHECK_KEYS=path/to/another/check_keys.sh python3 scripts/check_keys_selftest.py   (to see it fail on a weakened check)
"""

from __future__ import annotations

import base64
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = Path(os.environ.get("CHECK_KEYS", ROOT / "scripts" / "check_keys.sh"))
PINNED = [
    "Tests/Fixtures/parity/private_keys.json",
    "scripts/gen_fixtures.py",
    "Packages/AbapitKit/Sources/AppleModels/ProfileText.swift",
    "Packages/AbapitKit/Tests/AppleModelsTests/ProfileTextTests.swift",
]


def header(kind: str) -> str:
    return "-----BEGIN " + (kind + " " if kind else "") + "PRIVATE" + " KEY-----"


# The base64 forms: the start of an encoded header, and the P-256 PKCS#8 prefix an Apple .p8 holds.
ENCODED_HEADER = base64.b64encode(header("").encode()).decode()[:14]
P256_PREFIX = base64.b64encode(
    bytes.fromhex("308187020100301306072a8648ce3d020106082a8648ce3d030107046d306b0201010420")
).decode()
# The 150-byte PKCS#8 form an Apple .p8 is believed to hold, and the start of a headerless SEC1 EC key.
P256_150_PREFIX = base64.b64encode(
    bytes.fromhex("308193020100301306072a8648ce3d020106082a8648ce3d030107047930770201010420")
).decode()
SEC1_START = base64.b64encode(bytes.fromhex("30770201010420")).decode()[:8]
BASE = Path(".")  # set in main(): one temporary directory holds every case and is removed at the end


def git(cwd: Path, *args: str) -> str:
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True).stdout


def build(extra: dict[str, str], pinned_text: str = "x\n") -> tuple[Path, Path]:
    """A repository with the four pinned files (each holding one header line), `extra` files, all staged."""
    root = Path(tempfile.mkdtemp(dir=BASE))
    git(root, "init", "-q")
    for name in PINNED:
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text(header("EC") + "\n" + pinned_text)
    for name, text in extra.items():
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text(text)
    script = root / "scripts" / "check_keys.sh"
    script.parent.mkdir(parents=True, exist_ok=True)
    text = SCRIPT.read_text()
    script.write_text(text)
    git(root, "add", "-A")
    pin = subprocess.run(["bash", str(script), "--show-pin"], cwd=root, capture_output=True, text=True).stdout.strip()
    script.write_text(re.sub(r"^PIN=.*$", "PIN=" + pin, text, flags=re.M))
    git(root, "add", "-A")
    return root, script


def run(root: Path, script: Path) -> tuple[int, str]:
    p = subprocess.run(["bash", str(script)], cwd=root, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


failures: list[str] = []


def expect(name: str, ok: bool, detail: str = "") -> None:
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else "  " + detail))
    if not ok:
        failures.append(name)


def refused(name: str, root: Path, script: Path, names: list[str], secrets: list[str]) -> None:
    code, out = run(root, script)
    leaked = [s for s in secrets if s in out]
    expect(name, code == 1 and all(n in out for n in names) and not leaked, f"exit={code} names={names} leaked={bool(leaked)}")


def main() -> int:
    with tempfile.TemporaryDirectory() as base:
        global BASE
        BASE = Path(base)
        return cases()


def cases() -> int:
    root, script = build({"docs/clean.md": "nothing to see\n"})
    code, out = run(root, script)
    expect("a clean file and the pinned throwaway files pass", code == 0, f"exit={code}")

    for kind in ["", "EC", "RSA", "ENCRYPTED", "OPENSSH"]:
        root, script = build({"docs/a.md": f"text\n{header(kind)}\nabc\n"})
        refused(f"a {kind or 'PKCS#8'} header is refused", root, script, ["docs/a.md"], [header(kind)])

    root, script = build({"docs/a.md": f"{ENCODED_HEADER}AAAA\n"})
    refused("a base64 header start is refused", root, script, ["docs/a.md"], [ENCODED_HEADER])
    root, script = build({"docs/a.md": f"{P256_PREFIX}AAAA\n"})
    refused("an Apple P-256 PKCS#8 body is refused", root, script, ["docs/a.md"], [P256_PREFIX])

    root, script = build({"docs/a.md": f"{P256_150_PREFIX}AAAA\n"})
    refused("an Apple 150-byte PKCS#8 body is refused", root, script, ["docs/a.md"], [P256_150_PREFIX])
    root, script = build({"docs/a.md": f"{SEC1_START}AAAA\n"})
    refused("a headerless SEC1 EC body start is refused", root, script, ["docs/a.md"], [SEC1_START])

    root, script = build({})
    with open(root / PINNED[0], "a") as f:
        f.write(header("EC") + "\nREALKEYMATERIAL\n")
    git(root, "add", PINNED[0])
    (root / PINNED[0]).write_text(header("EC") + "\nx\n")
    refused("a key appended to a pinned file, staged, then restored in the working tree, fails the pin (the index)", root, script, PINNED, ["REALKEYMATERIAL"])

    root, script = build({"docs/a.md": f"{header('EC')}\n"})
    (root / "docs/a.md").write_text("clean again\n")
    refused("a key staged, then removed from the working tree, is refused (the index)", root, script, ["docs/a.md"], [header("EC")])

    root, script = build({"docs/a.md": "clean\n"})
    (root / "docs/a.md").write_text(f"{header('EC')}\n")
    refused("a key in the working tree only, of a tracked file, is refused", root, script, ["docs/a.md"], [header("EC")])

    root, script = build({"docs/clean.md": "x\n"})
    (root / "docs/new.md").write_text(f"{header('EC')}\n")
    code, out = run(root, script)
    expect("an untracked, unstaged file is not seen (known limit)", code == 0, f"exit={code}")

    for name in PINNED:
        root, script = build({})
        with open(root / name, "a") as f:
            f.write(header("EC") + "\nREALKEYMATERIAL\n")
        refused(f"a header appended to the pinned file {Path(name).name} fails the pin", root, script, PINNED, ["REALKEYMATERIAL"])

    root, script = build({})
    git(root, "add", "-A")
    script.write_text(re.sub(r"^PATTERN=.*$", "PATTERN='('", script.read_text(), flags=re.M))
    code, out = run(root, script)
    expect("a broken pattern exits above 1", code > 1, f"exit={code}")

    print(f"check_keys_selftest: {'FAILED ' + str(len(failures)) if failures else 'ok'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
