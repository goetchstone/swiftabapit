# Domain: logs stream

**One line:** The app treats every Logs Stream read as consuming what it returns (seen live once; Mosyle's doc does not
say so): one drain task per org, each page committed to LogsStore before the next is asked for (plan §2.3 defect 4).

**Owns invariant(s):** #2, #7

**Enforcement home:** today the compiler alone: `MosyleRead.logsStream` is `package` and nothing outside the tests calls
it. The source scans for the drain arrive with the drain (below, "Proposed, not decided").

**Status:** not built (Phase 7b, after Phase 3's store). This runbook says what the sources say and what is open. Every
item marked "proposed, not decided" waits for the operator.

## Files
- `Packages/AbapitKit/Sources/Mosyle/MosyleRead.swift`: `logsStream(types:page:)`, the one builder (`package`), its
  body top-level (`LogType` and `page`, no `operation`; `RouteTests` holds that it has none), on the Logs host.
- `Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift`: a session with service `.logs` logs in on the Logs host with
  the Logs Stream token, the same login as the business host's.
- `Packages/AbapitKit/Sources/MosyleModels/Logs.swift`: `MosyleLogs.normalize`, abapit's per-type shapes flattened into
  one newest-first list, held to the parity golden (`MosyleParityTests`).
- `Packages/AbapitKit/Sources/TestSupport/MosyleStub.swift`: the Logs host checks the Logs token and JWT, then leaves the
  read itself unhandled (a test that sends one fails).
- Not written: `LogsDrain`, `LogsStore`.

## How it works
- Its own host and its own token; the login is the business host's (`/v1/login`, the JWT in a response header).
- `POST /v1/logsstream` with `LogType` (one or more of `zero_trust`, `action_logs`, `compliance`, `av`, `dns`) and
  `page` (`Contracts/mosyle/operations.json`, the `/v1/logsstream#` row).
- The answer is keyed by log type, and each type's block has its own `Page`, `ItensPerPage`, `TotalLogs`, `TotalPages`
  and `Logs`. `compliance` is keyed again by platform, `zero_trust` nests its block under `Events`, and `dns` may be a
  bare list. There is no total for the whole answer.
- A read consumes what it returns: seen live once (2026-06-18, by abapit: one read returned three events, the next two
  returned none). Mosyle's doc does not say so. The app treats every read as consuming (invariant 2).

## Invariants & failure history
- **#2**: the Logs Stream drains only from the drain task, never on view.
- **#7**: a drain is bounded by pages and time per run.
- abapit's defect 4 (plan §2.3): it read page 1 only, with no retry, so unread pages may have been lost.
- The plan's first end rule ("until `TotalLogs` is 0 or `TotalPages` is reached") read totals the answer has only per
  type; a drain built from it could stop while a type still had pages. A review found it before anything was built;
  the plan now proposes a per-type rule for the operator to settle.

## Gotchas / stub-lies traps
- **The totals are per type.** An end rule over "the" `TotalLogs` reads a key the answer doesn't have.
- **A retry can hide a lost page.** HTTPCore retries a transport failure; for a consuming read, an answer Mosyle sent
  and the app never received is gone, and the retry reads the next events as if nothing were missed.
- **Two consumers of one queue each lose the other's events.** Only one app may drain a tenant's Logs Stream.
- **The page size is unsettled**: Mosyle's text and its example disagree (the contract row's `unsettled`).
- **Whether a consumed page shifts the next is unknown.** Neither "*p* + 1 is the next unread page" nor "page 1 always
  is" may be assumed.
- **Whether a read removes only the page it returns, or every pending page, is unknown.**
- A stub that answers a Logs read and keeps what it returned would lie: the stub's Logs read, when it comes, removes
  what it returns.

## Proposed, not decided
For the operator to settle before the drain is built (plan Phase 7, "7b: open before it is built"):
- **The end rule**: a run ends when every requested type's block reports `TotalLogs` 0 or its `Page` has reached its
  `TotalPages` (an empty bare list counts as done), or at the page cap or the time budget, and the screen says which.
- **A lost answer**: the drain records a transport failure on a request it had sent, and the screen says a page may
  have been consumed and lost.
- **Tripwires that arrive with the drain**: a source scan that `logsStream(` has exactly one production caller, the
  drain; a stub Logs read that removes what it returns, with a switch for an answer the app never receives.

## Testing / live-verification status
- Offline: the normalizer (parity golden), the builder (`MosyleReadTests`, `RouteTests`) and the Logs login
  (`MosyleLoginTests`). Nothing drains offline: the drain isn't written.
- Live: nothing yet. A Logs Stream read on a live tenant is treated as destroying what it returns, so only the
  operator runs one.
- For the operator, before the first live drain:
  - Whether a read consumes only the page it returns or everything pending, and whether a consumed page shifts the
    next (plan Phase 7's "a drain on a live tenant loses no events across two pages").
  - The old Python app (abapit) may still drain the same Logs Stream queue until it is removed; its removal is the
    operator's step.

## To do common tasks here
- **Build the drain (Phase 7b)**: after Phase 3's store and the operator's answers above. Send through a `.logs`
  `MosyleSession`'s `read(_:)`, commit each page to `LogsStore` before asking for the next, and add the stub's Logs read
  with it.
