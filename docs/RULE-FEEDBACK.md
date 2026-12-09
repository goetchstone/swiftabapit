# Rule feedback ledger

Low-friction notes on how [CLAUDE.md](../CLAUDE.md)'s invariants performed in practice. **Sessions
append here; they do not edit CLAUDE.md.** The `improve-rules` observer pass reads this pile later,
with distance, and proposes at most one focused constitutional edit as a PR. See
[FRAMEWORK.md](FRAMEWORK.md) §3.

When to add an entry: an invariant almost let something through, was in the wrong enforcement layer,
was worded loosely enough to permit a bad reading, or a failure hit a shape no invariant covers.

**Format**, newest first:

```
## <date> — <one-line title>
- **What happened:** <the incident / near-miss; link commit/PR/failure-log entry>
- **Invariant in force:** <#N and its name, or "none — new shape">
- **Why it didn't hold:** <wrong layer / weak wording / not covered / not a rules problem>
- **Would a rule have caught it?** <no / only if enforced differently / yes but unworded>
- **Enforcement home if changed:** <skill (soft) / hook (hard) / tripwire test (backstop)>
```

The most valuable answer is *"only if enforced differently"*: the invariant exists and lives in the
wrong layer, and moving it (skill → hook → tripwire) needs no text change.

SwiftGamGui's ledger (`../SwiftGamGui/docs/RULE-FEEDBACK.md`) is the history this one starts from;
its entries on parity copying the reference's defects, the reviewer's checkout changing under it,
stacked PRs closing, invisible characters from an editing tool and the wrong GitHub account all apply
here and are already wired into the skills.

## 2026-12-09 — "Fail like the APIs" left the stub's ordinary answers to convention
- **What happened:** a review on 2026-11-18 (failure-log 2026-12-09, "the Mosyle stub kept answers no source shows"):
  seven of `MosyleStub`'s answers (the login's body, the 405's, the Logs Stream host's 401, a user-group list with
  nothing to send, the admin log's `rows`, any `os`, `rows` always the total) were its own choice, and changing six broke
  no test; a walk that trusted `rows` on a later page passed every Mosyle test.
- **Invariant in force:** #5 (the stubs fail like the APIs).
- **Why it didn't hold:** weak wording. #5 names "each failure mode"; a success body, a field's type and what a count
  means aren't failure modes, so they were left to convention.
- **Would a rule have caught it?** only if enforced differently: a stub test that holds each answer to its contract row
  or pins it as an assumption, and each reading a source leaves open (what `rows` counts) run both ways.
- **Enforcement home if changed:** tripwire test (`everyAnswerIsTheContractsOrAPinnedAssumption`, `noWalkTrustsRows`);
  the wording of #5 and of `add-api-operation` only through `improve-rules`.

## 2026-12-09 — A claim said "recorded" and no recording existed
- **What happened:** the Mosyle runbook, the stub and the plan said Mosyle sends 50 rows whatever `page_size` asks, and
  that abapit "recorded" it. No recording exists: `Tests/Fixtures/recorded/`, which CLAUDE.md names twice, is absent, and
  Mosyle's doc and one live probe point the other way. The words were reworded to what is known and the stub gained an
  opt-in `honourPageSize()`.
- **Invariant in force:** #5, "a branch no stub can reach is untested"; the stub-fidelity rule that a stub follows recorded
  responses.
- **Why it didn't hold:** weak wording. "Recorded" names no file, so a guess read as a fact.
- **Would a rule have caught it?** only if enforced differently: a sentence that says "recorded" cites the file.
- **Enforcement home if changed:** skill (a pre-commit item); the CLAUDE.md mentions of the missing directory go through
  improve-rules, not this PR.

## 2026-12-03 — "Not killed, by design" stood on a reason nobody ran
- **What happened:** PR #16 kept four surviving mutants (the checks that stop a superseded Mosyle read from writing) as
  "not killed, by design", because "a cancelled request the stub releases throws first, so a stub can't reach the window".
  A review on 2026-11-18 ran it: the stub answers a cancelled request, and all four die once the superseded read answers
  last (failure-log 2026-12-03, "a guard called unreachable was never tried").
- **Invariant in force:** #5, "a branch no stub can reach is untested"; `pre-commit` item 14 (a guard without a test and a
  stub switch is a finding).
- **Why it didn't hold:** weak wording. Item 14 lets a survivor be called equivalent "with the reason"; the reason was a
  sentence from the review, accepted in the PR description, and no test or script stood behind it.
- **Would a rule have caught it?** only if enforced differently: a survivor kept "by design" names the test or the script
  that shows the window can't be reached, and is listed in the area's runbook, not only in the PR.
- **Enforcement home if changed:** skill (`pre-commit` item 14), with the runbook's "not driven" list as the backstop.

## 2026-12-03 — A deviation was recorded in a comment, where invariant 6 asks for a golden
- **What happened:** PR #16 ported three Mosyle reports that read a version or a date that isn't a string by its text,
  where abapit merged the rows or raised. The code said "a recorded deviation, no golden holds one" and the PR said "the
  deviations are recorded in the code". A review on 2026-11-18 found it and the three cases were added
  (failure-log 2026-12-03, "a deviation recorded in a comment, not in a golden").
- **Invariant in force:** #6, "the fixture holds the corrected expectation and abapit's output beside it, and a test keeps
  that deviation list short"; `pre-commit` item 7.
