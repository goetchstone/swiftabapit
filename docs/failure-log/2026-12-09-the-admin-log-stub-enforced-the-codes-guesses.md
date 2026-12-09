# 2026-12-09 — The admin-log stub enforced the code's guesses

- **Symptom:** a review on 2026-11-18 read the `/adminlogs` read against Mosyle's doc, which the contract's
  `/v1/adminlogs` row cites.
  - The client sent the filter's dates as `YYYY-MM-DD`; the doc's are epoch seconds.
  - It sent no `page` and made one request; the doc says the log is not sent in one request. At most the first page
    was read, and whether the cut was said hung on what `rows` counts.
  - The adapter had no `action_date` among the sources of "when", so an entry shaped as the doc shows it had a blank
    date and `action_date` named as unread.
  - The stub took only `YYYY-MM-DD` and never paged, so every test was green: invariant 5 was broken for this read.
- **Cause:** the read was written before anyone re-read the doc; the session that wrote it searched the Postman
  collection and third-party clients, cited the doc through the plan's one-line summary, and listed the date format
  and the paging as live checks. The stub was then written from the same guesses, not from the contract row.
- **Why not caught:** nothing set the stub beside the contract row. A stub written from the code's own assumptions
  agrees with the code by construction.
- **Fix:** the request is the contract's (a top-level `page`, epoch seconds, all three strings); the log is paged to an
  empty page, a repeated page or the cap; the cap, or a repeat of a full page (a tenant that ignores `page`, where a
  missing or page-count `rows` would say nothing), marks the read `truncated` and the banner says so; "when" reads
  `action_date` first; the stub refuses a `YYYY-MM-DD` date and pages by `page`, and marks what it assumes.
- **Prevention:**
  - `theAnswerMosylesDocShowsIsRead`, `adminLogsAreReadToTheirLastPage`, `anAdminLogThatIgnoresThePageEndsAtTheRepeat`,
    `aFullRepeatedPageWithNoRowsIsSaidToBeCut`, `aShortRepeatedPageEndsTheLogQuietly`,
    `aStatusPastTheLastPageOfTheAdminLogIsAnError`, `theStubRefusesStep3sReadsAsMosyleWould` (a `YYYY-MM-DD` date is
    refused) and `theAdminLogIsReadWholeOrSaysItWasCut`.
  - The stub's admin-log comment and docs/domains/mosyle.md name each stub choice no source shows as assumed (check live).
  - Still only a stub: the admin log has never been read from a tenant. What it answers past its last page, what
    `rows` counts and whether its days are UTC's stay live checks.
