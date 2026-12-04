# 2026-12-04 — The key check read names, not contents

- **Symptom:** a review on 2026-11-18 found that a private key committed under any name but `*.pem`, `*.p8` or `*.p12` would raise nothing. `Tests/Fixtures/parity/private_keys.json` has held complete throwaway PEM keys since 8889c8b and GitHub raised 0 alerts.
- **Cause:** the `hygiene` job's tracked-file step greps file names; GitHub's "Generic patterns" secret-scanning setting was off, and no provider pattern covers an Apple API key.
- **Why not caught:** the plan named secret scanning with push protection as the backstop and nobody tested it with a key.
- **Fix:** this change: `scripts/check_keys.sh`, run by the `hygiene` job. It reads contents, prints file names only, and excludes only the four files that hold throwaway keys or header text.
- **Prevention:** `WorkflowTests.hygieneRunsThePrivateKeyCheck`; the script fails closed when `git grep` errors. Whether the GitHub "Generic patterns" setting is on is the operator's to change and is not yet confirmed; this entry will say which once it is. The script does not see an untracked, unstaged file, and CI sees a key only after it was pushed.
