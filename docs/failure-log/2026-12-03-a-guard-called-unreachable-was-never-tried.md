# 2026-12-03 — A guard called unreachable was never tried, so four checks had no test

- **Symptom:** a review on 2026-11-18 took away, one at a time, the four checks in `MosyleModel` that stop a superseded
  read from writing (`start`'s cancel, `finish`'s check, the device page loop's check, the members' check; PR #16's
  mutants). The whole suite stayed green each time, twice. Without the cancel, changing the admin log's
  range while a read was out let the older range's entries replace the newer range's, with nothing said on screen
  (invariant 8).
- **Cause:** PR #16's review listed the four as branches no test drives and added "a stub hold can't reach the window
  these guard: a released, cancelled request throws". The PR kept them as "not killed, by design" on that sentence. It
  was wrong: `MosyleStub` answers a held request whether or not its task was cancelled. What no test could do was order
  two reads, because `holdRequests` held the newer read too.
- **Why not caught:** nobody ran the claim. `aSupersededReadWritesNothing` served both reads the same rows, so it could
  not tell which read wrote. The survivors were recorded in the PR description only, not in the runbook.
- **Fix:** tests only, no change to the app's code. `MosyleStub.holdNext` holds the next read and lets later ones
  through; four tests in `MosyleReviewTests` let the newer read land, release the older one and expect nothing to change (for
  the check after the page loop, the older read ends first and the test expects the list not to read as loaded). Each
  kills its mutant: the four named above and the one that removes the check after the page loop.
- **Prevention:** `docs/domains/mosyle.md` lists the checks still not driven. RULE-FEEDBACK 2026-12-03 asks that a
  survivor kept "by design" name the test or script behind its reason. Nothing enforces that yet.
