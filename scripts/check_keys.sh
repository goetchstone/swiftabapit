#!/usr/bin/env bash
# Refuse a PEM private-key header in a tracked file. The CI file-name check (*.pem, *.p8, *.p12) cannot see a
# key pasted into a fixture, a test or a doc, and GitHub secret scanning has no pattern for an Apple API key
# unless the "Generic patterns" setting of the repository is on. The four excluded files hold throwaway keys
# derived from fixed scalars (scripts/gen_fixtures.py) or header text only. Prints file names, never a line.
# It reads tracked and staged files, so it runs before a commit (the local hooks) and in CI (job hygiene).
#
#     bash scripts/check_keys.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
status=0
found="$(git grep -lE -e '-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----' -- . \
  ':(exclude)Tests/Fixtures/parity/private_keys.json' \
  ':(exclude)scripts/gen_fixtures.py' \
  ':(exclude)Packages/AbapitKit/Sources/AppleModels/ProfileText.swift' \
  ':(exclude)Packages/AbapitKit/Tests/AppleModelsTests/ProfileTextTests.swift')" || status=$?
case "$status" in
  0)
    echo "A private-key header is tracked outside the throwaway test keys (file names only):" >&2
    printf '%s\n' "$found" >&2
    exit 1
    ;;
  1)
    exit 0 # git grep exits 1 when no file matches: the clean case
    ;;
  *)
    echo "scripts/check_keys.sh: git grep failed with status $status" >&2
    exit "$status"
    ;;
esac
