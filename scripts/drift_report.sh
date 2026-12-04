#!/usr/bin/env bash
# The drift job's report step (.github/workflows/contracts-drift.yml), kept here so a test can run it
# (scripts/drift_report_selftest.py, held by DriftWorkflowTests). Run from the repository root after the crawl, with
# the manifests as committed copied to $RUNNER_TEMP/before/. It stages what the crawl changed, says nothing when
# nothing changed, and otherwise opens an issue or comments on the one the job opened before.
#
# Three rules, each with a case in the self-test:
#   - A drift the open issue has not reported is added to it as a comment. The fingerprint is the sha256 of the diff.
#   - Only what the job itself wrote counts as a report: the issue must be by github-actions and so must the comment that
#     holds the fingerprint. On a public repository anyone can write the fingerprint into a comment.
#   - GitHub refuses a body over 65,536 characters, which fails the run and reports nothing. The body is cut at
#     60,000 bytes (a byte is never less than a character), with its fingerprint near the top and a closing line.
#
# Needs: git, python3, sha256sum or shasum, and gh (GH_TOKEN). Output goes to a file before anything reads part of it
# (GateScriptTests: a reader that stops early kills its writer under pipefail).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
: "${RUNNER_TEMP:?RUNNER_TEMP is not set}"
: "${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is not set}"
BODY_LIMIT=60000
SUMMARY_LIMIT=45000
STAT_LINES=60

sha() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi; }

git add -A Contracts Tests/Fixtures/docc
if git diff --cached --quiet; then
  echo "No drift."
  exit 0
fi
git diff --cached -- Contracts Tests/Fixtures/docc > "$RUNNER_TEMP/drift.diff"
fingerprint="$(sha "$RUNNER_TEMP/drift.diff" | cut -c1-16)"

for scope in business school; do
  old="$(ls "$RUNNER_TEMP/before/${scope}"-*.json)"
  new="$(ls Contracts/apple/"${scope}"-*.json)"
  python3 -I -B "$here/contract_summary.py" "$old" "$new"
done > "$RUNNER_TEMP/summary.txt"
cut -c1-400 "$RUNNER_TEMP/summary.txt" > "$RUNNER_TEMP/summary.cut"
git diff --cached --stat=120 -- Contracts Tests/Fixtures/docc > "$RUNNER_TEMP/stat.txt"
git diff --cached -- Contracts/apple/guides.json > "$RUNNER_TEMP/guides.diff"

{
  echo "The weekly crawl of Apple's DocC JSON no longer matches \`Contracts/apple/\`."
  echo
  echo "<!-- drift-fingerprint: ${fingerprint} -->"
  echo
  echo "What moved, by name (\`scripts/contract_summary.py\`):"
  echo
  echo '```'
  head -c "$SUMMARY_LIMIT" "$RUNNER_TEMP/summary.cut"
  if [ "$(wc -c < "$RUNNER_TEMP/summary.cut")" -gt "$SUMMARY_LIMIT" ]; then
    printf '\n(summary cut at %s bytes)\n' "$SUMMARY_LIMIT"
  fi
  echo '```'
  echo
  if [ -s "$RUNNER_TEMP/guides.diff" ]; then
    echo "Apple's guides changed (the changelog, the OAuth guide or the webhook guide):"
    echo
    echo '```diff'
    head -c 15000 "$RUNNER_TEMP/guides.diff"
    echo
    echo '```'
    echo
  fi
  echo '```'
  head -n "$STAT_LINES" "$RUNNER_TEMP/stat.txt"
  if [ "$(wc -l < "$RUNNER_TEMP/stat.txt")" -gt "$STAT_LINES" ]; then
    echo "(file list cut at ${STAT_LINES} lines)"
  fi
  echo '```'
  echo
  echo "The first 900 KiB of the whole diff is in this run's summary: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-0}"
  echo
  echo "Port it deliberately: regenerate with \`scripts/apple_contracts.py\`, then update models, stubs and the contract tests (plan §3.10)."
} > "$RUNNER_TEMP/body.full"

if [ "$(wc -c < "$RUNNER_TEMP/body.full")" -gt "$BODY_LIMIT" ]; then
  head -c "$BODY_LIMIT" "$RUNNER_TEMP/body.full" > "$RUNNER_TEMP/body.md"
  # A cut can land inside a code fence: close it when the fences are odd.
  fences="$(grep -c '^```' "$RUNNER_TEMP/body.md" || true)"
  if [ $((fences % 2)) -eq 1 ]; then printf '\n```\n' >> "$RUNNER_TEMP/body.md"; fi
  {
    echo
    echo "(Report cut at ${BODY_LIMIT} bytes: GitHub refuses a longer body. The first 900 KiB of the diff is in the run's summary; to see all of it, regenerate locally with \`scripts/apple_contracts.py\` and run \`git diff -- Contracts Tests/Fixtures/docc\`.)"
  } >> "$RUNNER_TEMP/body.md"
else
  cp "$RUNNER_TEMP/body.full" "$RUNNER_TEMP/body.md"
fi

{
  echo "## Apple contract drift (${fingerprint})"
  echo
  echo '```'
  cat "$RUNNER_TEMP/summary.txt"
  echo '```'
  echo
  echo '<details><summary>Raw diff (first 900 KiB)</summary>'
  echo
  echo '```diff'
  head -c 921600 "$RUNNER_TEMP/drift.diff"
  echo
  echo '```'
  echo '</details>'
} >> "$GITHUB_STEP_SUMMARY"

title="Apple API contract drift ($(date -u +%Y-%m-%d))"
open="$(gh issue list --state open --author app/github-actions --search "Apple API contract drift in:title" --json number --jq '.[0].number // empty')"
if [ -z "$open" ]; then
  gh issue create --title "$title" --body-file "$RUNNER_TEMP/body.md"
  exit 0
fi
reported="$(gh issue view "$open" --json body,comments --jq '[.body] + [.comments[] | select(.author.login == "github-actions") | .body] | join("\n")')"
case "$reported" in
  *"drift-fingerprint: ${fingerprint}"*)
    echo "Issue #${open} already reports this drift."
    ;;
  *)
    gh issue comment "$open" --body-file "$RUNNER_TEMP/body.md"
    ;;
esac
