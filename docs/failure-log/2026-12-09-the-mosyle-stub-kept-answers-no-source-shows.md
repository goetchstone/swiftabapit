# 2026-12-09 — The Mosyle stub kept answers no source shows, and no test held them

- **Symptom:** a review on 2026-11-18 set `MosyleStub` beside Mosyle's sources. Seven of its answers were its own
  choice, and none was marked as such where a reader of the stub would look:
  - the login's body, the 405's body and the Logs Stream host's 401, where Mosyle's Postman collection and doc (the
    login's keys) and a recording made without credentials (the 405 and the Logs host's 401) show other shapes;
  - a user-group list with nothing to send answered an empty list, where the contract's row gives `USERGROUP_NOTFOUND`;
  - the admin log's `rows` was a number, where the row gives a string (fixed since, with the admin log's paging);
  - any `os` was taken, where the device list's and the custom attributes' rows list four values;
  - `rows` was always the overall total, which no source says.
  Changing the first six broke no test. A walk that stopped on a later page once its rows reached `rows` passed every
  Mosyle test, because the stub's `rows` was never the page's count. Since then the contract has recorded that live
  Mosyle answers a device-group list without `os` with HTTP 400 `MISSING_DATA` in an object response; the stub answered
  HTTP 200 in a list. Nothing reached a tenant: the client reads the status code, and `rows` only to log it or to say
  an admin log was cut.
- **Cause:** each answer was written from convention or before its source was read, and the runbook's "Assumed, check
  live" list named only some of them.
- **Why not caught:** `MosyleStubTests` held the stub's refusals, not its ordinary answers, and the walks only ever ran
  with `rows` as the total, so "the client never relies on `rows`" had no test behind it.
- **Fix:** this PR. Every stub answer follows its read's contract row (`USERGROUP_NOTFOUND`, the four platforms, the
  device groups' 400 and `rows_count`, `get_info`'s object `MISSING_DATA`, the lists' `page` and `page_size`), the
  recorded or documented shape where no row holds it (the login's `{UserID, email}`, the 405, the Logs host's 401), or
  is the stub's own choice marked assumed (check live) in the stub and the runbook. Info texts beside an end status are the
  stub's own, not Mosyle's. `rowsArePageCounts` and `endListsWithAnEmptyList` are the switches for the readings no
  source rules out.
- **Prevention:** `everyAnswerIsTheContractsOrAPinnedAssumption` and `rowsIsTheTotalOrThePagesCount`
  (`MosyleStubTests`), `noWalkTrustsRows` (`MosyleClientTests`) and `theLoginsEchoedEmailReachesNoErrorOrTheLog`
  (`MosyleCredentialTests`: the login's echoed email reaches no error or log), each change's mutant killed (listed in the PR).
  Still only a stub: the business host's 405, what each list sends past its end, what `rows` counts and
  whether device groups exist for visionOS are settled by the Phase 7 live check, not by these tests.
