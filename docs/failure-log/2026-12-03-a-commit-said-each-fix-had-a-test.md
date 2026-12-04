# 2026-12-03 — A commit said each fix had a test, and four fixes in the app target had none

- **Symptom:** a review on 2026-11-18 read each fix commit's claim against its diff. 3703c5f (PR #17) says "each
  with a test that fails when undone". Two of its fixes had no test: Cancel is off while a Mosyle save runs
  (`App/Screens/MosyleOrgEditor.swift`), and a Test result goes when the Mosyle editor closes
  (`App/Screens/SettingsView.swift`). baa84f9 (PR #6, a `fix:`) made serials sort as text and put the Activation
  Lock holder in words, both in the app target, with no test and no entry here. Each of the four could be undone
  with every suite green.
- **Cause:** the four fixes were written where the code already was, in a view or the app target's model, and
  the app target has no tests. The mutant run behind "17 of 17" undid seventeen changes in the screen models'
  package and ran that package's tests; the sentence was written for every fix.
- **Why not caught:** nothing compares a commit's list of fixes with its list of tests, and the 2026-11-12
  entry's Fix field repeated the claim. The local `fix:` hook that asks for an entry did not run for baa84f9: no
  session's project folder was this repository, so its hooks never loaded.
- **Fix:** this PR. The lock holder's words moved to `DeviceDetailModel.lockHolder` (`DeviceWordsTests`). The
  Devices list's default order has `serialsSortAsTextNotAsNumbers`, and the Serial column's header sort
  (its lexical comparator) is held as code by `ViewWiringTests`, as are the two view-only fixes. One pin ties
  `saving` being set and cleared to `save()` itself, so a `defer { saving = false }` moved to another function
  fails it. Nine mutants, each killed by a named test, are listed in the PR. The 2026-11-12 entry
  carries a correction.
- **Prevention:** `pre-commit` item 13 asks for the test's name beside each fix. `ViewWiringTests` is a pin, not
  a test of behaviour: nothing here presses a button. A view's logic belongs in a screen model, where a test
  reaches it. Whether the Mosyle editor's saving state and Settings' Test results should move there is the
  operator's call: it changes the credential editor.
- **Known gap, left for later:** a Test still running can write its result after the Mosyle editor closes,
  because Settings' Test is not disabled while an edit sheet is open and its task writes `testResult` when it
  finishes. The Apple editor's sheet also doesn't clear `testResult` when it is dismissed. Neither is held by a
  test yet.
- **Closed 2026-12-04:** see "a Test result outlived the account it tested" (failure-log 2026-12-04).
