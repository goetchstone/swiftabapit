# Domain: mosyle

**One line:** Mosyle Business: the single-flight session, the envelope inside HTTP 200, device and people reads through an allowlisted adapter, lost-device actions (plan §3.5, Appendix C).

**Owns invariant(s):** #2, #3, #11

**Status:** Phase 7a (reads, models, the strict stub), then the build order's step 3 (plan §8.0): the three reads 7a lacked
(custom device attributes, a device group's members with the compliance filter, the admin log), Mosyle's screens, the
reconciliation and Device 360's Mosyle half. Lost-device actions are Phase 8; the Logs Stream drain and the snapshot
collectors follow Phase 3's store (`docs/domains/logs-stream.md`).

## Files
- `Sources/MosyleModels/`: `Envelope.swift` (status inside a 200, the malformed shapes, a list page's reading, `rows`
  as int or string), `Adapters.swift`
  (abapit's field maps as an allowlist), `Python.swift` (the truthiness, `str()` and `int()` the adapters lean on),
  `Logs.swift` (abapit's `normalize_logs`). Pure; held to `Tests/Fixtures/parity/mosyle.json`.
- `Sources/Mosyle/MosyleRead.swift`: every Mosyle read, by `path#operation`, on `MosyleRead.allowed`; each list's
  end-of-list statuses; `isAllowed`, the check made again as each request is sent.
- `Sources/Mosyle/MosyleSession.swift`: the login, and `read(_:)`, the only way a request carries it (the session is
  no `Authorizer`; its private `Login` is, made per read); `MosyleAPIError` and its words.
- `Sources/Mosyle/MosyleClient.swift`: devices per platform, users, groups, ping; paging, dedupe, the cap, the column
  fallback.
- `Sources/TestSupport/MosyleStub.swift`: the strict stub (Debug only), with its own device-column list.
- `Contracts/mosyle/operations.json`: every read on the allowlist, each request's and answer's parts with their sources
  (plan §3.10; `MosyleContractTests` holds it to `MosyleRead.allowed`).
- `Sources/Reports/{Reconcile,MosylePosture,Timeline,ExportMosyle}.swift`: abapit's `reconcile_enrollments`,
  `mosyle_os_breakdown`, `mosyle_stale_devices` and `device_timeline` (`MergedTimeline`), held to the reports golden; the
  Mosyle and reconciliation CSV columns. One listed deviation each for the last three (the golden's `abapit` field,
  failure-log 2026-12-03): a version or a date that isn't a string is read by its text, where abapit's Counter keyed
  `26` and `26.0` as one version, its timeline sort raised, and its `parse_iso` raised on such a check-in (here the
  device never checked in, and the value is kept as it came).
- `Packages/AbapitApp/Sources/AppModels/{MosyleModel,ReconciliationModel}.swift`, `DeviceDetailModel.mosyleSide`,
  `OrgsModel` (`mosyleOrg`, `mosyleUnavailable`, `mosyleClient`); `App/Screens/{MosyleView,ReconciliationView}.swift`;
  `TestSupport/DemoMosyle.swift`.
- Tests: `MosyleModelsTests` (parity); `MosyleTests`: `MosyleClientTests` and `MosyleSessionTests` (the happy paths),
  `MosyleFailureTests` (every failure the client handles), `MosyleLoginTests` (the login's failures, single flight, the
  Logs Stream's login), `MosyleStubTests` (the stub's own strictness), `MosyleReadTests` (the allowlist as values, the
  check before sending, the builders' trap as an exit test, the login's redaction); `RouteTests`
  (`everyMosyleReadIsOnTheAllowlist`, `nothingElseExtendsOrRenamesReadRequest`, `noRequestIsMadeOutsideTheBuilders`,
  `theRequestScansFindEverySpellingTheyKnow`, `onlyTheSessionCarriesAMosyleLogin`, `theMosyleStubDoesNotAskTheClient`,
  the request and exchange makers; `SwiftCode` reads a file as code for them).

## How it works
- **Login**: `POST /v1/login`, header `accessToken`, body `{email, password}`; the JWT comes back in the response's
  `Authorization` header. Every other request sends both `accessToken` and `Authorization: Bearer <jwt>`. The JWT's
  `exp` sets its life (at most 23 h; none, unreadable, or at or before now: 23 h), renewed 60 s early, or halfway
  through a life shorter than 2 min; PHP's fixed 1981 `Expires` header is ignored. One login at a time per org. A
  read logs in again once, whichever of a 401 or a 403 asks first, as abapit's single `relogged` did (its 7f118fc,
  "reworked against the official Business API docs": "re-login on 401/403"; its Logs Stream path calls a 403 "token
  expired"), dropping only the login the read's last attempt carried, so a late 401 or 403 for an older JWT keeps
  the new one. A second refusal is the error: `.unauthorized` after a 401, `.forbidden` after a 403 (Phase 7a review
  L5: the first fix didn't re-log on 403; round 3 of its verification: HTTPClient's 401 refresh and the 403 retry each
  logged in, up to three times for one read). A login answering 429 is `.rateLimited`, a 5xx `.server`, a 2xx without a
  token `.noToken`; only another refusal (a 3xx included) is `.login(status:)`, the one that names the credentials.
  A login is never retried. The Logs Stream logs in on its own host with its own token (`Service.logs`).
- **Reads are POSTs**, so the method can't tell a read from a write. A read is a `(path, operation)` on
  `MosyleRead.allowed`, and only `MosyleRead` builds one (`precondition`, held by an exit test, plus the source
  scans). The session checks each request as it will be sent (`MosyleSession.read`, through `MosyleRead.isAllowed`:
  a POST, no query, the body exactly as the builders serialize it, its `path#operation` on the list, the path's own
  host), before any login, so a `ReadRequest` made anywhere else in the package can't carry a write (`.notARead`,
  nothing sent). That holds however the request was spelt, because the session is no `Authorizer`: its login reaches
  `HTTPClient` only inside `read(_:)` (round 3 of the verification sent three forged writes, each past every scan,
  through `HTTPClient.read` with the session). Anything else Mosyle offers is a write, for ChangeCore in Phase 8.
- **The envelope**: the entry's `status` is the operation's (`response[0].status`, or `response.status` where
  `response` is an object); the top-level `"status": "OK"` comes on errors too. A list page is one of two answers,
  on every page: a list under the first of its keys that holds one (abapit's `_extract`; an empty list ends the
  walk), or **its own** end-of-list status (`MosyleRead.endOfList`, byte for byte) with no rows beside it. `OK` is
  no status. Any other status fails, **an unknown one, another list's end, a lower-case end and a write's success
  status (`COMMAND_SENT`) included** (defect 3: abapit read them as empty lists).
- **A malformed 200 is never an empty list** (Phase 7a review H2, and its verification): no `response`, a string or
  `null` `response`, an empty list, a first entry that isn't an object, a status that isn't a string, a row that
  isn't an object, a list key holding no list (`null`, a string, PHP's object-keyed array `{"0": …}`), an end status
  beside rows, or an entry with no list and no end status (beside an `OK` too, and past page 1 too: there 50 of 120
  users read as all of them) is `.malformed`. Only a code-shaped top-level `status` is shown, never Mosyle's text,
  and only a string `info`. The ping says "ok" only for a `devices` list or `DEVICES_NOTFOUND`.
- **Devices**: one platform at a time (`ios`, `mac`, `tvos`, `visionos`; `os` is required), `specific_columns` =
  the adapter's sources (defect 1: the bypass codes aren't asked for unless the column fallback below has had to
  ask for every column, and the adapter drops them whenever they are sent), deduplicated by abapit's key (the first
  truthy of serial and UDID, a number as well as a string, compared as Python's set compares: `1000`, `1e3` and
  `1000.0` are one key, `true` is `1`, a zero is no key; this is `MosyleAdapter.deviceKey`, held to the golden through the client by
  `MosyleFailureTests.theClientDeduplicatesAsTheGoldenDoes`). The stream sends no empty page.
