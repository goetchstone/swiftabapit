# 2026-12-04 — A Test result outlived the account it tested

- **Symptom:** Settings › Test on an Apple organization said "Connected: the key, the account and the network work."
  The line stayed under that organization after Edit… saved another client ID, key ID or key, until Settings closed or
  Test was pressed again: nothing had been read with the new account, and the line said it worked. A Test still reading
  when the Mosyle editor closed could also write its answer after the sheet had cleared the results. Found by a review;
  not seen on a live tenant.
- **Cause:** `SettingsView` kept the result in its own `@State` (`testResult`), keyed by org id. The Mosyle editor's
  sheet cleared it in `onDismiss` (PR 17, failure-log 2026-11-12); the Apple editor's sheet beside it did not, and a
  Test's task wrote its answer whenever it finished, whatever had been saved meanwhile. A review of this fix found a
  second cause. The Apple Test of the active org read with the shared client (`client(for:)`), whose token was in
  memory, so it could say "Connected" after a refused key write had left no key stored.
- **Why not caught:** `App/` has no test target, so nothing could hold a view's `@State`. PR 17's Mosyle half was one
  view line, later pinned as code by `ViewWiringTests`, not tested as behaviour. The gap was written down as a known
  gap in the 2026-12-03 entry ("a commit said each fix had a test").
- **Fix:** this PR. The result lives in `OrgsModel.testResults`, keyed by org id, and `OrgsModel.test(_:)` runs the
  Test; `SettingsView` only starts it and shows the result. `save`, `saveMosyle` and `remove` forget that org's result
  when they end, however they end: saved, refused by their checks, or failed part-way. A Test takes its org's
  `testEpoch(for:)` before it reads and records with it, so an answer is dropped if a save or a removal of that org
  ended after the Test started, including one that started while a save was inside its Keychain write. An Apple
  Test reads with a new client made from what the Keychain holds, as the Mosyle Test already did: the active org's
  shared client kept its token in memory, so after a refused key write had taken the stored key, a later Test still
  said "Connected". Closing either editor needs no `onDismiss` to be right. The operator decided where the result
  lives and when it is forgotten (2026-12-03). The new client for the Apple Test and the other details are the
  session's choices.
- **Prevention:** `TestResultTests` (fourteen tests, in `SaveTests.swift`). An Apple save, a Mosyle save, saves refused
  by their checks, refused credential writes and removals each forget the result. A Test answer is dropped when it
  was read before a save or a removal ended, or started during a Mosyle set write or an Apple key write. A Test in
  flight across an Apple or a Mosyle save records nothing. A Test after a refused key write that left no key doesn't
  say "Connected". Another org's save keeps this org's result. Each mutant in the PR is killed by a failing test. The
  memory store keeps the old Apple key when a key write is refused, while the real store has already deleted it after
  a refused add, so the test takes the key away itself. `ViewWiringTests` pins that the view keeps no dictionary of
  results and writes none. That is a pin, not a test of behaviour. The runbook's "what an await learned is saved for
  what it was read for" names the Test result (`docs/domains/apple-reads.md`).
