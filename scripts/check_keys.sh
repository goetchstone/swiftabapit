#!/usr/bin/env bash
# Refuse a private key in a tracked or staged file. The CI file-name check (*.pem, *.p8, *.p12) cannot see a key
# pasted into a fixture, a test or a doc, and the "Generic patterns" secret-scanning setting is not offered for this
# repository, so this script is the only content check for a private key. It looks for a PEM private-key header and
# for the two base64 forms an Apple API key takes when it is pasted without its header: the start of a base64-encoded
# header, the fixed prefix of a P-256 PKCS#8 key (the 138-byte form of the fixture keys and the 150-byte form an
# Apple .p8 is believed to hold), and the start of a headerless SEC1 EC key. The working tree and the index are
# both searched (git grep reads the working tree, and git grep --cached the index, so a staged key whose file was
# then edited is still seen). It prints file names, never a line.
#
# Four files hold throwaway keys derived from fixed scalars (scripts/gen_fixtures.py) or header text only, and are
# excluded from the search. Excluded is not unchecked: the lines that match in them are hashed (git hash-object) and
# compared with PIN, so a real key appended to one of them changes the hash and fails. Update PIN only when the
# generator regenerates the fixture or the header text changes: recompute it with
# `bash scripts/check_keys.sh --show-pin`, which prints the hash and no line.
#
# Out of scope: a key in UTF-16 or compressed (gzip), a PuTTY .ppk, a header split across lines, and an untracked,
# unstaged file (CI sees a key only after it was pushed).
#
#     bash scripts/check_keys.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

# Built from pieces, so this file does not match its own search.
PATTERN='-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----|LS0tLS1C''RUdJTi|MIG[HT]AgEAMBMGByqG''SM49AgEGCCqGSM49AwEHB|MHcC''AQEE'
PINNED=(
  Tests/Fixtures/parity/private_keys.json
  scripts/gen_fixtures.py
  Packages/AbapitKit/Sources/AppleModels/ProfileText.swift
  Packages/AbapitKit/Tests/AppleModelsTests/ProfileTextTests.swift
)
PIN=c983ef3e9b0ad639b706b0388c8b6c76a58706b4

excludes=()
for f in "${PINNED[@]}"; do excludes+=(":(exclude)$f"); done

# pin_hash [--cached]: sets PIN_NOW to the hash of the matching lines of the pinned files. A git grep that finds
# nothing exits 1 (an empty hash input); any other failure ends the script. Not run in a subshell, so its exit counts.
pin_hash() {
  local tmp s=0
  tmp="$(mktemp)"
  git grep ${1:+"$1"} -hE -e "$PATTERN" -- "${PINNED[@]}" > "$tmp" || s=$?
  if [ "$s" -gt 1 ]; then rm -f "$tmp"; echo "scripts/check_keys.sh: git grep failed with status $s" >&2; exit "$s"; fi
  PIN_NOW="$(git hash-object --stdin < "$tmp")"
  rm -f "$tmp"
}

if [ "${1:-}" = "--show-pin" ]; then pin_hash; echo "$PIN_NOW"; exit 0; fi

bad=""
# scan [--cached]: file names that match outside the pinned files.
scan() {
  local found s=0
  found="$(git grep ${1:+"$1"} -lE -e "$PATTERN" -- . "${excludes[@]}")" || s=$?
  case "$s" in
    0) bad="$bad$found"$'\n' ;;
    1) ;; # git grep exits 1 when no file matches: the clean case
    *) echo "scripts/check_keys.sh: git grep failed with status $s" >&2; exit "$s" ;;
  esac
}
scan
scan --cached
if [ -n "$bad" ]; then
  echo "A private key (or its header, or the base64 of an Apple key) is tracked or staged outside the throwaway test keys (file names only):" >&2
  printf '%s' "$bad" | sort -u >&2
  exit 1
fi

for mode in "" --cached; do
  pin_hash $mode
  if [ "$PIN_NOW" != "$PIN" ]; then
    echo "The throwaway private keys or header text changed in one of these files (names only); a real key may have been added. Update PIN only when the generator regenerates the fixture or the header text changes:" >&2
    printf '%s\n' "${PINNED[@]}" >&2
    exit 1
  fi
done
