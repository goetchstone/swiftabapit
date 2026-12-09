# 2026-12-09 — A contract cited sources it had not read

- **Symptom:** a review on 2026-11-18 read `Contracts/mosyle/operations.json` against its sources (below).
  - The users row cited Mosyle's doc and its Postman collection for `page` and `page_size`. No Postman request sends
    either, and the captured part of the doc has no `/users` section.
  - The user-groups row cited them for `page_size`. The doc gives a fixed page length and names no `page_size`.
  - The custom attributes' answer was marked a guess, and the compliance filter's two values were credited to a
    third-party client. The doc shows both.
  - So the client read custom attributes under two list keys nobody had seen, the doc's `OS` field would have been
    named "a field this version doesn't read" on every live read, and the runbook queued settled facts as live checks.
- **Cause:** the contract was written from the plan's Appendix C, a one-line summary per operation with one confidence
  cell shared by two operations, and from a search that did not reach the doc itself. The doc is not public and is in
  no repo; the session that wrote the contract never had it.
- **Why not caught:** `MosyleContractTests` checks that each part names a known source, not that the source says it,
  and no test can while the doc is outside the repo. The review of step 3 read the code against the contract, never
  the contract against its sources.
- **Fix:** the contract rewritten from the doc, the Postman collection and the live record, each read; what no source
  settles is listed under a row's `unsettled`. The client reads custom attributes under `info` only, the adapter reads
  `OS`, and the stub and the demo answer as the doc shows. (https://github.com/goetchstone/swiftabapit/pull/99)
- **Prevention:**
  - `theDocsAnswerIsReadWithNothingLeftUnread`: the doc's shape reads with nothing unread, and a guessed list key is
    an error.
  - `add-api-operation` step 1: read the source itself, never the plan's summary of it; ask the operator for the
    current doc.
  - Still only a stub: no Mosyle read has run against a tenant.
