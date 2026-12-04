# 2026-12-04 — A Test result outlived the account it tested

- **Symptom:** Settings › Test on an Apple organization said "Connected: the key, the account and the network work."
  The line stayed under that organization after Edit… saved another client ID, key ID or key, until Settings closed or
  Test was pressed again: nothing had been read with the new account, and the line said it worked. A Test still reading
  when the Mosyle editor closed could also write its answer after the sheet had cleared the results. Found by a review;
  not seen on a live tenant.
- **Cause:** `SettingsView` kept the result in its own `@State` (`testResult`), keyed by org id. The Mosyle editor's
  sheet cleared it in `onDismiss` (PR 17, failure-log 2026-11-12); the Apple editor's sheet beside it did not, and a
  Test's task wrote its answer whenever it finished, whatever had been saved meanwhile.
- **Why not caught:** `App/` has no test target, so nothing could hold a view's `@State`. PR 17's Mosyle half was one
  view line, later pinned as code by `ViewWiringTests`, not tested as behaviour. The gap was written down as a known
  gap in the 2026-12-03 entry ("a commit said each fix had a test").
- **Fix:** this PR. The result lives in `OrgsModel.testResults`, keyed by org id. `save`, `saveMosyle` and `remove`
  forget that org's result when they end, however they end: saved, refused by their checks, or failed part-way (a
  refused credential write that took the stored set still leaves no "Connected"). A Test takes its org's
  `testEpoch(for:)` before it reads and records through `record(test:for:since:)`, which drops an answer taken before
  a save or a removal of that org ended. `SettingsView` keeps no copy, so closing either editor needs no `onDismiss` to
  be right. The operator's decision (2026-12-03); the rest of the design is the session's.
- **Prevention:** `TestResultTests` (eight tests, in `SaveTests.swift`): an Apple save, a Mosyle save, a refused save,
  a refused credential write and a removal each forget the result; an answer read before a save or a removal ended, or
  during a save, is dropped; another org's save keeps this org's result and its Test. Each mutant in the PR is killed
  by a failing test. `ViewWiringTests` pins that the view records through the model and keeps no `@State` copy; that
  is a pin, not a test of behaviour. The runbook's "what an await learned is saved for what it was read for" names
  the Test result (`docs/domains/apple-reads.md`).
