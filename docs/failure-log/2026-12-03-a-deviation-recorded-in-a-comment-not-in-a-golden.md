# 2026-12-03 — A deviation recorded in a comment, not in a golden

- **Symptom:** a review on 2026-11-18 found three places where the Mosyle reports differ from abapit on purpose and no
  golden held either side: a version sent as a number (`OSBreakdown`), a date that isn't a string (`MergedTimeline`) and a
  check-in that isn't a string (`StaleDevices`). Two comments said so themselves ("a recorded deviation, no golden holds
  one"). Three mutants that drop or rename such a value passed the whole suite.
- **Cause:** PR #16 ported the three reports with the corrected reading and wrote the deviation down in the code and
  in the PR description ("the deviations are recorded in the code"). Invariant 6 asks for the corrected expectation in
  the fixture with abapit's output beside it, and for a test that keeps the list short.
- **Why not caught:** every drawn and hand-written case for the three reports held strings or nothing, so no case reached
  the difference. The review of PR #16 did not ask where the deviation was held. No check compares the word "deviation"
  in the sources with the goldens' `abapit` fields.
- **Fix:** no change to the app's code. `scripts/gen_fixtures.py` gained one hand-written case for each report, with
  abapit's own outcome in `abapit` (a merged row, a `TypeError`, an `AttributeError`) and the corrected one in
  `expected`; `MosyleReportsParityTests` pins each list at one deviation. The three mutants now fail.
- **Prevention:** the tests' deviation pins, and RULE-FEEDBACK 2026-12-03. Nothing yet stops a new comment from claiming
  a deviation no golden holds.
