---
name: pre-commit
description: The checklist before a `git commit` in swiftabapit — catches the failure classes abapit and SwiftGamGui kept hitting (the stub lying, a write slipping the chokepoint, a secret reaching a log or CSV, parity drifting from abapit, invisible characters). The local pre-commit hook injects the items relevant to your changed files.
---

# Pre-commit checklist

Act on the items your diff touches.

## Always
1. **Green**: `scripts/test.sh`, and the app builds
   (`xcodebuild -project SwiftAbapit.xcodeproj -scheme abapit -derivedDataPath build/DerivedData.noindex build`).
   Swift 6 strict-concurrency warnings are errors in spirit: fix them, don't silence them.
2. **Read before you wrote.** Verify claims against the code, the SDK's `.swiftinterface` and
   `Contracts/apple/*.json` — not memory.
3. **Hygiene**: `python3 -I scripts/check_text.py` (no invisible or bidirectional characters: an editing
   tool once decoded `\u200b` into the character itself), `.claude/hooks/private-terms-check.sh`, and
   `bash scripts/check_keys.sh` (no private key outside the throwaway test keys; it reads the index too).
4. **Docs follow code in the same commit**: the area's runbook; a failure-log entry for a regression
   (the hook blocks a `fix:` commit without one); the plan's phase Status for a closed item.

## If your diff touches an API client, a model or a stub
5. **The contract first (#10)**: every endpoint, parameter and enum value you use is in
   `Contracts/apple/*.json` (Apple) or `Contracts/mosyle/operations.json` (Mosyle, with its source).
   Unknown keys are ignored; unknown enum values survive as `.unknown(raw)`.
6. **The stub lies (#5)**: `AppleStub`/`MosyleStub` must fail the way the API fails — status, error
   body (`ErrorResponse`, Mosyle's envelope-in-200), headers. A failure mode comes from the contract or
   a recording, never from convention (SwiftGamGui failure-log 2026-10-12). Read each parameter's
   `description` in the contract, not only its type: a limit Apple states in words (the audit log's `filter[type]`:
   "only one type in query is supported") is the contract, and the stub refuses what it rules out (failure-log
   2026-11-18).
7. **Parity (#6)**: a ported behaviour is held to `Tests/Fixtures/parity/`; never regenerate a golden to
   make Swift pass. Compare bytes (`Array($0.utf8)`), never `String ==` (canonical equivalence hides
   the difference). A deliberate deviation is recorded in the golden's `abapit` field and listed.
8. **Regenerated a fixture?** Regenerate it again after an unrelated edit to the generator and check
   nothing moved (SwiftGamGui RULE-FEEDBACK 2026-10-08, seeded data that still moved).
   A PR that changes `Tests/Fixtures/parity/` or `scripts/gen_fixtures.py` shows in its body the goldens
   regenerated from abapit at the pin with nothing moved: `../abapit/.venv/bin/python -I -B
   scripts/gen_fixtures.py --abapit ../abapit`, then `git status --short Tests/Fixtures/parity` printing
   nothing, run from the main checkout (where `../abapit` resolves), not from a worktree. The reviewer repeats it. CI has no abapit checkout, so a golden edited by hand under its
   header passes there; `GoldenTests` holds only the header, the pin and each golden's reader.

## If your diff touches secrets, writes, models, Siri or anything streamed
9. **One write path (#1)**: a write runs only from a held preview through the `Executor`; nothing but
   the `Executor` names `WriteTicket`; the held bytes are what's sent. One test per invariant the
   executor enforces (SwiftGamGui RULE-FEEDBACK 2026-10-09).
10. **Secrets (#3, #11)**: Keychain only; no secret, token, assertion, password or `activation_bypass*`
    value in a log line, an audit record, a CSV, a fixture, a screenshot or an error message.
    `os.Logger` interpolations are `.private` unless provably not sensitive.
11. **Drafts only (#9)**: a model or intent fills a draft the operator previews; the never-list can't be
    drafted.
12. **Bounded (#7)** and **never silent (#8)**: caps hold, and the UI says when they bite.

## If your diff touches a screen (`App/`)
- **Accessible as built**: every control has a label and a unique identifier; a status is said in
  words, not only colour; system text styles; keyboard reachable (⌘R refreshes); a tooltip never holds
  the only explanation. Say in the PR what was checked.
- **Screenshots as we go**: CI renders each screen (`scripts/screenshots.sh`); a PR that changes one
  refreshes its image in `docs/screenshots` from that run's artifact.
- **Fits the smallest window**: a new column, panel or inspector gets bounds in `ColumnWidths` and a
  `narrow-*` run. On macOS 27 an inspector that can't fit crashes on a Mac and only clips on CI
  (SwiftGamGui failure-log 2026-10-10).
- **Never launch the app on the operator's screen** to look at it: CI's snapshot run, or a headless spike.

## Before the PR
13. **One adversarial review agent** reads the diff (the `abapit-write-reviewer` agent for the write
    path, Vault, signing or hosts; `/code-review high` plus `/security-review` otherwise for anything
    parsing API or operator input). It attacks the **checks** too — gates, hooks, scans, stubs — with
    mutants from an adversary's view: a value of another type, an extra file, a computed manifest edge, a
    second example (failure-log 2026-10-16). It reads any change to `.github/`, `scripts/check_*`,
    `Config/*.entitlements` or the graph lists first: a PR can weaken its own gate. Fix each real finding
    with a test, and name that test beside the fix in the commit body: "each with a test" is said only when
    every fix has its line. A fix in a view's wiring, where no model test reaches, moves its logic to a
    screen model or gets a `ViewWiringTests` pin
    (failure-log 2026-12-03, "a commit said each fix had a test").
    A finding an invariant should have stopped → one RULE-FEEDBACK entry.
14. **Mutants**: for ported behaviour, mutate the code by hand and record the mutants the tests killed
    in the PR description. For each retry, refresh, cap, clamp and fallback in the diff, name the test
    that drives it and the stub switch it uses; one without both is a finding (failure-log 2026-10-16,
    "the stub could not fail"). Run mutants with a script that restores each file, and call an
    equivalent mutant equivalent, with the reason.
    Start from a green control run of the unmutated copy, and count a kill only when a test fails,
    never on a compile error (RULE-FEEDBACK 2026-11-12). Rerun each of the reviewer's surviving
    mutants as the reviewer defined it, and list in the PR any you did not rerun or reran only
    combined with another change.
    A mutant or a refusal goes in a commit message or a PR only with the command that ran and the output
    line that decided it: for a gate, its own message naming the reason, never an exit code alone (a copy
    named `a.app` fails the Release gate for its name). A count N/N is the number of mutant commands
    run. A check added but not seen failing goes under "Not exercised" in the PR (failure-log
    2026-10-16, "the gate looked for what it could not see").
15. **Publish as goetchstone**: `GH_TOKEN="$(gh auth token --user goetchstone)"`, after
    `gh api user --jq .login` says `goetchstone`. Don't stack on a branch `--delete-branch` will remove.