- **The column fallback** (Phase 7a review H3). abapit sent only `os` and `page`.
  Mosyle's in-console doc lists 27 of the 33 names as `specific_columns` names. It does not list six, which came from
  third-party research: `enrollment_type`, `currentconsolemanageduser`, `imei`, `meid`, `date_enroll` and
  `date_checkin`. One refused name fails every device list: live, on 2026-11-19, the list asking the 33 answered HTTP 400
  (failure-log 2026-11-19). Answered live the same day, after PR #22: Mosyle refused `currentconsolemanageduser`, so the
  client no longer asks for it or tries it (`MosyleClient.refusedLive`; it asks 32, `askedColumns`) and tries the other
  five (`MosyleClient.undocumentedColumns`). The adapter still maps it, to `currentUser`, as it maps the documented
  `CurrentConsoleManagedUser`.
  - **Who decided what.** The operator decided, on 2026-11-19, what a refusal naming no column does: "we should go #2
    the documented then try them I think we want to figure it all". That is: ask for the documented columns, then try
    the undocumented ones to learn which Mosyle offers, and ask for every column only as the last resort. Everything
    else here is proposed, for the operator to confirm:
    - proposed by the implementing session: the 1 + 5 budget (1 + 6 until the live answer refused one column; the
      budget is computed from the list); trying on the page being read; not sending the request
      with all five added (it would resend a list Mosyle refused); asking for every column when Mosyle names every column
      asked for; starting the tries only from a page; keeping a try only for as many rows, or the same end; past the
      tries, asking again for the same columns when Mosyle names every one asked for;
    - proposed by the coordinating session: keeping the budget strict when a try is cancelled in flight; not asking for
      `currentconsolemanageduser` (seen refused live, 2026-11-19). The operator said "Yes, do it here" to the follow-up
      that offered it.
  - **A refusal** is `UNKNOWN_COLUMNS`, read the same inside a 2xx or with HTTP 400, in the envelope or bare. Its names are
    the strings under `unknown_columns` (the doc's answer) together with the words of `info`, as one set.
  - **Naming columns asked for:** the list is asked again without exactly those.
  - **Naming none:** the list is asked for the 27. The tries start only once Mosyle's answer to them reads as a page
    (rows, or the list's end); any other answer is the read's error, and the next read takes the tries up. Each of the
    five is then tried alone beside the columns Mosyle took, on that page. A column is kept only when Mosyle's answer
    reads as rows, as many as the page had, or as the end where the page was the end. A refusal refuses it; any other
    answer (another status, fewer or more rows, no rows where there were rows, rows where the page was the end) leaves it
    out untried, and the page stands as read. The request with all five added is the one just refused, so it is not sent again, nor is any list Mosyle
    refused. The answer is the last one Mosyle took.
  - **Every column** (no `specific_columns`) only when the documented columns themselves are refused unnamed, or every
    column asked for is named. Only the adapter's allowlist then keeps the bypass codes out, as it did for abapit.
  - **Bounded:** a refusal can bring at most six more requests per client (1 + 5). With none left, a refusal is the
    read's error, and a column not yet tried is left out and said:
    - naming some of the columns asked for (`MosyleAPIError.columnsRefused`): they are kept as refused, and a later read
      asks without them;
    - naming every column asked for (`.everyAskedColumnRefused`): there is nothing smaller to send, so a later read asks
      for the same ones; the error, `columns`' words and `columnFallback` say exactly that;
    - naming none this app asked for (`.columnsRefused([])`): nothing changes.
    A try cancelled in flight still counts (the transport cancels it), so cancelling reads again and again while columns
    are being learnt can leave some untried for the client's life: bounded, and said. The budget stays strict rather
    than refunding a cancelled try (the coordinating session's proposal, for the operator to confirm). What was learnt
    lives in memory for the client's life (an org's session; Settings' Test makes a fresh client, so each Test learns
    afresh), never on disk.
  - **Shared:** two walks refused at once settle on one fallback and one set of tries; the others wait for the tries. A
    cancelled walk stops its tries between requests; a walk waiting on them then tries the rest. A try that fails fails
    the read, and the next read takes up the tries where they stopped. The ping asks as the list does and shares its
    fallback.
  - **Said:** each step is an error-level log line naming the columns (a test reads it back from the process's own log).
    `MosyleClient.columns` says which columns Mosyle refused, which it took and which were left untried (never one of
    those among the ones it took): in Settings' Test, beside the devices and beside a failed device read. Until a page
    answers the columns asked for (after a refusal moved them, or a status answered them), it says what the next read
    asks for, never that Mosyle took them; the flag that every column asked for was refused by name clears only on a
    page, or a later refusal naming some of them.
  - **Mosyle's words:** any other 4xx or 5xx of a read carries Mosyle's `status` and `info` in its error
    (`MosyleAPIError.answered`). A top-level `status` is said only when shaped as a code, as inside a 200. Both are
    cleaned of control and format characters and cut at 64 and 200 characters. The log gets Mosyle's status only when it
    is shaped as a code, and never its `info`, a refusal's included.
  - An empty `specific_columns` is never sent. Failing closed was rejected: it trades a whole lost list for codes the
    adapter drops anyway.
- **Paging**: from page 1 until the list's own end-of-list status, an empty page, a page that adds nothing new (users
  and groups are deduplicated by id, or by the whole row without one: a tenant that wraps past its end served 60
  users as 6000, review L2), or the cap (200 pages). New rows on the cap's page mark the result `truncated` (a full
  last page at the cap may in fact be the end: the mark means "may be incomplete"; a cap page that adds nothing new
  is the end, unmarked), and every list returns it; in the
  device stream every page after a cut says so, so the last page does (review L3). Each page's log line gives the
  rows it held and Mosyle's `rows`, for the live check of what `rows` means.

- **The three reads step 3 added** (plan §2.2, Appendix C; `MosyleMoreReadsTests`):
  - `list_custom_device_attributes`: one request per platform, its `os` beside the operation (Mosyle's own doc; live, an
    `os` inside `options` answered `MISSING_DATA`). Not paged. The answer is the doc's: a status `OK` and the list under
    `info`, each row `Name`, `UniqueID`, `Value`, `LastUpdate`, `Source`, `OS`, `IsDeleted`.
  - `get_info`: `options.iddevicegroup` (a string, as the doc's and the Postman collection's examples send it) and, for the
    compliance filter, `security_compliance_status` `compliant` or `noncompliant` (the doc's own two values). The answer is
    the doc's and the Postman example's: `response.devicegroup {name, udids[]}`. A group with no `udids` list, a UDID that
    isn't a string or a status of its own is an error; an empty list is an empty group.
  - `/adminlogs`, as the contract's `/v1/adminlogs` row (Mosyle's doc) has it: no operation, a top-level `page` and
    `filter_options {start_date, end_date}`, epoch seconds, all three sent as strings; the range runs from 00:00:00 UTC
    of the first of the last 1 to 365 days to now. Paged to the end: the walk stops at an empty page, at a page Mosyle
    already sent (a tenant that ignores `page`; an entry carries a day, not a time, so two entries may be equal and only
    whole pages are compared, never rows), or at the page cap. A stop at the cap, or at a repeat of a full page (50
    entries, the row's `page_size`), marks the read `truncated` and the banner says so (invariants 7 and 8); a repeat
    of a shorter page ends the log quietly. An entry's "when" is its `action_date` (a day); `details` (an object) is named as unread, never
    kept. The largest `rows` Mosyle sent is kept beside the entries, so a cut list is said when `rows` counts the range;
    a page-count `rows` can't reveal a cut, so only the cap and a full-page repeat say one (what `rows` counts is a live
    check, below). A status past the last page
    is an error, not the end: no source shows what the log answers there (`aStatusPastTheLastPageOfTheAdminLogIsAnError`).
  - **Both answers are read loudly** (attributes, admin-log entries). The attributes' list key and field names are
    Mosyle's own doc's (`Contracts/mosyle/operations.json`); the admin log's are too (`logs`; `action`, `username`,
    `action_date`, `ip`, `details`; failure-log 2026-12-09). The list must be under
    a key the client names, else `.malformed`, never an empty list; each record is cut to the listed fields (`MosyleAdapter.attributeFields`,
    `adminLogFields`), each the first truthy **scalar** of its sources, and the names of the other fields it held (never
    their values), a guessed field that held an object or a list among them, are kept for the screen to say ("Mosyle sent
    fields this version doesn't read…"), so a wrong guess shows on the first live read. A container is never kept: its
    keys were never listed, and the CSV would write it whole (step 3's review, failure-log 2026-11-11).
  - The stub answers the attributes as the doc shows them (a status `OK`, the list under `info`), and refuses an `os` in `options`, a
    compliance value other than the two, and an admin-log request that isn't the contract's: a date that isn't a string
    of epoch seconds (`YYYY-MM-DD` or a number), or a page that isn't a number (`theStubRefusesStep3sReadsAsMosyleWould`).
    It answers the log 50 a page, `rows` a string, with `page_size` and `page`. What it does past the last page, what its
    `rows` counts, its UTC days, its taking a page as a number and its answering `page_size` and `page` as numbers are its
    own choices, assumed (check live), below.

## Screens (step 3)
- **Which Mosyle org**: `OrgsModel.mosyleOrg`, the active org when it is a Mosyle org, else the active client's MDM org
  (plan §8.0, "Clients"; defect 17: never the first one found). An Apple org whose client has no Mosyle org, or an MDM org
  of another provider, says so in words (`mosyleUnavailable`, "not in scope"), in every Mosyle list, the reconciliation and
  Device 360's panel, and sends nothing (`anAppleOrgWithNoPairSaysMosyleIsntInScopeAndSendsNothing`). Moving an org between
  clients, removing the client's Mosyle org, or switching client is an org switch: every screen reads again. The old
  `paired_org` is read once, when a version-1 store is grouped into clients (`OrgStore.group`). The Mosyle device read is kept for the session, so the reconciliation
  (`readAt`) and Device 360's Mosyle half (`mosyleReadAt`) say how old it is (invariant 8); Refresh on Mosyle reads it again. A Mosyle org's sidebar is Mosyle and
  Settings (`SidebarItem.mosyleSections`); Apple's screens say they don't read it.
- **`MosyleModel`**: eight tabs over six reads, each with its own state, read when its tab first shows, and read again from
  nothing (another admin-log range never shows the last range's entries, mid-read or as a partial read); the devices first,
  since the device groups' members, the OS versions, the stale devices, the reconciliation and Device 360 all count that
  one read. Errors are said in Mosyle's words (a 403 included: there is no Mosyle permissions probe, and a refusal may be the
  token's IP restriction). The two reports are made only over a device list read whole (`reportNote` says why not). A
  device group's members are read when it is chosen, with its own token, and named by the devices the list holds by UDID,
  else by the UDID with a note. The refused-column fallback is said beside the devices.
- **`ReconciliationModel`**: the Devices read and the Mosyle device read, shared; a report only from two lists read whole
  (a cut or failed list would put the devices it didn't read in the wrong column), cached per pair of reads (a Refresh is a
  new key: each finished read's state carries its time). CSV: every bucket, as abapit's export.
- **Device 360** (`DeviceDetailModel.mosyleSide`): the shown serial found in the Mosyle read as abapit's `_find_serial`
  found it (stripped, upper-cased), else "not enrolled there", or "not among the N read" when the list was cut; the
  dates from both sources (`bothTimeline`).
- **Settings** (`OrgsModel.saveMosyle`; `MosyleOrgEditor`): Add › Mosyle Business. The credentials (access
  token, admin email and password, optional Logs Stream token) go to the Vault as one set (`replaceSet`), as generic
  passwords under the Apple key's rules (data-protection Keychain, this device only, user presence: `KeychainStore.write`;
  L4, defect 10), only after everything that can refuse was checked; an Add's id is reserved while it is written and never
  one the Keychain still holds items under. An edit keeps the credentials unless all are given again, an empty Logs Stream
  token then clearing a stored one (defect 14), and a new set for the org on screen reads every screen again. Removing the
  org deletes its credentials. The Add sheet asks which customer a new Mosyle org is for whenever a client has room for one
  (plan §8.0, "Clients"); joined to the Apple org's client, it is reconciled against that org whenever that client is on
  screen (at once when it is the one on screen), and Settings' Separate undoes the join.
  - **A refused write** removes the set, the credentials stored before an edit included: the Vault keeps a set whole or
    absent, never half old and half new. The save then reads back what the Keychain holds (names only, no prompt) and says
    it, and an edit of the org on screen switches, so nothing reads on the old login (the credential review's M1, failure-log
    2026-11-12). Settings' Test always logs in afresh with what is stored (`mosyleClient(for:)` is never the shared one).
  - **An edit racing a removal** of its org removes the credentials it wrote; an Add skips ids a pair or the Keychain still
    names, and its id is reserved during its write; a draft is saved only onto the org it was opened for.
- **The credentials never print** (invariant 3, `MosyleCredentialTests`): `MosyleDraft`'s description, debug description
  and mirror hold its name and whether credentials were typed, never what they are; no save or Test failure's message
  holds one; and nothing the process logs holds one (a canary read back from `OSLogStore`). The editor's typed values are
  dropped when the sheet closes; `SecureField` holds the token, the password and the Logs Stream token.
- **Not done here**: the Logs Stream drain and `LogsStore` (Phase 3's store), the snapshot collectors (defect 6), the
  server-side device filters (`serial_numbers[]` and the rest: Device 360 reads the one device list instead).

## Invariants & failure history
- Defects 1–3 (plan §2.3) are the reasons for the allowlist, the paging rule and the envelope rule.
- Phase 1a's review (failure-log 2026-10-16, "the stub could not fail") applies as written: the stub has a switch
  for each failure the client handles, and a test drives each: `failTransport`, `revoke`, `expireLoginsOnce`,
  `jwtLifetime`, `queue` (any status and body, for a path, a host and a page, the login included: 403, 405, 429,
  5xx, a 200 that isn't JSON or isn't Mosyle's shape, a login without a token), `failEnvelope`, `endLists`,
  `lackColumns`, `ignorePaging`, `wrapPages`, `ignoreColumns`, `holdRequests`/`release` (a page still out when the
  stream stops), `holdNext` (one read held while the read that superseded it lands, so the superseded one answers
  last), and the Logs Stream's login (`Account.logsToken`). `sendRowsAsStrings` went: the client never
  relies on `rows`, and the parity test holds its parse. `rowsArePageCounts` makes `rows` (and the device groups'
  `rows_count`) the page's own count, the other reading no source rules out, so that "never relies on `rows`" is a
  test (`noWalkTrustsRows`: a walk that stopped once a later page held as many rows as `rows` says passed every other
  test). `endListsWithAnEmptyList` is the switch for an empty list where the user-group list answers its row's
  `USERGROUP_NOTFOUND` by default.
- Phase 7a's review (27 of 30 mutants survived): the malformed 200s (H2), the stub's columns being the adapter's
  (H3), the one list end (M1), the login storms (M2), the unreached branches (M3) and the allowlist scan's gaps (M4).
  `MosyleStubTests` now hold the stub's own checks (deleting its `accessToken` or expiry check survived before).
- Its verification (round 1, 33 survivors over two lenses): an `OK` beside a list key holding no list, and any page
  past 1 without a list, still read as an empty success; `ReadRequest (host:` with a space, a line break or the
  metatype passed every builder scan, and `HTTPClient` sends such a request unchecked; a write built through
  `MosyleRead.read` in another file passed the scan of one file; the stub's column list had nothing keeping it its
  own; the fallback's underscore names, second refusal, concurrent re-ask and log level were untested; the 403
  deviation from abapit; Python's number equality in the dedupe key. Each now has a test that kills its mutant.
- Round 3 (two lenses): a backticked `` `ReadRequest`( ``, `ReadRequest/**/(`, `Array<ReadRequest>.Element(`,
  `.init(/**/host:`, a backticked `AuthRequest`, `` MosyleRead.`read`( `` and a spaced third builder inside
  MosyleRead.swift each passed every builder scan, and `HTTPClient.read(_:authorizer:)` sent the forged writes with the
  session's login; a 401 then a 403 logged in twice more, and which login a 403 dropped was untested; the log test
  passed on other tests' lines; big-integer serials, a lower-case `ok`, the stub's column trim and empty `os`, a 599
  login and the lenient end-of-list beside an empty list were unpinned. The session became the checked door, the
  scans read code (`SwiftCode`), and each has a test that kills its mutant.
- failure-log 2026-10-16, "Mosyle users and groups kept every raw field" (Phase 7a review L1 and L4): the parity
  notes below. Two low mutants still survive: the Logs sort by UTF-16 code units, and a group's raw field over the
  computed one.

## Parity notes (MosyleModels)
- **Users and groups pass an allowlist too** (Phase 7a review L1, invariant 11): `MosyleAdapter.userAttributes` and
  `groupAttributes`, abapit's own names plus the raw fields they are read from. abapit kept every raw field, so a
  password or a token sent on a user reached its page and its CSV. The golden records the cut as a deviation and
  pins both lists. **Check live (Phase 7):** which other user and group fields Mosyle sends that are worth showing;
  each joins its list with its source.
- **Python's case rules are held to every code point** (`unicode_case.json`, `UnicodeCaseTests`): `upper()`, `title()`
  alone and after a cased character (CPython's final sigma included), cased-ness and `isspace()`, from CPython at the
  golden's Unicode. Swift's tables are newer: four letters with a capital only since Unicode 16 (`Python.noCapitalYet`) and
  one whose Cased property changed (`casedThen`) are read as Unicode 15 read them. When the golden's Python or this Mac's
  tables move, the test names each character that differs.
- **`Python.swift` is abapit's Python, exactly** (Phase 7a review L4), each rule held by `py_str`, `py_truthy`,
  `to_iso` and `dedupe_devices` cases: `str()` of a float is `repr()` (`1e+20`, `1000.0`, positional from 1e-4 up
  to 1e16), of a list or dict its `repr()`; `int()` of a string reads any script's decimal digits and strips only
  ASCII whitespace (U+001C refuses); `str.isdigit()`, `in`, set keys and the Logs sort go by code points, never
  Swift's canonical equivalence (verifier round 2: "2024-e" + U+0301 and "2024-" + U+00E9 tied in the sort, where
  Python orders them); dates are computed proleptic Gregorian (Foundation's Gregorian calendar is Julian before
  1582-10-15). Swift's Unicode tables are read as of the golden's `unicode` (`Python.unicodeVersion`, 15.0, held
  to the header by a test): a character assigned since (a Garay digit, 16.0) is unassigned to abapit's Python,
  so `repr()` escapes it and `int()` refuses it here too.
- **Devices pass the allowlist exactly**: the golden's expectation is abapit's own output for the raw cut to the
  requested columns (`device_columns`, pinned: abapit's maps' sources plus `os` and `device_type`). So a raw key
  spelled like one of abapit's names (`serialNumber` sent without `serial_number`), which abapit passed through,
  is cut, and the golden records it.
- **A number passed through keeps Mosyle's text** (`battery: 1e3` stays `1e3`); abapit's pages and CSV printed its
  `str()` (`1000.0`). Only the fields abapit `str()`'d (ids, the family's words, a log's stamp) use the Python rule.
- **The device dedupe key** is `MosyleAdapter.deviceKey`: by value for a number (`123` = `123.0` = `1.23e2`, `true`
  = `1`; `"123"` differs), by code points for a string; a list or an object is no key (abapit raised `TypeError`).
  `MosyleClient.devices()` calls it, and `MosyleFailureTests.theClientDeduplicatesAsTheGoldenDoes` runs the golden's
  twelve `dedupe_devices` cases through the client and the stub. The client had its own copy, which failed four of
  them (failure-log 2026-12-02, "The golden held a key the client never called").
- **Compliance stamps** are ASCII, hour 1 to 12, a real proleptic Gregorian date; anything else stays raw, as abapit
  showed it. A log entry that isn't an object is skipped (abapit raised `AttributeError` and lost the page; the
  golden's `abapit_without_junk` is abapit's reading with the junk out, which the test holds the expectation to).

## Gotchas / stub-lies traps
- **`Duration.seconds` traps past about 1.7e20.** A JWT `exp` is clamped as a number before it becomes a `Duration`
  (`exp: 1e300` or `1e999` is the 23 h fallback; so is a past one, which as a zero life logged in for every read).
- **A flat refresh margin is a login per read for a short JWT**: a 45 s JWT was inside the 60 s margin from birth.
  The margin is `min(60 s, lifetime / 2)`.
- **The stub's columns must not come from the client.** Derived from the adapter, `UNKNOWN_COLUMNS` could never fire
  and a misspelt column was green. `MosyleStub.deviceColumns` is written out, with its sources.
- **Swift's call syntax defeats a scan of the text**: `ReadRequest (host:` with a space, `ReadRequest` and `.init(`
  on separate lines, `ReadRequest.self` then `t.init (`, a backticked `` `ReadRequest` ``, a comment between the
  tokens and `Array<ReadRequest>.Element(` all compile. The scans read each file as code (`SwiftCode.read`: comments
  out, backticks out, strings and interpolations followed), count each maker's `host:` argument lists exactly, and
  allow `ReadRequest` elsewhere only as a parameter or result type. They still can't see every spelling, which is
  why the session checks each request as it is sent.
- **Swift's `\b` is Unicode's**: `reader.read` and `Wire.ReadRequest` are one word each, so `\bread` and
  `\bReadRequest` match neither. The scans use `wordBoundaryKind(.simple)`.
- **A bare regex literal can hide code from a scan**: a `"` or `/*` inside one reads as a string or a comment to
  anything that doesn't know it is a regex. `SwiftCode` takes one as written only when it holds no quote, backtick,
  bracket or hash (MosyleModels' compliance pattern), and the scans refuse a file with any other.
- **The fallback's log test reads `OSLogStore`** (this process's own entries): it takes a few seconds, and a
  `.debug` line isn't kept at all, which is the point (the live check reads the error-level line). Other tests write
  their fallback lines at the same moment, so the test refuses two columns no other test refuses and matches each
  line whole; the every-column line names the columns refused, when Mosyle named any.
- **The Write tool decodes `\uXXXX` in a file's text** (it turned a JSON escape in a test into the letter itself:
  the "escape" case passed vacuously until the body's byte count gave it away). Write escapes through a script.
- **`Authorization: Bearer ` with nothing after it is no token**, not the token "Bearer".
- **Whether Mosyle honours `page_size` 500 is unsettled, and the client never stops on a short page.** The contract
  gives the device list a `page_size` (default 50, no maximum) and the user groups 50 a page with no `page_size`;
  nothing documents it for users or device groups. A device list asked with `page_size` 1 answered one row; no
  response was recorded either way, and no live device list has held more than 50 rows. `MosyleStub` pages at 50
  whatever is asked, the harder case, and at the size asked after `honourPageSize()`.
- **A no-op `sleep` with the real clock makes `RateLimiter.acquire` spin** until real time refills the bucket (the
  first Mosyle tests took 12 s). Tests give the limiter a clock its sleep advances.
- **Assumed, check live (Phase 7 live check):**
  - **The device columns in `specific_columns`** (the adapter's 33: abapit's `_FIELD_MAP` and `_DATE_MAP` sources, `os`,
    `device_type`; Mosyle's doc lists 27 of them).
    - **Seen live, 2026-11-19 (Settings → Test, before this fix):** the login answered 200. The device list for Macs,
      page 1, asking for the 33 answered HTTP 400. Its body was not seen: the client threw it away and said only "400".
    - **Assumed since:**
      - that a refusal can also come inside a 2xx (HTTP 400 is seen live, below);
      - that it is shaped as the doc's example (`unknown_columns`, `status` `UNKNOWN_COLUMNS`, `info`), inside the
        envelope or bare;
      - whether `unknown_columns` or `info` names the columns (both are read);
      - that Mosyle checks the columns before it looks for devices, so a platform with none still refuses;
      - that a column Mosyle takes on one platform it takes on all: the client learns once, on whichever platform refuses
        first.
    - **Answered live, 2026-11-19 (after PR #22, Settings → Test on a Release build):** of the six Mosyle's doc doesn't
      list, Mosyle took `enrollment_type`, `imei`, `meid`, `date_enroll` and `date_checkin` and refused
      `currentconsolemanageduser`. The documented `CurrentConsoleManagedUser` carries the console user, so nothing is lost
      (the adapter maps both spellings to `currentUser`, and still reads the lower-case one if Mosyle ever sends it).
      The Test's words could not be copied, but the app's own log for the two Test runs (13:26; column names and statuses
      only) says it: the list was refused with HTTP 400, status `UNKNOWN_COLUMNS`, naming no column this app asked for
      (the log line "without naming one"); the 27 documented columns were then taken; the trial adding
      `currentconsolemanageduser` was refused the same way, so the trials found it, not Mosyle's naming; the summary
      read took five, refused that one, left none untried. Each Test, a fresh client, learned it again.
      Answered by this, so no longer assumed: which of the six Mosyle takes; the HTTP code of a refusal (400); that the
      first refusal named none of the columns asked for; whether both spellings of the console user are accepted (they
      are not: only `CurrentConsoleManagedUser`). The next healthy Test no longer asks for that column, so it won't
      exercise the refusal path. Still assumed: the contents of the body's `info` and `unknown_columns` (never logged,
      never seen), and the rest of the list above. The stub now refuses `currentconsolemanageduser` by default: status and HTTP code as seen
      (HTTP 400, `UNKNOWN_COLUMNS`), body shape assumed (Mosyle's doc example), naming no column (`MosyleStub.refusedLive`) and takes the other undocumented
      columns unless a test says otherwise (`MosyleStub.undocumentedColumns`). The log has a line for each step.
    - `MosyleStub.deviceColumns` is the stub's guess at Mosyle's list. It adds `activation_bypass_mdm` (plan defect 1;
      the doc lists only `activation_bypass`) and `latitude`/`longitude` (plan §2.2).
  - **Each list's end-of-list status**, past the last row: `DEVICES_NOTFOUND` (abapit's recorded envelope) and
    `USERGROUP_NOTFOUND` (the contract's user-group row: the answer when none is found; the stub sends it wherever it has
    nothing to send, past the last page as well, which is assumed) have sources; `USERS_NOTFOUND`, `USER_NOTFOUND`, `USERGROUPS_NOTFOUND`,
    `DEVICEGROUPS_NOTFOUND` and `DEVICEGROUP_NOTFOUND` are guesses. An empty list also ends a walk; any other
    status is an error. A guess Mosyle doesn't send fails loudly; but a guess Mosyle sends for an error (say
    `USER_NOTFOUND` for a missing user, on a list) would read as the end, silently, so the guesses are as few as
    the shapes need, and the live check settles each.
  - **That nothing else ends a list**: an entry with no list and no end status, beside an `OK` or past page 1, is an
    error, as is a list key holding `null` or PHP's object-keyed array. No source shows Mosyle sends any of these; if
    a live list ends that way, its read fails loudly (live check 4) rather than dropping rows.
  - **What a 403 means**: a read logs in again once, as abapit did, and a second refusal is the error. If a live
    403 is always a permission, the extra login per refused read is the cost.
  - A login's 429 and 5xx: mapped from the status alone, as the client reads no login body.
  - **Every stub answer follows its read's contract row, a named source, or is one of these assumptions**, each pinned
    by `MosyleStubTests.everyAnswerIsTheContractsOrAPinnedAssumption` so it can't drift silently. The login and the HTTP
    errors have sources but no contract row (the contract holds reads; a section for these needs a schema, the
    operator's call): the login's body is `{UserID, email}` (the keys Mosyle's Postman collection and its in-console doc
    show; the stub sends an invented id and the email it was sent); a non-POST's 405 is
    `{"status": 405, "message": "INVALID_METHOD"}` and the Logs Stream host's 401 is
    `{"status": "Unauthorized", "response": {"error": …}}`, both recorded without credentials on 2026-10-16 (the 405
    from a GET on the Logs Stream host, so the business host's is assumed the same); the business host's 401 is
    `{"error": …}` (plan §3.5). The client never reads the login's body (the JWT comes from the header;
    `theLoginsEchoedEmailReachesNoErrorOrTheLog` holds that the echoed email reaches no error or log). A read's 4xx or
    5xx body is read for Mosyle's string `status` and `info` (`MosyleAPIError.said`); the recorded 405 has neither, so
    it is plain `.invalidMethod`. The stub's own (assumed): HTTP 200
    for a device list or `get_info` without its required key (the rows give no code), an empty list past the users' and
    the device groups' end, an empty `info` for a platform with no custom attributes, any non-empty `os` taken for device groups (their row
    lists no values; the device list and the custom attributes take only the four their rows list, else the test
    fails), and the types of `page` and `page_size` in the answers (numbers). What the rows do show, the stub sends:
    a device group list without `os` is HTTP 400 `MISSING_DATA` in an object response (live), `get_info`'s
    `MISSING_DATA` is an object, the device groups count in `rows_count` beside `page_size` and `page`, and users and
    user groups send `rows`, `page` and `page_size`. Beside an end status the stub's `info` is its own text
    (`MosyleStub.noneFound`), never Mosyle's words: nothing matches it.
  - Whether `rows` is the overall total or the page's count: the client doesn't rely on it (`noWalkTrustsRows` runs
    the walks both ways); the page log line shows it. The stub sends the total (assumed) unless `rowsArePageCounts`.
  - **Device groups are asked for `ios`, `mac` and `tvos` only**, as abapit asked: whether `list_devicegroup` takes
    `visionos` has no source (the contract's device-group row lists no `os` values; the device list's and the custom
    attributes' rows list the four), so a tenant's visionOS device groups are not read and no screen says so. Ask it
    live before adding the platform: an answer that isn't a list or the list's own end status fails the whole
    device-group read.
  - Whether each list honours `page_size` 500: the client asks for it and never relies on the answer.
  - Device groups answer with an object (`response.devicegroups`), as plan §3.5 and the contract's row say; users and
    user groups with the usual one-entry list.
  - The stub refuses a Logs Stream JWT on the business host and the reverse (its choice: two services, two logins).
  - **That a Logs Stream read consumes, and how much**: seen live once (2026-06-18, by abapit: three events on one
    read, none on the next two); Mosyle's doc doesn't say. Whether a read removes only the page it returns or every
    pending page is unknown. The drain (Phase 7b) treats every read as consuming and commits each page before it
    asks for the next; its live check (plan Phase 7, "loses no events across two pages") settles it
    (docs/domains/logs-stream.md).
  - **The editor, on the team-signed build (S1):** adding a Mosyle org stores four Keychain items under one org (Keychain
    Access shows `abapit: <org> mosyle-…`) and Test logs in with them, asking for Touch ID once per session; the vault spike
    (`ABAPIT_SPIKE=vault`) reads a stored password's protection back (this device only, with an access control) and fails
    without it; whether replacing a user-presence item prompts, and what a cancelled prompt mid-set leaves; an edit with
    every credential given replaces the set, one without keeps it; an empty Logs Stream token removes a stored one;
    Remove deletes them all, also when it is pressed in one window while an edit of that org is saving in another
    (Keychain Access, search `abapit:`, then shows no item for the org; auth-keychain.md, "An item can outlive its
    index entry").
  - **Step 3's reads** (`Contracts/mosyle/operations.json` marks each guess G and lists what no source settles under
    each row's `unsettled`; every `unsettled` line there is on this list). Mosyle's own doc settles the custom
    attributes' list key (`info`), their field names and `visionos` as a platform there, and `get_info`'s two filter
    values: the first live read confirms them. Open: what a platform with no custom attributes answers; the admin log
    (below); whether `get_info` pages a large group, and what it answers for a group it doesn't have (the
    stub's `DEVICEGROUP_NOTFOUND`). The screens name any field Mosyle sends that isn't read, which answers most
    of these on the first live read. Two a stub can't settle (step 3's review): if Mosyle ignores a compliance value,
    "Compliant" lists every member with nothing said; and one platform answering a status of its own for no attributes
    fails the whole tab.
  - **The admin log** (the code and the stub follow the contract's `/v1/adminlogs` row; these are its `unsettled` and the
    stub's assumptions, each assumed, check live):
    - what the log answers past its last page, and for a range with no entries: an empty `logs` reads as the end (and
      as no entries); any status there fails the tab with Mosyle's words, until the live read names it;
    - what `rows` counts: every entry in the range (what the stub sends, and what makes "Mosyle counts N; it sent M"
      true), or the page's count;
    - whether the filter's days are UTC's: the client asks from 00:00:00 UTC, and the stub compares each entry's
      `action_date` with the UTC days of the two timestamps; a tenant on another time zone may cut a day at either end;
    - whether Mosyle takes `page` as a number too (the stub does; the client sends a string, as the doc's example does);
    - the types of `page_size` and `page` in the answer (the stub sends numbers; the contract gives no types, and the
      client doesn't read them).
- A tenant that ignores `page` would return the first page forever, and one that wraps past its end would serve its
  pages again: either way the walk stops at the first page that adds nothing new.

## Testing / live-verification status
- Offline: green (`MosyleTests`, `MosyleModelsTests`, the route scans); the mutants are in the Phase 7a PR.
- The checks in `MosyleModel` that stop a superseded read from writing (failure-log 2026-12-03): `start`'s cancel, `finish`'s
  check, the page loop's check, the check after the loop and the members' check each have a test in `MosyleReviewTests`
  that kills its mutant, through the stub's `holdNext`. Not driven (each survives as a mutant): the check in `start`'s
  `catch` (a superseded read that fails), and, where a cancel and a token both stop the same write, taking one away alone
  (`reset`'s cancel or its token bump, `Members.show`'s cancel or its token bump, the token half of `current`, either
  half of the members' check).
- Live (operator, Phase 7): a login, the device count per platform against Mosyle's console, a 401 from an
  IP-restricted token reading as such, **the device list with every requested column and no `UNKNOWN_COLUMNS`
  fallback in the log**, and the assumptions above.

## To do common tasks here
- **The Logs Stream's drain (Phase 7b)** sends through a `.logs` `MosyleSession`'s `read(_:)`, which checks each
  request as it is sent (a computed `operation` in its body is caught there). The stub's Logs host already checks
  the Logs token and JWT, then leaves the read itself unhandled.
- **A new read**: add `path#operation` to `MosyleRead.allowed` (a read only: the route scan refuses an operation
  that isn't a read verb or names a change) and to `MosyleReadTests`' exact list, its end-of-list statuses to
  `MosyleRead.endOfList` if it is a list, a builder through `read(_:_:_:)`, a stub handler that fails as Mosyle
  does, a client method that returns its `truncated` flag, and a test per failure.
