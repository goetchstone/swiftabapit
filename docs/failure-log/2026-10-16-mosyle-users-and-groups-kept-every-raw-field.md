# 2026-10-16 — Mosyle users and groups kept every raw field, and the conversions followed Swift where abapit follows Python

- **Symptom:** Phase 7a's adversarial review (snapshot `faca7c0`; its client-side findings are the entry "the Mosyle
  stub agreed with the client") found two things in the data conversions, both rated low. L1 (invariant 11):
  `MosyleAdapter.user` and `.group` passed every raw field through, as abapit did, so a password, a token or a bypass
  code sent on a user or a group would have reached its page and its CSV. L4: the goldens did not hold, and Swift did
  not match, the Python that abapit leans on: dates before 1582-10-15 (Foundation's Gregorian calendar is Julian
  there), `str()` of a float, an int, a list or a dict, `int()` and `str.isdigit()` on other scripts' digits and on
  whitespace, a compliance stamp of `13:00 PM` (which the generator's own spec accepted), and the device dedupe key.
  Found before PR #8 merged; no build holding these adapters had read a tenant.
- **Cause:** the adapters were ported as abapit wrote them, and abapit kept every raw key on a user and a group; the
  allowlist of invariant 11 had been applied to devices only. The conversions used Swift's `String`, calendar and
  number formatting where abapit's results are CPython's.
- **Why not caught:** parity (invariant 6) held users and groups to abapit's own output, so the golden agreed with the
  defect, and the goldens did not hold the conversion cases the review tried. The fix's verifiers then found that
  `MosyleParityTests.input`'s `#require` could never fail (it returned a doubly optional value), so an input Swift could
  not parse ran as nil and passed (`6f60edf`).
- **Fix:** branch `fix7a-parity`, in PR #8 (merged 2026-10-30): `fb79d4f` (the allowlists
  `MosyleAdapter.userAttributes` and `groupAttributes`, recorded in the golden as a deviation; the Python rules; 39
  mutants, all killed), `6f60edf` (verifier round 1: the typed `#require`, golden gaps, `Python.unicodeVersion`,
  `device_columns` pinned; 41 mutants, 40 killed, one equivalent), `980a5fa` (verifier round 2: the Logs sort by code
  points, more golden cases).
- **Prevention:** `MosyleParityTests` (`theUserAndGroupAllowlistsAreTheGoldens`,
  `noSecretGetsPastTheUserAndGroupAdapters`, `pythonStrAndTruthMatchTheGolden`, `devicesDeduplicateAsAbapitsSetDid`,
  `theDeviationsAreTheListedOnes`) and the Mosyle runbook's parity notes. The allowlists hold keys, not values:
  failure-log 2026-11-11 ("a guessed field kept a value of any shape") is the same lesson one level down. Not held:
  PR #8's body names two low mutants that survived round 2 (the Logs sort keyed by UTF-16 code units instead of code
  points; a group's raw allowlisted field overwriting the computed one), and both still pass every AbapitKit test (a review
  re-ran them on 2026-11-18, and again on 2026-12-04 at `a8cf189`, each with a green control first). Backfilled 2026-12-04: the three commits carried `no-failure-log:` and left this entry
  to the merge of the fix units, and PR #8's body said the survivors were listed in it; it was not written then.