- **Why it didn't hold:** wrong layer. The rule lives in a skill and a review; a comment satisfied the author and the
  reviewer did not ask for the case.
- **Would a rule have caught it?** only if enforced differently: a tripwire that fails when a source file says
  "deviation" for a function whose golden cases hold no `abapit` field.
- **Enforcement home if changed:** tripwire test (backstop); until then `pre-commit` item 7 as worded.

## 2026-12-03 — A commit said each fix had a test; two fixes lived where no test reads
- **What happened:** 3703c5f (PR #17) says its fixes come "each with a test that fails when undone", and its
  failure-log entry says the same. The seventeen changes its mutant run undid, all in the screen models' package,
  did. Two fixes were one line each in a view, and the app target has no tests. baa84f9 (PR #6, a `fix:`)
  changed the Devices sort and the Activation Lock holder's words in the app target with no test and no
  failure-log entry. Both are in failure-log 2026-12-03, "a commit said each fix had a test".
- **Invariant in force:** none numbered: the `post-failure` skill's step 2 (the reproduction becomes the
  regression test) and `pre-commit` item 13 ("fix each real finding with a test").
- **Why it didn't hold:** not covered as a check. The mutant run listed 17 mutants by name, and nothing compared
  that list with the commit's list of fixes. A fix in a view can't fail a package test, so it fell out of the
  count unseen.
- **Would a rule have caught it?** yes, if stated: the commit body names the test beside each fix, and "each" is
  said only when every fix has its line.
- **Enforcement home if changed:** skill (`pre-commit` item 13, changed with this entry) and tripwire tests
  (`ViewWiringTests` for a view's wiring; logic moves to a screen model, as `DeviceDetailModel.lockHolder` did).

## 2026-12-03 — Three goldens had no reader, and nothing could see a golden edited by hand
- **What happened:** a review on 2026-11-18 found `assign_plan.json`, `blueprint_relationship.json` and `diff.json`,
  and three of `reports.json`'s eleven functions (`coverage_report`, `fleet_age_report`, `item_label`), read by no
  test. Their phases (3, 4 and 5) weren't built, and only the plan's words ("golden parity") tied a phase to its
  golden. Since then tests have started to read `diff`, `coverage_report` and `fleet_age_report`; `assign_plan`,
  `blueprint_relationship` still await their phases, and `ItemLabelParityTests` now reads `item_label`
  ([PR #80](https://github.com/goetchstone/swiftabapit/pull/80)). No test read a golden's `abapit` pin, and CI has no abapit checkout, so a golden edited by hand under
  its header would pass. Regenerated that day from abapit at the pin, every file came out byte for byte: none
  had been edited.
- **Invariant in force:** #6 (parity is a test). Its home names `ParityTests`; no suite has that name (the parity
  suites are named for what they port).
- **Why it didn't hold:** not covered. The invariant holds a ported behaviour to its golden. Nothing held a
  golden to a test, or to the generator.
- **Would a rule have caught it?** only if enforced differently: a tripwire that lists every golden with its
  reader or its phase, and a regeneration that someone other than the author repeats.
- **Enforcement home if changed:** tripwire test (`GoldenTests`, added with this entry) and skill (`pre-commit`
  item 8: the regeneration shown in the PR). For `improve-rules`: invariant 6's home should name suites that
  exist. For the operator: whether CI should regenerate the goldens from abapit at the pin, which would install
  abapit's Python dependencies in CI.

## 2026-11-28 — The export denylist read a column's name, not the keys inside its value
- **What happened:** a review found a sensitive key inside a listed column's object or list value written to the CSV unchecked
  ([failure log](failure-log/2026-11-28-a-listed-column-carried-keys-nobody-listed.md)). The 2026-11-11 entry's "next to hold" lists were
  not yet held, nor were the Mosyle device adapter or Apple's `phoneNumbers` and `roleOuList`.
- **Invariant in force:** #11 (an export is an allowlist, with a denylist as the second defence).
- **Why it didn't hold:** wrong layer: the allowlists and the denylist read top-level key names.
- **Would a rule have caught it?** Only if enforced differently: every allowlisted adapter's and export's canary test also puts a
  container holding a canary under a listed key.
- **Enforcement home if changed:** tripwire test. `aSensitiveKeyInsideACellIsWithheld` and `aSensitiveKeyNestedUnderAListedFieldIsWithheld`
  hold the denylist inside a cell. Still open: scalar-only device, user and group adapters with generated parity cases, and cutting
  `phoneNumbers` and `roleOuList` items to their documented keys.

## 2026-11-28 — A review's "could not check" list had no home, and a race fix was tested in one order
- **What happened:** PR #17's credential reviewer listed an unverified Keychain race under "What I could not check". The
  PR body, the failure-log entry and the runbook carried its findings and not that list. A later re-read found
  that the nearest order a test can drive is a real defect: a removal that finishes after a save left the save's
  credentials behind (failure-log 2026-11-28, "a removal that finished after an edit left the edit's credentials
  behind"). The fix for the review's M2 had been tested with the removal finishing first only.
- **Invariant in force:** none — new shape. `pre-commit` item 13 ("fix each real finding with a test") and `end-of-session`
  item 5 ("deferred work is written in the PR") come nearest.
- **Why it didn't hold:** not covered. What a reviewer could not check is neither a finding to fix nor work the session
  deferred, so neither rule names it.
- **Would a rule have caught it?** yes but unworded: what a reviewer could not check goes into the PR's live checks or the
  area's runbook, in the reviewer's words; and a fix for a race gets a test for each side finishing last.
- **Enforcement home if changed:** skill (`pre-commit` item 13 and the review brief).

## 2026-11-18 — Invariant 4's home tested a helper, not the transport that uses it
- **What happened:** a review unhooked the redirect delegate, removed both body caps and loosened every session setting
  in `Transport.swift`; every test passed (failure-log 2026-11-18, "the transport's protections were held by no test").
- **Invariant in force:** #4 (a redirect elsewhere is refused) and #7 (a bounded body).
- **Why it didn't hold:** wrong layer. Its home is `HTTPCoreTests`, which at f3249c1 tested only a pure helper, and
  since then calls the delegate method on a task never resumed, not its wiring to the session; every other test sends
  through a stub, whose cap is its own.
- **Would a rule have caught it?** only if enforced differently: where the stub stands in for a file, that file's
  protections are held as text (`TransportShapeTests`, added with this entry), and the stub's copy is named a copy.
- **Enforcement home if changed:** tripwire test (`SourceScanTests`' `TransportShapeTests`). Invariant 4's home line
  should name it: an `improve-rules` edit, not made here.

## 2026-11-18 — Invariant 3's home held the Vault's logic, not the Keychain's protections
- **What happened:** a review dropped `.userPresence`, widened the accessibility class and sent all five queries to the
  file-based Keychain in `KeychainStore.swift`; every test passed (failure-log 2026-11-18, "the Keychain's protections
  were held by no test").
- **Invariant in force:** #3 (secrets live only in the Keychain: data-protection, this device only, user presence).
- **Why it didn't hold:** wrong layer. Its home is `VaultTests`, which run on `MemoryStore`; an ad-hoc build can't reach
  the data-protection Keychain, so no offline test runs `KeychainStore`, and the home line didn't say so.
- **Would a rule have caught it?** only if enforced differently: a home that can't run the code it names holds the
  text (`KeychainShapeTests`, added with this entry) and says what only the operator's team-build spike proves.
- **Enforcement home if changed:** tripwire test (`SourceScanTests`' `KeychainShapeTests`). Invariant 3's home line
  should name it: an `improve-rules` edit, not made here.

## 2026-11-18 — Invariant 4's hosts were held by lists of the routes someone had already found
- **What happened:** a review's probes (a stream pair, a name lookup, a BSD socket, an `AsyncImage`, `NSWorkspace`, and
  `URLSession` in a second source folder) built into Release with every test and the gate green (failure-log
  2026-11-18, "a probe reached a host past every gate").
- **Invariant in force:** #4 (outbound HTTPS only to the five allowlisted hosts).
- **Why it didn't hold:** wrong layer for part of it. `HTTPCore` holds the hosts for requests that go through it; for
  everything else the homes are name lists, and the Release gate read listener imports only. Nothing held which
  folders Xcode compiles.
- **Would a rule have caught it?** only if enforced differently: the binary's imports are read for outbound routes as
  they are for listeners, and the project file is held like the package manifest.
- **Enforcement home if changed:** tripwire tests (`RouteTests.nothingReachesAHostAnotherWay`,
  `TreeTests.theProjectCompilesOnlyTheAppFolder`) and `scripts/check_app.sh`. Invariant 4's home line could say the
  lists are lists: an `improve-rules` edit, not made here.

## 2026-12-02 — A golden pinned a function the app never calls
- **What happened:** failure-log 2026-12-02, "The golden held a key the client never called": the Mosyle device dedupe had two implementations. The golden held the adapter's; the app ran the client's, which failed four of the golden's twelve cases.
- **Invariant in force:** #6 (parity is a test).
- **Why it didn't hold:** wrong layer. The parity test called a pure function directly, and nothing checked that the app's path calls that function.
- **Would a rule have caught it?** only if enforced differently: a golden for behaviour the app reaches through a client is also run through that client and its stub, and a runbook's "is to switch" is a plan Status item.
- **Enforcement home if changed:** tripwire test (`theClientDeduplicatesAsTheGoldenDoes`); skill (`pre-commit` item 7).

## 2026-11-12 — A convenience met a rule that hid it
- **What happened:** PR #18's review (failure-log 2026-11-12, "an org joined a client nobody could see"): "a new org joins
  the active client when it has room" and "no client UI with one client" each made sense. Together, a second customer's org
  joined the first customer's client, unseen and impossible to undo, breaking "no view mixes clients".
- **Invariant in force:** none numbered. The operator's client rule (plan §8.0, "Clients"); defect 17 ("the operator picks
  the paired org").
- **Why it didn't hold:** not covered. Each rule was tested alone, with one customer's orgs.
- **Would a rule have caught it?** yes, if stated: anything the app decides for the operator (placing an org, pairing,
  choosing a default) is tested with two customers' data, and against what the screen shows at that moment. If the screen
  hides the choice, the app doesn't make it.
- **Enforcement home if changed:** skill (the review brief and `pre-commit` item 12), with the two-customer test as the
  tripwire (`anAddedOrgIsReadWithAnotherOnlyOnceMoved`).

## 2026-11-12 — A mutant run counted a compile error as a kill
- **What happened:** PR #17's fix mutants first reported 17 of 17 killed. A test added after the scratch copy was last
  built didn't compile (a nested `#require`), so every mutant "failed" before any test ran. The runner read any non-zero
  exit as a kill. The rerun, after a green control run and with compile errors told apart, killed all 17 for real.
- **Invariant in force:** none: the `pre-commit` skill's item 14 (mutants run by a script that restores each file).
- **Why it didn't hold:** not covered. Item 14 asks for a restoring script, not for a control run, and not for the script to
  tell a kill from a build that never ran the tests.
- **Would a rule have caught it?** yes, if stated: a mutant run starts with the unmutated copy green, and counts a kill only
  when a test fails (`✘`), never on a compile error.
- **Enforcement home if changed:** skill (`pre-commit` item 14), with the PR's runner (`edfix.py` shape) as the pattern.

## 2026-11-11 — An allowlist of keys trusted the values under them
- **What happened:** step 3's review (failure-log 2026-11-11, "a guessed field kept a value of any shape"): the Mosyle
  adapters for records no source shows kept a field on their list whatever its value. An object under `action` went to the
  CSV whole, its nested secret with it, and nothing named it.
- **Invariant in force:** #11 (sensitive fields never leave the app; the Mosyle adapter and CSV export are allowlists).
- **Why it didn't hold:** wrong layer. #11 is enforced by key: the allowlists, `isSensitive`, the canaries under keys not on
  a list. A key on the list was trusted to hold a scalar, and `CSV.cell` writes a container as JSON. The same lesson as the
  entry below, one level down: list what is shown, at every level, the value's shape included.
- **Would a rule have caught it?** only if enforced differently: every allowlisted adapter's canary test also puts a
  container holding a canary under a listed key, and asserts the CSV and the screen never carry it.
- **Enforcement home if changed:** tripwire test (`aContainerInAGuessedFieldIsNamedNeverExported` holds the two adapters
  that guess; Phase 7a's user and group lists, which keep a listed raw field as sent, are the next to hold).

## 2026-11-11 — A withheld copy listed what it hid
- **What happened:** `contract-2.8`'s review (failure-log 2026-11-11, "a withheld copy that withheld only what it knew"):
  `WebhookDelivery`'s withheld copy hid `request` and `response` and showed every other attribute as Apple sent it, a
  token quoted in `errorMessage` included, while `Webhook` beside it withheld everything it didn't read. The audit mask
  hid a URL only under a key named for one, one level deep. And the URL mask hid the path so well that a repointed
  webhook showed no change.
- **Invariant in force:** #11 (sensitive fields never leave the app).
- **Why it didn't hold:** wrong layer, again. RULE-FEEDBACK 2026-11-03 ("list the parts kept") was applied to a URL and
  not to the object around it; #11's home (`RedactionTests`, the CSV allowlist) has no rule for a view's withheld copy,
  so each view chose its own shape, and its canaries sat only where its author knew to hide.
- **Would a rule have caught it?** only if enforced differently: a tripwire over every `ResourceView` with an `asSent`
  (or a withheld copy) that feeds it a resource with a canary under an attribute, and a nested key, no contract names,
  and asserts no public value, description, dump or mirror holds it. And for a mask, a test that two different secrets
  mask to two different texts, so a mask that hides the very thing a reader compares fails.
- **Enforcement home if changed:** tripwire test in `AppleModelsTests` over the views that hold `asSent` (two today);
  the `pre-commit` skill's item 10 could say "a withheld copy lists what it shows".

## 2026-11-11 — A read with no screen had no place for its probe
- **What happened:** Business 2.8's webhook reads are Business-only and refusable by role, so by the pattern they want a
  read probe and `.notInScope`. Both hang on `AppleSection`, and `NavigationTests` holds every section to a sidebar screen
  that shows it ("none is left without a screen"). The phase builds the reads with no screen (plan §8.0), so the webhooks
  got their own `AppleAPIError.webhooksNotInScope` and no probe; the pass's `webhooks` line says `forbidden` instead.
- **Invariant in force:** #8 ("a section a probe found forbidden says 'your role can't read this'").
- **Why it didn't hold cleanly:** not a failure; a strain. `AppleSection` is three things at once (a navigation
  section, a probe, the School gate's name), and a read that is only the third has nowhere to go. The tripwire did its job:
  it stopped a section with no screen.
- **Would a rule have caught it?** no rule was broken. If more reads arrive ahead of their screens (the Mosyle ones, the
  change feed), the School gate could take a read's own name and the probe list follow the reads rather than the sidebar.
- **Enforcement home if changed:** the `NavigationTests` tripwire stays; a split would move `notInScope`'s argument off
  `AppleSection` (one edit in AbapitKit, one in `LoadState(after:)`), for the operator to decide with the webhook screen.

## 2026-11-03 — The screens were reviewed before they were ever drawn
- **What happened:** Phase 2b's five screens went through one review and three verifier rounds, all on `swift test` and
  builds. CI's snapshot run, the only thing that renders App/, first ran when PR 12 opened. It found:
  - Activity crashing the app in AppKit's constraint passes;
  - the Apple MDM and People tables wider than the window;
  - a trap in the narrow People inspector.

  The merge report had flagged the snapshots as unproven. See failure-log 2026-10-31.
- **Invariant in force:** none: new shape (a view's layout has no test but the snapshot run).
- **Why it didn't hold:** wrong layer. Agents may not run `scripts/screenshots.sh`, because it launches the app, so the
  only renderer is CI, and CI ran last.
- **Would a rule have caught it?** Only if enforced differently: push the branch as a draft PR once the units merge, so
  CI's snapshots run beside the review rather than after it. Separately, hold a table's default columns to the
  width the smallest window was shown to fit (the Devices table's 530 pt of minimums).
- **Enforcement home if changed:** skill (soft): the phase brief's merge step opens the draft PR. Tripwire: the
  snapshot harness's edge check already fails a table that outgrows the window.

## 2026-11-03 — A credential mask found shape by shape
- **What happened:** Phase 2b's package-location mask (`ContentWords.location`, `addresses(in:)`) leaked a new shape in each
  of four rounds: the review's (`://` in a query, `//user:pw@`), round 1's (a label or an outer scheme glued before the
  address), round 2's (an address in a path, a blank in a password), round 3's (one slash, a backslash or none after an
  inner scheme; a blank in a query, a fragment or a parameter; a second address; a description's in the packages CSV,
  invariant 11). Each round's tests named the shapes that round had found, and the next verifier found the one beside them
  (failure-log 2026-10-31, "a whole-section lock outlived the per-list models", verifier round 3).
- **Invariant in force:** #11 (sensitive fields never leave the app; CSV export is an allowlist).
- **Why it didn't hold:** the wrong layer. #11 is held by `RedactionTests` and an allowlist of columns, which suits a field
  that is a secret; a free-text field that may hold one inside an address needs a parser, and a hand parser's tests are
  only the shapes its author thought of. RULE-FEEDBACK 2026-10-16's lesson (the author mutates within the shape they
  already check), at the level of inputs rather than mutants.
- **Would a rule have caught it?** only if enforced differently: a generated test over a small grammar of addresses (a
  label or an outer scheme or none; a scheme with `://`, `:/`, `:\`, `:` or none; a canary in the user, the password, a
  parameter, the query and the fragment; nested in a path or after a `,`; a blank at each position) asserting the canary
  never survives `location`, and never `addresses(in:)` for the shapes it claims, the Not caught list being the grammar's
  stated holes.
- **Enforcement home if changed:** tripwire test (a seeded generator in `ContentTests`, or the libFuzzer target if
  `ContentWords` moves to a pure module); the `pre-commit` skill's item 14 could name "a parser of operator or API text
  that masks a secret: a generated canary test, not a list of cases".

## 2026-10-31 — A state a fix added was checked only after the reads settled
- **What happened:** Phase 2b review L9's fix had `AppleMDMModel.pause()` mark the details not read yet "Not read". Coming
  back read them without marking them back, so for the whole read every row said "Not read", the note said the read had
  stopped when the screen was left, and Export was on and wrote "Not read" for devices being read (verifier round 2's
  medium; failure-log 2026-10-31, "a whole-section lock outlived the per-list models"). Six pause and resume tests passed:
  each waited for the reads to settle, then asserted the end.
- **Invariant in force:** #8 (stale or truncated data is never silent) and #7 (a sweep is cancellable).
- **Why it didn't hold:** not covered as a check. The entry below ("a fix that made a read stricter made a new silence")
  asks where each new nil is said; a new state needs the same question for each way out of it, and a test that only waits
  for `readsFinished` sees the state after the read, never during it.
- **Would a rule have caught it?** yes, if stated as a check: a state a fix adds is asserted at each way out of it, and a
  screen-model test of a read asserts what the screen says while the read is held at the gate, not only once it settles.
- **Enforcement home if changed:** skill (`pre-commit` item 12: "for each new state, which call leaves it, and what does
  the screen say while that call's read is held?") and the review brief.

## 2026-10-31 — A whole-section gate outlived the per-list models below it
- **What happened:** Phase 2b's review (M1) found one refused probe (users, apps) locked all of People or Content, though
  2b had built and tested those models to show the readable lists beside the refused one; the screen never showed it
  (failure-log 2026-10-31, "a whole-section lock outlived the per-list models"). A test pinned the lock's one-probe table
  as a constant, so it held the old shape in place.
- **Invariant in force:** #8 ("a section a probe found forbidden says 'your role can't read this'").
- **Why it didn't hold:** weak wording and the wrong layer. #8 names a section and a probe, one each, which was true when a
  section was one list; once a section is several panels, "the section's probe" reads as one of them, and the gate sat in
  the view's composition while the per-list behaviour sat in the models, each half tested alone.
- **Would a rule have caught it?** only if worded differently: "a screen is locked only when every read it shows was
  refused; otherwise each refused panel says so itself", and a gate is tested over the reads it gates, not as a table.
- **Enforcement home if changed:** tripwire test (`NavigationTests` over `SidebarItem.reads`, as now); the `improve-rules`
  pass could reword #8's clause; and the `pre-commit` skill's screen item could ask of a split model: "what gates sit above
  it, and are they re-derived from the same reads?"

## 2026-10-31 — A fix that made a read stricter made a new silence
- **What happened:** Phase 2a review L6 gave every view one strict list reader: a list holding an item of another type
  reads nil. Its test asserted the nil. In the acceptance pass the nil read as no items, so a service's families list
  holding a number printed `mdmServers: ok, 1 item`, where Phase 1's lenient reader had named `GLASSES` (verifier round 3
  of the fixes; failure-log 2026-10-30, "a lenient read pinned by a test, and a secret held by a doc comment").
- **Invariant in force:** #8 (never silent).
- **Why it didn't hold:** the entry below says a test asserting nil for an odd shape asserts the shape is said, and it
  was read as a rule for the read being fixed, not for the new nils a fix makes. A stricter read moves the silence: what
  the old read showed, the new one drops.
- **Would a rule have caught it?** yes, the existing one, applied to the fix's own diff: every new nil is said
  (`misreadLists` now, said with a count by the pass). The same held for `==`: round 2 wrote one for
  `CustomSettingsValues`, and `Configuration` would have got Swift's the day it was made `Equatable`.
- **Enforcement home if changed:** the `pre-commit` skill's review step could ask of a fix: "which values now read nil,
  and where is each said?"

## 2026-10-30 — Holding a declaration's modifier didn't hold what reads it
- **What happened:** Phase 2a's verifier round 2 added `public var rawText: String? { configurationProfile }` and
  `public extension Configuration { var sent: Resource { received } }` to AbapitKit: every test in both packages stayed
  green, though round 1's `whatHoldsTheRawProfileStaysPackage` pinned the three declarations' `package` level (the entry
  below). `package` keeps the raw profile from the app, and any AbapitKit module can still hand it out under a new
  public name (failure-log 2026-10-30, "a lenient read pinned by a test, and a secret held by a doc comment").
- **Invariant in force:** #11 (sensitive fields never leave).
- **Why it didn't hold:** the entry below proposed pinning each held declaration's modifier, and that is half the
  boundary: the other half is every public declaration that reads the held value, which the compiler doesn't check.
- **Would a rule have caught it?** only if enforced differently: a value an invariant holds at `package` names its
  readers in a test (`BoundaryTests.onlyTheListedLinesReadTheRawProfile` lists every AbapitKit line that names the raw
  profile) and its stored layout (`whatAConfigurationStoresIsTheTwoCopies`: a new stored copy names neither). And a
  type holding a secret writes its own `==`: Swift's compared the raw profile, an oracle for a guessed secret.
- **Enforcement home if changed:** tripwire test: the one scan the entry below proposes lists, for each held
  declaration, its modifier and every line that reads it (`Secret.bytes` and `Columns.init` too).

## 2026-10-30 — "The compiler holds it" held only while a modifier did, and no test held the modifier
- **What happened:** Phase 2a's verifier round 1 widened `Configuration.received`, `CustomSettingsValues.received` and
  `.configurationProfile` to `public`, one at a time: `scripts/test.sh` stayed green in both packages. Only the app-side
  name scan stood behind the claim, from the M2 fix just before, that the compiler holds the raw profile (failure-log
  2026-10-30, "a lenient read pinned by a test, and a secret held by a doc comment").
- **Invariant in force:** #11 (sensitive fields never leave), and #3's `Secret`'s `package` bytes the same way.
- **Why it didn't hold:** the access level is the enforcement, and nothing tests it: a mutant of one word passes
  everything. `Secret.bytes` and `ExportPolicy.Columns.init` rest on a modifier too, and no test in the packages pins
  either (`noBuildSettingOpensThePackageBoundary` refuses a flag that would open them, not a widened declaration).
- **Would a rule have caught it?** only if enforced differently: an invariant whose home is "the compiler" names a
  test that pins the modifiers it depends on, as `BoundaryTests.whatHoldsTheRawProfileStaysPackage` now does for the
  raw profile (a widening and a move into a `public extension` both fail it).
- **Enforcement home if changed:** tripwire test: one source scan listing each `package` or `internal` declaration an
  invariant's home names (`Secret.bytes`, `Columns.init`, the raw profile, later `WriteTicket.init`), each held at that
  level and only that.
- **Resolved** https://github.com/goetchstone/swiftabapit/pull/70: held by source scans, not by the compiler. They read a
  declaration across blanks and line breaks and list its modifiers, list the lines that read or call what hands out a
  secret, and list the protocols, extensions and `typealias`es that could widen it:
  `BoundaryTests.whatReadsASecretStaysPackage` (every `let`, `var` and `func` named for reading a secret in the Vault module
  with its modifiers; every protocol and extension of the module; every extension of, and no alias for, a type that holds a
  secret), `onlyTheListedLinesReadASecretsBytes` (every line that reads a `Secret`'s bytes), `onlyTheListedLinesCallACredentialHeader`
  and `DebugOnlyTests.noCredentialHeaderIsHandedOutsideThePackage` (the token headers), `whatMakesExportColumnsStaysInternal`
  and `exportColumnsHaveOnlyTheirOneInternalMaker` (the `Columns` initializer, the type's whole declaration, no extension, no
  alias), `aSecretHasNoWayToPrintOrEncodeItsBytes` (no `Encodable`, `Decodable` or `Hashable`, nothing printed). They catch
  accidental widening and the evasions a review found, not a determined author; review is the second line. Outside the
  pin: a `Mirror` or an unsafe cast, a generic declaration that reaches a secret through a type parameter, `Vault.signForSpike`
  (`#if DEBUG`, the spike org's throwaway key only), `WriteTicket.init` (joins when Phase 4 adds it), and a call of
  `Columns`'s initializer on a line that doesn't name `Columns` (`columns = .init(names)` in a Reports type): `Columns.init`
  stays internal, not `fileprivate`, because its lists sit in ten files of Reports and moving them is not a contained change; the
  scan holds that Reports names no `Decodable`, `Codable` or literal conformance.

## 2026-10-30 — A secret held by a doc comment, again: invariant 11 for a model, not only for CSV
- **What happened:** Phase 2a's review found a custom setting's plaintext profile public on `Configuration`'s resource,
  its custom settings' object and a blueprint's `included`; only "show it through `profileText`, never raw" kept it off a
  screen (M2; failure-log 2026-10-30, "a lenient read pinned by a test, and a secret held by a doc comment"). The same
  shape as CSV's every-key export (RULE-FEEDBACK 2026-10-16, below), one layer down.
- **Invariant in force:** #11 (sensitive fields never leave; CSV export is an allowlist).
- **Why it didn't hold:** wrong layer again. The fix for CSV moved the column list to the compiler, but the rule that
  made the leak possible, "a view keeps its resource and the inspector shows every attribute", applied to every view,
  and nothing asked which resources hold a secret.
- **Would a rule have caught it?** only if enforced differently: a view whose resource holds a secret hands out a
  copy with it withheld (as its `resource`, its description and its mirror) and keeps the raw at `package`, so the app
  can't name it. Fixed that way (`Configuration.received`), with a canary test through the stub.
- **Enforcement home if changed:** CLAUDE.md #11's home could name the compiler for models too (`Configuration.received`,
  `CustomSettingsValues.configurationProfile` are `package`) and `aCustomSettingsProfileReachesNoPublicValue`; and the
  `pre-commit` skill's item 10 could ask, for each new model, "does its resource hold a secret? then a canary test".

## 2026-10-30 — A test pinned a lenient read, so the silence had a test holding it in place
- **What happened:** an audit event whose named payload key missed read `payload == nil`, its fields uncounted, and the
  acceptance pass printed `ok`. `AuditEventTests` asserted `missing.payload == nil` (M1; the same failure-log entry).
  failure-log 2026-10-16 ("the mosyle stub agreed with the client") already said a lenient reading needs a source.
- **Invariant in force:** #10 (unknown keys are counted, shown raw) and #8 (never silent).
- **Why it didn't hold:** the lesson lived in a failure-log entry, not in a step anyone runs. A test that asserts what
  the code does for an odd shape, nil or empty, passes whether the odd shape is said or not, and then guards the silence
  against the fix.
- **Would a rule have caught it?** yes, if stated as a check: a test asserting nil, empty or "none" for a shape Apple
  doesn't document also asserts that the shape is said (counted as unknown, noted, or a status that isn't `ok`).
- **Enforcement home if changed:** skill (`pre-commit` item 12, "never silent": "a test of an odd shape's nil asserts
  its note too"), and the review brief.

## 2026-10-17 — A fix for invariant 8 made other data silent
- **What happened:** the first fix for Phase 1b's M3 loaded devices and services side by side, each with its own
  state, but only the Services screen showed the services' state. While they were read, or after a 403, Devices
  showed a blank Service column (read as unassigned) and Overview showed a Services tile of 0, an unassigned tile of
  0 and "every service has connected". Every guard in the services read could also be deleted with the tests green
  (failure-log 2026-10-16, "the screen models had no tests", verifier round 1).
- **Invariant in force:** #8, "stale or truncated data is never silent", home "screen-model tests".
- **Why it didn't hold:** the home now existed, but its tests followed the half of the code the review had named.
  A count or verdict built from a list nobody read whole looks the same as one built from a whole list.
- **Would a rule have caught it?** Only if enforced differently: pre-commit item 14's "a test per guard" was in
  force but not walked for the new half. A model-level rule would: a count shown to the operator is optional
  (`Int?`, a dash) unless the list it counts was read whole, so the type, not a reviewer, refuses the zero.
- **Enforcement home if changed:** skill (item 14: walk every guard of each new task, not only the named one).

## 2026-10-16 — Invariant 8 named a home that didn't exist
- **What happened:** Phase 1b's review found the screen models (`App/Models`) untested: an org switch kept the
  old org's rows, CSV and Find; a superseded load said "loaded" and saved its rate on the next org; one failing
  services read emptied the device list. Every mutant there survived (failure-log 2026-10-16, "the screen models
  had no tests").
- **Invariant in force:** #8, "stale or truncated data is never silent", home "screen-model tests".
- **Why it didn't hold:** the models lived in the app target, which `swift test` doesn't build, and no app test
  target existed, so the named home was empty and nothing said so.
- **Would a rule have caught it?** Only if enforced differently: a home an invariant names should be a test target
  that exists. The models are now `AppModels`, in their own package (`Packages/AbapitApp`, AbapitKit's public API only),
  with `AppModelsTests`.
- **Enforcement home if changed:** tripwire test (a check that every enforcement home CLAUDE.md names exists).

## 2026-10-16 — Invariant 11 names an enforcement home that doesn't exist
- **What happened:** Phase 1b's review found CSV export was a denylist (M2), and its verifier found the fix
  held only by convention: any caller could pass `Array(item.attributes.keys)` as the column list. Invariant
  11 names `RedactionTests` and `SourceScanTests` as its home; no `RedactionTests` exists, and no scan looks
  at CSV export. Fixed in `fix1b-reports`: `CSV.text` takes an `ExportPolicy.Columns` only Reports can make.
- **Invariant in force:** #11 (sensitive fields never leave; CSV export is an allowlist).
- **Why it didn't hold:** wrong layer: the wording was right, and the home named a test nobody wrote.
- **Would a rule have caught it?** only if enforced differently: by the compiler, as #1 is.
- **Enforcement home if changed:** CLAUDE.md #11's home becomes "the compiler (`ExportPolicy.Columns` has an
  internal init) and `ExportPolicyTests`", plus the Mosyle adapter's test when Phase 7 writes it.

## 2026-10-16 — A check that was never seen to fail
- **What happened:** Phase 1b's review got past the URLSession scan, the Release gate's debug-switch check
  and the `#if DEBUG` import check. Fixing them showed the gate's `nm` check had never run: a pipe under
  `pipefail` turned every match into "no match" (failure-log 2026-10-16, "the gate looked for what it could
  not see").
- **Invariant in force:** #4 (no listener; its scans) and plan §3.9 (no debug code in Release).
- **Why it didn't hold:** not covered as a check. Each check was written to find a shape, and none was run
  against something it must refuse. The stub entry below is the same lesson for stubs.
- **Would a rule have caught it?** yes, if stated as a check: every scan and gate has a test, or a recorded
  mutant run, that it fails. A scan gets a self-test of the spellings it must find. A binary gate is run on
  mutant builds made from a scratch copy.
- **Enforcement home if changed:** tripwire tests (`ScannerTests` for the scanner; `DebugOnlyTests`) and the
  `pre-commit` skill's item 13, which could add "show each new check failing once".

## 2026-10-16 — "Stubs fail like the APIs" was read as "refuse like the APIs"
- **What happened:** Phase 1a's strict stub refused every request Apple would refuse, and could not
  produce a dropped connection, a revoked account, a short-lived token or an oversized body. 13 of the
  reviewer's 14 mutants survived, and one header crashed the app (failure-log 2026-10-16, "the stub could
  not fail").
- **Invariant in force:** #5 (stubs fail like the APIs) and #7 (bounded).
- **Why it didn't hold:** wrong reading: the invariant's text covers it, but "strict" pulled the work toward
  validating requests. Bounds (#7) were written and never exercised, so they held only by inspection.
- **Would a rule have caught it?** yes, if stated as a check: every failure branch in a client has a stub
  switch that drives it, and a test that uses the switch.
- **Enforcement home if changed:** skill (`pre-commit`: "for each retry, refresh, cap and fallback in the
  diff, name the test that drives it") and the review brief. CLAUDE.md invariant 5 gains "and has a switch
  for each failure the client handles".

## 2026-10-16 — A check's own author picked its mutants, and the review broke eight checks
- **What happened:** Phase 0's checks each passed their author's mutants and fell to the reviewer's (failure-log
  2026-10-16, "the gate checked names, not values"): a sandbox entitlement of another type, a second
  executable, a computed manifest edge, a key attribute from the wrong class, a second example on a page.
- **Invariant in force:** #4 (no listener, sandbox on, exact entitlements) and #1 in spirit (Assist must not
  reach a write).
- **Why it didn't hold:** wrong layer for the mutants: "mutate the code by hand" is in CLAUDE.md, but the
  author mutates within the shape they already check.
- **Would a rule have caught it?** only if enforced differently: the adversarial review earned its cost here
  exactly as SwiftGamGui's PR #1 review did (nine defects in credential code). Keep it mandatory for every
  check, gate and hook, not only for feature code; ask it to attack the check's assumptions.
- **Enforcement home if changed:** skill (`pre-commit` item 13: the review attacks the checks too).
- **Not fixable alone:** a PR can edit its own gate and so its own `ci-ok`. With one maintainer, a CODEOWNERS
  review rule would block every merge. Left to the operator; meanwhile the reviewer is told to read any
  change to `.github/`, `scripts/check_*`, `Config/*.entitlements` and the graph lists first.

## 2026-10-16 — The editing tool decoded escapes into invisible characters, again, on day one
- **What happened:** writing `scripts/gen_fixtures.py`, the file-editing tool turned `\u00a0`, `\u2003`,
  `\u200b`, `\u3000`, `\u2028` and `\ufeff` in string literals into the characters themselves; writing the
  `pre-commit` skill, it did the same to the `\u200b` in the sentence warning about exactly this.
  `scripts/check_text.py` refused both before the first Phase 0 commit; they were re-escaped by a script
  and the goldens regenerated byte-identical. Same shape as SwiftGamGui RULE-FEEDBACK 2026-10-08.
  Writing this entry, the tool did it a third time, and `check_text.py` caught that too.
- **Invariant in force:** none numbered; the hygiene tripwire (`check_text.py`, local pre-commit, CI).
- **Why it didn't hold:** it did: the tripwire is the right home and caught it. Recorded because the
  recurrence rate is now two repos out of two.
- **Would a rule have caught it?** yes, and did (tripwire).
- **Enforcement home if changed:** none. A habit worth a line in `pre-commit`: write such characters
  through a script (`\N{...}` or `chr()`), never by hand in an edit.

## 2026-10-16 — The plan's module graph had Planners build a type its edges couldn't reach
- **What happened:** plan §3.2 has `Planners → {AppleModels, MosyleModels, JSONAPI}` build
  `WireOperation`, which §3.1 puts in `HTTPCore` (URLSession; not pure). Following both would either
  break the "pure modules import only Foundation" rule or make the dependency-edge test fail on day
  one. Phase 0 added a pure `Wire` module (`WireOperation`, `ReadRequest`, `Host`) that `Planners`,
  `HTTPCore` and `ChangeCore` share; `WriteTicket` and `send(_:ticket:)` stay in `HTTPCore`.
- **Invariant in force:** #1 (one write path) and #4 (the package graph).
- **Why it didn't hold:** not a rules problem: a plan inconsistency found by writing the graph test
  first.
- **Would a rule have caught it?** yes, and it did: the graph test is written before any module.
- **Enforcement home if changed:** none needed; `PackageGraphTests` holds the corrected graph.
