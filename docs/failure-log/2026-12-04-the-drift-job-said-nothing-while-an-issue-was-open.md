# 2026-12-04 — The drift job said nothing while an issue was open, and its issue showed almost none of the change

- **Symptom:** found by a review, not by a break.
  - Run 42651681873 of `contracts-drift.yml` (2026-11-09, main at 08cfeb1, contract still Business 2.6) crawled Business
    2.8: the webhooks, eight endpoints, five of them writes. Issue #11 (2.6 to 2.7, opened 2026-11-02) was open, so the
    run logged "An open drift issue already exists; not opening another.", passed, and wrote nothing about 2.8 to the
    issue or anywhere else. Nothing was missed this time: the operator had brought 2.8 from Apple's changelog on
    2026-11-07, and PR #15 ported 2.7 and 2.8 together on 2026-11-11.
  - Issue #11's body showed the first 400 lines of the manifest diff. 84 of its changed lines were `introducedAt` moving
    from 2.6 to 2.7, which every page does on a version bump; it reached five lines of the first real change (the device
    list's `cursor` parameter) and stopped.
  - The crawler kept no object property's description, no endpoint's discussion and no versioned deprecation
    (`deprecatedAt`), and never read Apple's guides, so a value set, a write rule, a deprecation or an OAuth change
    stated only in words was in no manifest and could never be drift.
- **Cause:** `contracts-drift.yml` lines 56 to 60 (as merged in PR #1): with an open drift issue the step only echoed. The
  body took `git diff --cached -- Contracts | head -400`. `scripts/apple_contracts.py` read a property's name, type and
  constraints only, an endpoint's reference sections only, `deprecated` only, and two doc roots.
- **Why not caught:** no test read the workflow. Every run was green, since the job passes by design whatever it finds.
  No skill listed open issues at the start of a session. The plan said the job "flags any of these the day Apple
  documents it"; nobody held it to that.
- **Fix:** branch `fix-drift-report`.
  - The job fingerprints each drift, opens an issue when none is open, and comments on the open one when its body and
    comments don't hold that fingerprint. The body names what moved (`scripts/contract_summary.py`); the whole diff is in
    the run's summary.
  - A second job says when apple/device-management's release branch has moved past the profile-schema pin.
  - The crawler keeps property descriptions, endpoint discussions, `deprecatedAt` and `deprecationSummary`, and the words
    of three guides in `Contracts/apple/guides.json`. `ServiceType` is held to its property's description.
- **Prevention:**
  - `DriftWorkflowTests` (four tests) reads the workflow, the generator's pin and the regenerated manifests; it fails on
    the workflow as it was.
  - `start-session` lists open issues before any API work; `add-api-operation` says to read descriptions and discussions.
  - The report step is `scripts/drift_report.sh`; `scripts/drift_report_selftest.py` runs it against a stand-in `gh`
    (create, comment, no comment, the fingerprint as the diff's sha256, a stranger's issue or comment that does not silence
    it, a body cut under GitHub's 65,536-character limit). A review had swapped the branches and hard-coded the fingerprint
    while string checks still passed; this is why the step is run, not read.
  - Still unproven: the step has not yet run against GitHub itself. Its first real run with an open issue is the proof.
