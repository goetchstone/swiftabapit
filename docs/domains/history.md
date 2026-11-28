# Domain: history

**One line:** Snapshots in SQLite on abapit's schema, per-provider collectors, diffs, reports and the abapit history import (plan L7, phase 3).

**Owns invariant(s):** #6, #8, and #11 for CSV export

**Status:** Phase 3 in progress (split into PRs, 2026-11-20): the snapshot store is built (`SnapshotStore`, below; PR #30);
the Needs-attention store and `settings.json` are built (PR #33; below); the fleet reports (Activation Lock, migration,
service health, out of warranty, the catalog) are built (PR #29); the parity goldens for the store, diff and coverage are
merged (PR #28); the diff, coverage and fleet-age ports are built (PR #31), and read devices as the fleet reports do
(PR #32). The Apple collector merged in PR #34 ("The Apple collector", below), without its per-device sweeps; the Needs-attention
rules merged in PR #35 ("Needs attention rules", below). The per-device sweeps merged in PR #37 ("The sweeps", below). The abapit import and the export of a
copy merged in PR #36 ("Import and export", below). The Changes screen, "Snapshot now" and the question asked when an org is removed
merged in PR #38 ("The Changes screen", below); the Reports screen in PR #39, and the sweeps' unread devices in PR #42. The Needs-attention screen is on branch `phase-3-attention-screen` ("The
Needs-attention screen", below). The Mosyle collector and scheduled snapshots are still to do. The Reports module (CSV, the export policy, Find, the dashboard's stats) shipped in phase 1b, and the audit
digests and the dashboard's quiet services and recent events in phase 2a; their notes are below.

## Files

- `Packages/AbapitKit/Sources/History/`: `SQLite.swift` (a thin wrapper over the system `SQLite3`: values bound and
  read by their bytes, a transaction that rolls back on any error), `Schema.swift` (abapit's `SCHEMA` word for word, this
  app's additions, `StoredJSON`, `taken_at`'s text) `SnapshotStore.swift` (the actor) and `AttentionStore.swift` (the Needs-attention methods on it).
- `History/AbapitImport.swift` (`AbapitHistory`: abapit's file read-only) and `History/ExportCopy.swift` (`SnapshotStore.exportCopy`); `AppModels/HistoryTransfer.swift`
  (the import's mapping and policy, and the export's model); tests `AbapitImportTests` (HistoryTests), `HistoryTransferTests` and
  `HistoryImportParityTests` (AppModelsTests).
- `Packages/AbapitKit/Sources/Orgs/LocalSettings.swift` (`settings.json`) and its `OrgsTests/LocalSettingsTests`.
- `Packages/AbapitKit/Tests/HistoryTests/`: `SnapshotStoreTests`, `SchemaTests`, `AttentionStoreTests`, and `Scratch` (a temporary folder by
  its real path, synthetic orgs and devices, a second connection that looks at the file from outside the store).
- `Packages/AbapitApp/Sources/AppModels/`: `SnapshotPolicy.swift` (what a snapshot keeps of each resource: the allowlist,
  error codes), `SnapshotCollector.swift` (the Apple collector; `ScreenModels.snapshots`) and `Sweep.swift` (the per-device
  sweeps); `OrgsModel.history` (the store, or why it didn't open) and its `takenIDs`. Tests:
  `Packages/AbapitApp/Tests/AppModelsTests/CollectorTests.swift` and `SweepTests.swift`.
- `AppModels/ChangesModel.swift` (Activity › Changes; `ScreenModels.changes`), `AppModels/DemoHistory.swift` (the demo's fake
  snapshots, DEBUG only), `App/Screens/ChangesView.swift` (`ActivityScreen`: the toolbar's Audit Log / Changes, and `ChangesView`).
  Tests: `ChangesTests.swift`, `CollectorLowsTests.swift` (AppModelsTests), `ExportSnapshotDiffTests` (ReportsTests).
- `AppModels/NeedsAttentionModel.swift` (the Needs-attention screen; `ScreenModels.attention`) and `App/Screens/NeedsAttentionView.swift`
  (the screen and the Overview's `NeedsAttentionCard`). Tests: `NeedsAttentionTests.swift` (AppModelsTests); the setting's file: `OrgsTests/LocalSettingsTests`.
- `AppModels/ReportsModel.swift` (the Reports screen; `ScreenModels.reports`) and `App/Screens/ReportsView.swift`. Tests: `ReportsTests.swift`, `UnreadReportsTests.swift`. The unread-devices tests: `HistoryTests/UnreadTests.swift` (migration, the column, import and export) and `AppModelsTests/UnreadSweepTests.swift` (the collector).
- `Packages/AbapitKit/Sources/Reports/`: `CSV.swift` (the writer, the formula guard, `ExportPolicy`),
  `Find.swift` (⌘L), `DeviceStats.swift` (the Overview's counts, the assignment summary), `AuditDigest.swift`
  (the `AuditView` sets, `AuditDigest`, `newestFirst`, `recent`), `QuietServices.swift` (services not connected
  in N days; `lastConnected` public, so the Services screen reads a service's last connection the same way),
  `SnapshotDiff.swift` (`diff_snapshots`, `item_label`), `Coverage.swift` (`coverage_report`), `FleetAge.swift`
  (`fleet_age_report`), `ExportHistory.swift` (the refresh-candidates and expiring-coverage CSVs), and the Phase 3 fleet
  reports (below: `ActivationLockReport`, `MigrationReport`, `ServiceHealth`, `WarrantyReport`, `ReportCatalog`, `ExportFleet`).
- `Packages/AbapitKit/Tests/ReportsTests/`: parity against `Tests/Fixtures/parity/{csv,reports}.json`,
  `ExportPolicyTests`, `FindTests`, `AuditDigestTests`, `QuietServicesTests`, and one suite per fleet report;
  `SnapshotDiffTests` (`diff.json` and `history.json`'s diff reads), `CoverageFleetAgeTests` (`reports.json`),
  `ExportHistoryTests`.
- `scripts/gen_fixtures.py`: `gen_csv` (`csv_edges`, `corrected_safe`, the `csv.reader` round trip) and
  `gen_reports` (`stats_edges`, `audit_edges`, `corrected_audit_digest`, and `audit_types`, abapit's two sets).

## How it works

### The snapshot store

- **One file on abapit's schema** (plan L7): `history.sqlite` in the folder the app injects (`Application
  Support/abapit`, beside `orgs.json`), or `.memory` for the demo and the tests. For a new, empty file, abapit's `SCHEMA`
  runs first, unchanged (`SchemaTests` pins its SHA-256 to abapit's text at the pin); then version 1's additions:
  `org_id`, `notes` and `counts` on `snapshots`, an index on `(org_id, id)`, and `activation_lock_view` (serial,
  `is_locked`, `lock_type`) over the items recorded as `SnapshotStore.activationLockResource` (`activation_lock`). The
  plan's `schema_version` is `PRAGMA user_version` (3: version 2 adds the `attention` table, below; version 3 adds `snapshots.unread`, "Schema version 3"), set in the same transaction, which reads the version and checks
  the file is empty again under the write lock. Foreign keys are on for every connection the store opens, so a
  snapshot's items go with it.
- **Only a file this app made** (coordinating session's proposal, 2026-11-20, for the operator): a file at version 0 that
  already holds tables (abapit's history copied in, another program's database) is refused (`.notThisAppsFile`: "import
  abapit's history instead") before any write lock is taken on it, and again under the write lock (another connection
  can fill an empty file between the two: `aFileFilledAfterTheFirstLookIsRefusedUnderTheLock`). An existing file with a
  second name on disk (a hard
  link) is refused before SQLite opens it (`.hardLinked`). Either is left as it was, bytes and mode: a file's mode is
  narrowed only once it is accepted. The import (a later PR) reads abapit's file read-only and copies its rows, as the
  plan says; nothing here changes abapit's file.
- **Schema version 3: `snapshots.unread`** (the coordinating session's design, 2026-11-24, for the operator). One column,
  `ALTER TABLE snapshots ADD COLUMN unread TEXT NOT NULL DEFAULT '{}'`, and `PRAGMA user_version = 3`: `Schema.toVersion3`, one script, one transaction,
  and nothing else touched. A version-2 file migrates by that script alone; a version-1 file by version 2's and then version 3's in the same
  transaction; a new file is made by version 1's, 2's and 3's. The migration decides a file is this app's as version 1 did: `snapshots` has `org_id` and
  `counts`, and at version 2 also the `attention` table and no `unread` column yet (a foreign file at version 2 is refused, `.notThisAppsFile`, before any
  write). The version is read again under the write lock and **decided on there**: a version after this one (another build migrated it meanwhile) is
  read-only, this one is left as it is, an older one is migrated from where it stands, so two stores opening one file migrate it once (`foundVersion2`).
  **A file this process can't write** (mode 0400, a read-only volume: SQLITE_READONLY at the lock) is not migrated and still opens, **read-only at the
  version it has**, `access` `.notWritable(version:)` (not `.readOnly`, which is a newer file: its message would be false here): "The snapshot history
  can't be written; it is read and never changed. Check the file's permissions or the volume." Its snapshots read with `unread` as `{}`, "not recorded"
  (the column isn't there: `hasUnread`); a version-1 file has no `attention` table, which reads as empty (`hasAttention`: `state(org:)`, `orgIDs()`, so Add
  organization still works) since such a file never held a finding; every write throws `.notWritable`; an export copy still works. A file at version 0
  that another store fills between the look and the lock is decided afresh on the version then found, as the main path is. **The migration is one-way**: a build from before version 3 opens a version-3 file read-only. A file from a version after
  this one stays read-only, as below. A failed script rolls the whole migration back (`aFailedMigrationIsRolledBackWhole`). The value is JSON, keys sorted: `{"<sweep resource name>": ["<device id>", ...]}`, the ids of the devices the sweep
  didn't read, **sorted by bytes, each once** (`SnapshotStore.unreadText`). **`{}`, or a missing key, means "not recorded"** (a row from before version 3, an
  imported one, a sweep that wasn't run): it **never means "every device was read"**; an empty list means "the sweep ran and missed none".
  `Summary.unread` hands it to every reader (`snapshots`, `load`, `latest`, `newestRead`); a value that isn't an object of lists of strings is `.corrupt`.
- **A file from a newer version is read, never written**: a `user_version` above `Schema.version` opens with `PRAGMA
  query_only`, `access` is `.readOnly(version:)`, and `record`, `prune` and `removeAll` throw `.readOnly`, whose message
  says a newer abapit wrote it.
- **The owner's alone, from the first instant**: missing folders are made `0700` by `mkdirat`, and the store's own
  folder is narrowed to `0700` if it was wider. `history.sqlite` is made by `openat(O_CREAT | O_EXCL | O_NOFOLLOW, 0600)`
  before SQLite opens it (without `SQLITE_OPEN_CREATE`), so it is `0600` the moment it exists, never made and then
  narrowed; an accepted existing wider file is narrowed. SQLite gives its journal the database's mode (abapit's default
  rollback journal; the store never turns WAL on).
- **Links**, exactly:
  - The store reaches its folder from `/` one name at a time, each opened `O_DIRECTORY | O_NOFOLLOW` relative to the
    descriptor of the folder above (`openat`), made there (`mkdirat`) where missing, and makes or opens the database
    relative to the folder's descriptor (`openat`, `O_NOFOLLOW`). A link anywhere on the way is refused (`.link`), and a
    link put in place of a folder the walk has already opened leads nowhere: what the store makes goes into the folder
    it holds, so the link's target receives nothing (`aLinkSwappedInDuringTheWalkReceivesNothing`).
  - SQLite can't be handed a descriptor, so it opens the database by its path, with `SQLITE_OPEN_NOFOLLOW`: a link
    anywhere in that path when SQLite opens it is refused (`aLinkSwappedInAfterTheChecksIsRefused`). It makes its journal
    by path later, opened without following a link in its last name (a link planted there fails the write and its target
    isn't made, `aLinkedJournalIsNeverWrittenThrough`).
  - What the walk guarantees (made `0600`, one name, its folder `0700`) holds for the file behind the store's
    descriptor. SQLite opens a path, not that descriptor: something running as the same user that renames a real folder
    on the path (no link) between the walk and SQLite's open can make SQLite open another file there, which the walk
    never looked at (the delta review's probe, 2026-11-20). After the open, a folder above swapped for a link could
    receive a journal SQLite makes by path; SQLite refuses to write once the database's path no longer reaches the file
    it opened (`SQLITE_READONLY_DBMOVED`), which narrows that window to the instant between its check and the journal's
    creation. Both need code running as the operator, which can read the file anyway.
- **The API** (an actor; each call throws `SnapshotStore.Failure`, whose `message` is in the operator's words):
  - `record(org:takenAt:resources:errors:notes:)`: one transaction, so a failure part way leaves no row. Items by
    abapit's `INSERT OR REPLACE INTO items VALUES (?, ?, ?, ?)`: two items of a resource with one id keep the last.
    Attributes are stored as abapit stores them (`StoredJSON`: `json.dumps(sort_keys=True)`, ASCII escapes), so they
    load in abapit's order (keys sorted). `errors` and `notes` are JSON objects of words, keys sorted (abapit kept the
    collectors' order; a Swift dictionary has none). `counts` holds, for every resource in `resources`, the items
    recorded (distinct ids), zero included; a resource that failed goes in `errors` and one not tried is in neither.
    `taken_at` is abapit's `strftime` text (UTC, whole seconds); the caller passes the time, so an import can keep the
    original one. `org_scope` is the Apple scope, or the provider's name (`mosyle`) for another org; `org_client_id` is
    empty for a Mosyle org; `abapit_version` is `swiftabapit <version>`, so a row this app wrote is never taken for
    abapit's. Text is bound by its bytes: a NUL inside a name or an id is kept.
  - `snapshots(org:limit:)` newest first by `taken_at`, then id (PR 36; "Import and export"), at most 100 by default, with abapit's `device_count` and `counts`;
    `load(_:org:)` every item, each resource's items by id.
  - `latest(_:org:)` (coordinating session's proposal, 2026-11-20, for the operator): the newest snapshot that tried to
    read the resource (it is in that snapshot's `counts` or `errors`) answers. If it read it, `.read` with what it found,
    possibly nothing ("none at T2", where abapit's `latest_resource` showed an older copy as current); if it failed,
    `.failed` with its error and the last good copy: the newest snapshot that read the resource without an error, an
    empty read included ("failed at T2; showing T1"; T1 read a device, T2 none, T3 failed: "failed at T3; showing T2's
    none", plan §2.3 defect 13). A read that recorded part and then failed (in `counts` and `errors` both) is never a good
    copy. A snapshot that didn't try is passed over; nil when none tried. Each answer carries its snapshot's `takenAt`, so
    its age always shows (invariant 8).
  - `prune(org:keep:)` keeps the org's newest `keep` **by `taken_at`, then id** (an import records old snapshots after
    new ones, which the id would keep; changed in PR 36), and the items go too; a negative `keep` removes nothing. `removeAll(org:)`
    for an org the operator removed with its history.
  - `orgIDs()`: every org id with any snapshot or Needs-attention finding (PR #33).
- **One org at a time**: every query filters by `org_id`, the org's `OrgProfile.id` (never the client ID: a Mosyle org
  has none). Another org's snapshot is refused as one that isn't there (`.noSnapshot`); an org with no id is refused
  (`.noOrg`).
- **An org's history is never inherited** (coordinating session's proposal, 2026-11-20, for the operator): org ids are
  slugs of names, so a removed org's id can come round again. A new org's id (`OrgStore.uniqueID(for:avoiding:)`) avoids
  `SnapshotStore.orgIDs()` (snapshots and, since PR #33, findings) as it avoids the ids with Keychain items: `OrgsModel.takenIDs`, wired in the collector PR with
  the `AppModels → History` edge, for an Apple and a Mosyle Add alike (`aNewOrgNeverTakesAnIDWithHistory`). A history
  that didn't open can't say which ids it holds, so it is opened again at each Add (and each snapshot), and an Add is
  refused only while it still can't be, saying why and what to do: fix what the message names or move `history.sqlite`
  aside, then add again (`aHistoryThatDidntOpenRefusesAnAdd`, `aHistoryThatFailedToOpenIsOpenedAgainAtTheNextAdd`; the
  executor's choice, refined by the coordinating session's review: one failure must not block Adds for the session).
  Removing an org keeps its history unless the operator says yes to deleting it too: a question in Settings' removal
  ("The Changes screen", below).
- **What it never holds**: a secret, or a custom setting's profile (operator, 2026-10-31; Gotchas below). The collectors
  decide what is recorded. As a backstop (coordinating session's decision, 2026-11-20, for the operator), `record` leaves
  out every attribute, at any depth, whose name `ExportPolicy.isSensitive` reads as a secret's, keeps the rest of the
  item, and adds to that resource's note the number left out ("2 attributes left out: their names look like a
  secret's"), never their names: an object keyed by data (a device's name, say) would echo the data. A member left out
  isn't looked into. The trade-off: an attribute Apple adds whose name only looks like a secret's is left out and
  counted, never stored, until a collector or this rule changes. Audit events aren't snapshotted: their
  `eventDataAccountPasswordChanged` and `eventDataBatchPasswordResetInitiated` keys would be left out.
- **A row changed outside the app says so** (`.corrupt`, never an empty value or U+FFFD): attributes, errors, notes or
  counts that don't read as theirs (abapit's `json.loads` raised too); text in any column that isn't UTF-8, naming the
  column; and a JSON escape of half a character (a lone surrogate, `\uD800` to `\uDFFF` without its other half),
  naming the column. `JSONValue.parse` reads that escape as U+FFFD, which would change an id or merge two keys, so the
  store looks for one before it parses (`SnapshotStore.hasLoneSurrogate`); `JSONValue.parse` itself is unchanged for
  its other callers. This app never writes one: `StoredJSON` writes a pair.
- **Numbers keep their text** (the one deviation in `StoredJSON`): abapit's `json.dumps` writes what Python read, so
  `-0` became `0`, `1.50` `1.5`, `1e2` `100.0`, `3.0e-5` `3e-05` and `1e400` `Infinity`; this store keeps `-0`,
  `1.50`, `1e2`, `3.0e-5` and `1e400`. So a diff must compare numbers by value (1 is 1.0, as the operator reads them),
  never by `JSONValue.==`, which compares their text. Apple's and Mosyle's numbers are integers.

### The Apple collector (Phase 3)

- **What a snapshot keeps is the operator's** (2026-11-20, answering "Minimal (Recommended)"): "Devices, services, apps,
  packages, configurations, AppleCare and Activation Lock as abapit kept them, minus: package download URLs, services'
  last-connected IPs, MDM-detail IMEI/MEID/MAC addresses, and error text (codes only). People: only the Managed Apple
  Account, status, external flag and dates; no names, emails, phones, job titles or departments. Profiles' Wi-Fi/VPN
  passwords are never kept (already decided)." And (2026-10-31) a configuration is `Configuration.resource`, its profile
  withheld, not even hashed.
- **Two more answers of the operator's** (2026-11-20, asked once the collector was built):
  - Asked "Apple's main device list carries the same identifiers (IMEI, MEID, Wi-Fi/Bluetooth/Ethernet MAC). Leave them out
    of snapshots there too?", the operator answered "Leave them out (Recommended)": `devices` keeps no IMEI, MEID or MAC
    address, and `theAllowlistIsTheOperatorsMinimal` holds every list to no `imei`, `meid`, `eid` or `…MacAddress` by
    name, so one Apple adds can't join a list unseen. `eid` (the eSIM's identifier) wasn't named in the question; it is left
    out as a hardware identifier of the same kind: the coordinator's reading of the operator's device-list answer (the side
    that stores less), which the operator can overrule.
  - Asked whether to keep blueprints (abapit kept them: name, description, status, dates; not their members), the operator
    answered "Keep them (Recommended)": `blueprints` is the list as abapit read it (no `include`), with
    `appLicenseDeficient`, which Apple's blueprint resource carries and abapit stored; never a member, a single blueprint
    or a relationship's list (`aBlueprintIsKeptWithoutItsMembers`).
  - Asked "Snapshots: three fields your 'Minimal' answer didn't name. User groups' names and org-unit ids, and the device
    name Apple's MDM reports (often like 'Jane's MacBook Pro'). Which should snapshots keep?", the operator answered "All
    three": `user_groups` keeps `name` and `ouId`, and `mdm_enrolled` and `mdm_details` keep `deviceName`. The canary test
    holds them in the file by design (`keptByAnswer`).
- **An allowlist per resource** (`SnapshotPolicy`), written out and compared by bytes, never a denylist: abapit stored
  every attribute Apple sent, so an attribute Apple adds later is left out here until a review adds it to the list, and
  the snapshot's note counts how many such attributes were left out ("left out 2 attributes Apple sent that this version
  doesn't keep until reviewed"), never their names. `known` is each view's `fields` (held to the contract by
  `ModelContractTests`): a documented attribute the policy doesn't keep (a user's email) is left out without a note.
  `CollectorTests.theAllowlistIsTheOperatorsMinimal` writes every list out a second time, holds each to `known`, and holds
  none to look like a secret's (the store's backstop would drop it from every row unsaid).

  | Resource (the store's name) | Read | Kept |
  |---|---|---|
  | `devices` | `orgDevices` | all 24 documented attributes but `imei`, `meid`, `eid`, `wifiMacAddress`, `bluetoothMacAddress` and `ethernetMacAddress` (18) |
  | `mdm_servers` | `mdmServers` | all but `lastConnectedIp` |
  | `assignments` | each service's device list | abapit's shape: one item per serial, `serverId`, `serverName` |
  | `users` | `users` | `status`, `managedAppleAccount`, `isExternalUser`, `startDateTime`, `createdDateTime`, `updatedDateTime` |
  | `user_groups` | `userGroups` | all 7, `name` and `ouId` included (the operator's "All three") |
  | `apps` | `apps` | all 7 |
  | `packages` | `packages` | all but `url`; every string with any address masked (`ContentWords.addresses`), noted |
  | `blueprints` | the list | all 6 (`name`, `description`, `status`, `appLicenseDeficient`, the two dates); never members |
  | `configurations` | the list | all 6 of `Configuration.resource`: the list sends a profile as null, and the single read is never made |
  | `mdm_enrolled` | `mdmDevices` | all 4, `deviceName` included (the operator's "All three") |
  | `applecare` (sweep) | per device | all 9, and the serial it was read for (abapit's shape) |
  | `activation_lock` (sweep) | per device | `isLocked`, `lockType` |
  | `mdm_details` (sweep) | per Apple-managed device | the posture and `deviceName` (the operator's "All three"): no IMEI, MEID or MAC address |

  Not kept: org units, blueprints' members, audit events and webhooks. Who decided: the operator decided what to keep (the
  "Minimal" answer, the device list's identifiers, blueprints, and "All three": user groups' names and org-unit ids and the
  MDM device name); the lists are the executor's translation of those words, reviewed; the coordinating session, the scope
  (no org units, blueprint members, audit events or webhooks) and `eid` left out with the other identifiers (the
  coordinator's reading of the operator's device-list answer); the executor, for review, masking a package's other strings.
- **Errors are codes** (`SnapshotPolicy.code`): the HTTP status and Apple's `code` when it is two or more words of capital
  ASCII letters joined by `_` or `.` ("HTTP 403 FORBIDDEN_ERROR", "HTTP 400 PARAMETER_ERROR.INVALID"), or this app's word
  ("transport", "keychain", "malformed"); never Apple's `detail`, a parameter, a URL or a `code` of another shape.
- **Per resource, never all or nothing** (abapit's `_collect`): a resource that fails is its code in `errors`, the rest
  are read; one that failed after some pages keeps them, in `counts` and `errors` both, so `latest` never takes it for a
  good copy, and one that failed before any is in `errors` only (`aListThatFailedPartWayKeepsWhatItRead`). **A list the
  page cap cut is a part read too** (the review, 2026-11-20): its items with the error `page cap`
  (`SnapshotPolicy.pageCap`), so `latest` never takes it for a good copy and a Needs-attention rule, whose caller judges
  only whole reads, doesn't judge it; so are `assignments` built from a cut services list or a service's cut device list.
  A failure of the key, the token or the account (401, the token endpoint, the Keychain) stops the asking: every later
  read would fail the same way, and a refused Touch ID would be asked again for each, so each resource after it is "not
  asked after HTTP 401", and the services' device lists after it aren't asked either ("1 of 3 services' device lists
  couldn't be read; 2 weren't asked after the sign-in failed"). `assignments` is "not read: mdm_servers failed" when the
  services weren't read, a failed read (never "none assigned") when every service's list failed, and keeps what the other
  services' lists gave when one fails (its code, and "1 of 2 services' device lists couldn't be read"); a service whose id
  can't be sent is never asked for and makes the assignments a part read ("unsendable id").
- **`notes`** say what was read in part: a list the page cap stopped ("stopped at the page limit: 1000 of 1001 read", or
  "…, more not read" without Apple's total), the services read with Apple's default fields and the kept attributes no
  service came back with (`Page.absent`), attributes left out unknown, addresses masked in a package, and for
  `assignments` the services not covered. Every resource a run read is in `counts` (the store's), zero included.
- **One org, captured.** A run captures the active org's profile, its client and `OrgsModel.generation` at the start,
  reads only through that client (the screens', so the org's rate limiter and page cap) and records under that profile,
  never `orgs.active`: a rename mid-run records the name it started with (`theSnapshotIsTheCapturedOrgs`). An org or
  client switch (`onSwitch`) or `cancel()` stops it; it checks its token, its task and the generation after every page
  and await. **A run stopped before its write writes nothing; a switch during the write lets it finish under the org it
  started for, and its outcome is not shown under the new org** (`anOrgSwitchMidRunWritesNothing`,
  `aClientSwitchMidRunWritesNothing`, `aSwitchDuringTheWriteFinishesUnderTheOrgItStartedFor`, which switches through the
  collector's `package` hook `beforeWrite`, after the last check). A switch clears `lastOutcome` and `refusal`, and
  `finish` shows an outcome only while the orgs are on the generation its run started for. One run at a time: a call
  while one runs is refused, and the refusal stays in `refusal` (`run()`'s result can't be discarded); after a switch it
  says the previous organization's snapshot is still stopping (`aRefusalAfterASwitchSaysThePreviousRunIsStopping`).
- **School**: a rule marked `businessOnly` isn't tried for an Apple School Manager org, which then has `devices`,
  `mdm_servers` and `assignments` only, and sends nothing else.
- **The sweeps** (AppleCare, Activation Lock and the Apple MDM details: one read per device) have their rules here and
  run when a run asks for them (below, "The sweeps"). A run that doesn't has none of them in `counts` or `errors`, so
  `latest` passes over it for them.
- **The store** is opened at launch in `AppServices` (`history.sqlite` in `Application Support/abapit`, beside
  `orgs.json`; in memory for the demo) through an opener handed to `OrgsModel`, which opens it again when it is needed
  while the last try failed (`openHistory`); the collector takes it from there. Activity › Changes
  starts a snapshot with "Snapshot now" ("The Changes screen", below).

### The sweeps (Phase 3, merged in PR #37)

- **What** (plan §3.6, Phase 3): `AppModels/Sweep.swift`, run by the collector. `SnapshotCollector.run(sweeps:)` takes the
  sweeps to run, none by default (each is one read per device, at the org's rate: a large fleet takes long). They run after
  the lists, one after another: AppleCare coverage and Activation Lock over Apple's device list, then the details of each
  device in Apple MDM's list (Business only: a School org's run doesn't try them).
- **Which devices a sweep didn't read** (the coordinating session's design, 2026-11-24, for the operator; schema version 3). For each sweep that
  ran, the collector records `unread[<resource>]`: the ids of every device it didn't read. They are the devices the note's "N of M not read" counts (failed
  twice, an id that can't be sent, not asked because the sweep stopped: `Swept.notReadIDs`), **plus the devices whose own coverage list the page cap cut**
  (`Swept.cutIDs`: read in part, so not wholly read, and counted in the note's other line, "the page limit cut N devices' records"), **plus both devices of each AppleCare record pair sharing an id** (one device whose list holds the id twice, or two devices when a rekeyed `serial:id` meets another's own id; the store keeps the last of the two, so the earlier device lost a record) (the store keeps one of the two, so which one is chance; the sweep is already a part read, "duplicate id"; counted in the note's "N records had the id of another read", which counts records, so one device is one record there and a device with three copies is two). So `unread.count`
  equals the note's N, plus the cut devices and the duplicated-id devices (`UnreadSweepTests`). The ids are the covering list's own: Apple's device ids for AppleCare and Activation
  Lock, Apple MDM's ids for the details. **Ids only**: nothing that isn't already an item id of the snapshot, no name or attribute, and nothing a policy
  withholds (`SnapshotPolicy` is unchanged). **Bounded** (invariant 7): the list can't be longer than the list the sweep covers, so it can't exceed the
  snapshot's device count (`counts[devices]`, or `counts[mdm_enrolled]` for the details), and the store keeps each id once. **A sweep that wasn't run has no
  key**, and one that never asked for a device (its list failed: "not read: devices failed", or the run stopped first: "not asked after HTTP 401") has
  none either; **a sweep that ran records its list, empty when it missed none**, so "ran, missed none" is told from "not recorded". A 403 that stopped
  the sweep names every device it didn't ask. Nothing is recorded for a run that is cancelled or switched away (nothing is written at all).
- **Bounds** (invariant 7):
  - At most `Sweep.inFlight` (4) reads at once per sweep (the sweeps run one after another, so 4 for the run; the screens'
    reads share the org's limiter, not this bound), in a task group. Every send waits on the org's rate limiter, the
    client's, which sets the pace (20 reads a minute to start). One throttle event halves its rate once: a 429 inside the
    hold of the one before (the other reads in flight were sent before the first answer) extends the hold, never shortens it,
    and doesn't halve again, so four reads refused at once take 600 a minute to 300, not 37.5, and that is the rate the run
    records (review of PR #37, M1). The server's `Retry-After`, at most a minute per 429, holds the lane for every read
    waiting; reads in flight can extend a hold past a minute, chained 429s to about five (`RateLimiter.throttled(_:
    retryAfter:)`, docs/domains/http-core.md); the client retries the refused read itself.
  - Then one pass over the devices whose read failed, a read at a time, in the list's order (abapit's "gentle, sequential
    second chance"): the sweep asks a device at most twice. An id repeated in the list is asked once. **The real request
    bound** per device is 2 asks × (5 sends, the client's `HTTPClient.attempts` for a 429 or a dropped connection, + 1 after
    a 401's fresh token) × the pages of its list (AppleCare's is paged; the others are one page); for a failure the client
    doesn't retry (a 5xx, a 404, a malformed answer), 2 sends a device.
  - A 403 stops that sweep at the first refusal (the role can't read it, so every other device would be refused too); the
    next sweep still runs. `Sweep.transportBreaker` (5) transport failures in a row stop it, recorded as `transport`: each of
    those reads was already sent five times with backoff, so 25 sends unanswered means the network is down, not a device; at
    most 8 reads and 40 sends, where twelve devices asked twice would be 120 (`offlineMidSweepStopsAtTheBreaker`). A failure
    of the key, the token or the account stops the run, as for the lists: the later sweeps are "not asked after HTTP 401".
  - Cancellable: a switch or `cancel()` stops the sweep at once. No read starts after it, the reads in flight are cancelled
    (one held at the gate never reaches Apple), the retry pass stops (`aCancelDuringTheRetryPassStopsIt`), and the run
    writes nothing (the collector's rule). A switch clears `reading`, `sweepProgress` and `sweepEstimate` at once. Reads only
    through the client the run captured. An answer that comes back after the stop is never taken (`going()` includes
    `Task.isCancelled`). A cancelled list read now throws (`AppleClient.all`, `blueprintWithMembers`, and the sweep's own
    page loop), where its stream used to end quietly with what it had: "no records". One overlap is left: AppleCare's pages
    are walked in the client's own task, which a stop cancels when the sweep stops reading it, so a page already asked for may
    still be answered after the stop; its answer isn't taken.
- **Progress and the estimate**: `sweepProgress` is the sweep running and its devices settled (read, failed twice, or never
  sendable) of the devices it covers, from before the first answer (0 of N) to the last; a device whose first read failed
  isn't settled until its second answers, so it never says more than it knows (`Sweep.Progress.words`, "Activation Lock: 5
  of 6 devices"). `sweepEstimate` is made once the lists are read and before the first sweep's first read: every chosen
  sweep's devices at the client's rate then (`Sweep.Estimate`: devices times 60 over the reads a minute, the rate held to
  1...600 and said as used; "Under a minute" for less). Before a run, `estimate(_:devices:appleManaged:)` makes one from the
  counts a screen has, and none if an org switch came during its rate read. Its words say it is an estimate and what it
  leaves out (Apple's latency, a 429's wait, the second asking). After the sweeps, the rate the limiter learned is recorded in
  the org's profile (`OrgsModel.record(readsPerMinute:for:)`, as a screen's load records it), so the next estimate starts
  from it.
- **What is stored** (`SnapshotPolicy`, the operator's answers): `applecare` is every record, with `serialNumber` set to the
  serial it was read for, under Apple's id, or, when Apple's id is empty, `serial:description` as abapit's
  `fetch_applecare_bulk` wrote it with Python's f-string (`serial:None` for a null description, `serial:` for a missing one),
  so an imported abapit history's keys continue; `activation_lock` is one item per device, keyed by serial
  (`activation_lock_view`), `isLocked` and `lockType`; `mdm_details` is keyed by the `mdmDevices` id (so it joins
  `mdm_enrolled`), the posture and `deviceName`, never an IMEI, MEID or MAC address. An answer for another device than the
  one asked for is never kept as its own (`another serial`): details naming another serial (the Apple MDM screen's rule), and
  an Activation Lock status under another id (Apple's example keys it by the serial; review L5).
- **A coverage id more than one device carries** (review M2; **the coordinating session's decision, 2026-11-21, for the
  operator to overrule, pending the live check "do coverage ids repeat across devices"**): Apple's example keys AppleCare+ by
  its agreement number, which may cover several devices, and the store keeps one item per id (`INSERT OR REPLACE`), so one
  device's record would replace another's. Every record carrying an id that more than one serial's list carries is kept as
  `serial:id`, nothing lost, and the note counts them ("6 records shared an id with another device's: kept as serial:id");
  not a part read. An id one device alone carries keeps Apple's, as abapit kept it, so an id changes only when its sharing
  really does (`Sweep.keyedBySerialWhereShared`). An id one device's own list holds twice is still lost to the store: said,
  and a part read (`duplicate id`).
- **Not read is never silent** (invariant 8): a device whose read failed twice, whose id can't go in a path (never sent),
  left when the sweep stopped, beyond a device list the page cap cut, or whose own coverage list the page cap cut (its
  records read so far are kept), makes the sweep a part read: its items with an error, so `latest` never takes it for a
  good copy (it answers `.failed` with the last good one). The error is the stop's code, else the first failure's, else
  `unsendable id`, `duplicate id`, `page cap` or `not asked`; the note counts the devices and why ("1 of 6 devices not read: 1
  failed twice (HTTP 500)", "12 of 12 devices not read: 12 left when the sweep stopped at HTTP 403", "covers only the devices
  listed: devices stopped at the page limit", "the page limit cut 1 device's records: the rest not read"). A sweep that read
  no device and failed is its error alone; one over a list that failed is "not read: devices failed" (or `mdm_enrolled`) and
  asks nothing. A transport failure the client throws as it came (`HTTPFailure`) is `transport`, never `failed`
  (`AppleAPIError.of`, so the screen models need no HTTPCore); an answer past the body cap is `too large` and a host this app
  refused is `refused host`, never the host's name (the delta review: they had an answer, or never asked, so "transport" said
  more than the app knows). Only no answer at all trips the breaker (`AppleAPIError.isTransport`), whose count an answer
  resets (`transportFailuresBetweenAnswersNeverTripTheBreaker`).
- **How to read a stored sweep**: in a whole one (no error), a device with no item was read and had nothing on record (no
  AppleCare record; Apple's 404 for the details, read as "no details" and counted in the note). In a part read, a device with
  an item was read and one without is not read (it may have had nothing on record: the snapshot can't say which), never
  "none".
- **Apple's 404**, decided per read:
  - AppleCare: **not read**. The read is a list (`AppleCareCoverageResponse`), and "nothing on record" is an empty list: the
    acceptance passes of 2026-11-19 and 2026-11-20 read one device's coverage as `ok, 0 items`. A 404 is the device Apple
    couldn't find (released between the list and the sweep, say), so reading it as "no coverage" would make a device not
    found an uncovered one.
  - Activation Lock: **not read**, never "unlocked": Apple documents a status for a device. The stub's 404 for a device
    with no status set is the stub's assumption.
  - Apple MDM details: **"no details"**, read with nothing kept (the Apple MDM screen's "No details", and the
    Needs-attention rules' `.read(nil)`, which keep their meaning), and said: the note counts them, "2 answered 404, read as
    no details on record (Apple's meaning unconfirmed)" (review M3). The stub's 404 for a device with none is an assumption
    to check live.
- **Decisions, and who made them.** The operator: what is kept ("Minimal", and "All three": the details keep `deviceName`).
  The coordinating session's design, from a planner's split: the three sweeps in `Sweep.swift`, opt-in per run; four in
  flight at the limiter's rate; one sequential retry pass; at most twice the devices; a 429 slowing the limiter, honouring
  `Retry-After`; cancellable; progress and an estimate; a device not read making the sweep a part read; an unsafe serial never
  sent; the org captured; the details' 404 as "no details". The coordinating session, from the review of PR #37: one halving
  per throttle event and a hold never shortened, capped at a minute in the limiter (M1, L1, L2); a shared coverage id kept as
  `serial:id`, not a part read (M2); the details' 404 counted in the note (M3); a coverage list cut at the page cap a part
  read (L3); cancelled list reads throwing (L4); an Activation Lock status for another device not read (L5); a switch
  clearing the run's words (L6); an estimate across a switch none (L7); a transport breaker (L8); `serial:None` (nit). The
  executor's, for review: AppleCare's and Activation Lock's 404 as not read; a 403 stopping that sweep; `Retry-After` holding
  the limiter's lane (an HTTPCore change); the sweeps one after another; the retry pass in the list's order; a repeated id
  asked once; `duplicate id` for an id one device's list holds twice; `another serial`; the learned rate recorded after the
  sweeps; the breaker's 5 and its stopping the sweep, not the run; the estimate's words and arithmetic.
- **Live checks** (for the operator, read-only, through `live-verify`): how long a sweep takes per 100 devices at the rate
  Apple allows; whether Apple sends 429 and `Retry-After` during a sweep; whether a device with only the standard limited
  warranty has a coverage record (the out-of-warranty report's caution); whether coverage ids repeat across devices (the
  `serial:id` rule rests on it); what `mdmDevices/{id}/details` answers for a device with no details (the meaning of its
  404); and whether an Activation Lock status's id is always the device's serial.

### The Changes screen (merged in PR #38)

Activity › Changes (`App/Screens/ChangesView.swift` over `AppModels/ChangesModel.swift`, `ScreenModels.changes`): the first UI over the
history. It is a pane of Activity, chosen by a toolbar picker beside the audit log (`ActivityScreen`), so the audit screens keep their
own layout; `ABAPIT_PANE=changes` opens it for the screenshot run (`scripts/screenshots.sh`, seventh field).

- **Local history, readable in a School org too.** `SidebarItem.activity.reads` is empty now (it was `[.auditEvents]`): a School org
  keeps the section (it was hidden as Business-only), and a role the audit log refuses isn't locked out of it; the audit pane says
  "your role can't read this" or "not in scope" itself. A Mosyle org's sidebar is unchanged (`mosyleSections`), so a Mosyle org doesn't
  reach the screen yet; the model says what it would say ("a Mosyle org", below). Changes asks Apple for nothing but through
  "Snapshot now".
- **The list**: the active org's snapshots, newest first (`SnapshotStore.snapshots`, ordered by `taken_at`), each with its time, device
  count, writer, **marks** and **notes**. A resource in the snapshot's `counts` and `errors` both is **partial** ("partial: Devices (page
  cap)"); one only in `errors` is **not read** ("not read: People (HTTP 403)"); the snapshot's `notes` (attributes left out, the
  sweeps' not-read counts, the page-limit counts) are shown beneath it, per resource. An empty history says so, and Snapshot now is
  offered. The store is asked for 101 snapshots: with more than 100 the list shows the newest 100 and says "Showing the newest 100 snapshots;
  older ones aren't listed." (a switch or a failed read clears the note). The default pair is the newest and the one before; two pickers choose
  any two, either way round. An unchosen pair always moves to the newest two after a reload; a chosen pair survives a reload; a Snapshot
  now resets it to the newest two either way.
- **A side that wasn't read is never a removal** (`ChangesModel.compare`, a pure function). A resource is compared only when both
  snapshots read it in full (in `counts`, not in `errors`).
  - Not read on a side (not in `counts`: it failed before any item, or the run didn't ask): left out, in words naming the side:
    "not read in the newer snapshot (HTTP 403), so no change is shown." Both sides: "not read in either snapshot". A resource neither
    snapshot says anything of (a sweep not chosen) isn't listed.
  - Read in part on a side: marked "partial". A **newer** side read in part never shows what the older has and it lacks as removed
    ("2 items in the older snapshot aren't in the newer, which was read in part (page cap): not shown as removed, since it may only not
    have been read"); an **older** side read in part never shows what the newer has and it lacks as added. What is in both is real
    and shown as changed. The coordinating session's design said "never removals"; holding back the additions of a part-read older
    side is the executor's extension of the same rule (the same argument: an item it lacks may only be unread).
  - An imported snapshot's `counts` hold only resources with items (abapit stored no empty list), so a resource it read and found empty
    reads as not read: no additions are shown for it either. Conservative, and said.
  - The diff is `SnapshotDiff` (the operator's two decisions apply: a boolean isn't a number, `null` against missing is no change).
    Items are labelled by `SnapshotDiff.label`, else their id; a changed field is `old → new` through `SnapshotDiff.shown` (a secret-named
    field withheld at any depth; a snapshot never holds one, so this is the second defence). At most 100 of each kind show; the screen
    says "Showing 100 of N: the rest are in the CSV export" (invariant 7, 8). The two snapshots load and compare off the main actor.
- **Snapshot now** (`ChangesModel.snapshotNow`) runs `SnapshotCollector.run(sweeps:)` for the active org.
  - The sweeps (AppleCare, Activation Lock, Apple MDM details; the details only for a Business org) are **opt-in for that one run** and
    are off again after it: each is one read per device. Each is shown with the collector's `Sweep.Estimate` before the run, counted from
    the newest snapshot's device and Apple-MDM counts at the org's rate now; the words are the estimate's ("An estimate: Apple may slow
    the reads …"). With no snapshot there is no count, and the line says the time can't be estimated yet; a newest snapshot that didn't read devices says
    there is no device count; no `mdm_enrolled` count makes no Apple MDM details estimate and says the managed count is unknown (it is never
    taken as none); a page-capped device or managed count is shown "(read in part)". The run's own estimate (the
    collector's, once the lists are read) shows while it goes.
  - While it runs: "Reading devices…", the sweep's progress ("Activation Lock: 5 of 84 devices") and Cancel (`SnapshotCollector.cancel()`:
    nothing is written, and the screen says "Cancelled: nothing was written."). A refusal or error is the collector's words
    ("No snapshot was taken: …", "Apple was read, but the snapshot wasn't recorded: …"). A refusal (a run already going) is shown
    while that run goes and ends with it.
  - **A Mosyle org** has no collector yet: the screen says "Snapshots of a Mosyle Business organization aren't built yet … Nothing was
    read from Mosyle", and the button is off (abapit's defect 6, `snapshot` crashing on a Mosyle org, is a refusal in words). The
    collector refuses it too, in its own words.
- **One org at a time, nothing of the old one on screen.** An org or client switch clears the screen at once (list, pair, comparison,
  sweeps chosen, estimates, result) and reads the new org's history; a load or comparison that returns after a switch is dropped, and a
  Snapshot now that returns after one shows no result under the new org. `SnapshotCollector.isRunning` stays true until a stopped run
  returns (a second run is refused meanwhile), so the screen shows `isRunningForActiveOrg`, `reading`, `progress` and the run's estimate
  only for a run started for the org on screen; it says "A snapshot of the previous organization is still stopping" and nothing of that
  run. The collector clears `refusal` when the run it was about ends (it outlived its run before), and every `reading` and progress
  write checks the run is still current (`aSwitchMidRunShowsNothingOfTheOldOrg`).
- **CSV of the comparison** (`ExportHistory.snapshotDiff`, columns `ExportPolicy.snapshotDiff`: `older`, `newer`, `change`, `resource`,
  `label`, `field`, `old`, `new`, `note`, after the item's `id`): one row per added or removed item and per changed field, a `not compared`
  row for each resource left out or held back (with the same words as the screen), a `partial` row for every resource read in part (with
  which side and why, whether or not it has changes), and one `no differences` row only when every resource was read in full on both sides
  and none was left out (never a bare header, never written over a part read). Cells go through the same writer, formula guard and denylist as every export, and values through `masking`
  (a secret-named key withheld at any depth). It goes through a Save panel (`fileExporter`, with `fileDialogMessage`): the name is
  `changes <older> to <newer>.csv` (times without separators), led by the client's name only when the app shows clients
  (`ScreenWords.filename`, `orgs.showsClients`); the panel's text says it holds this organization's differences, serial numbers, labels and
  the attributes snapshots keep, that a secret-named value is withheld, that no key or token is in it, and, with several clients, that it
  is that client's data only. abapit had no diff CSV: this one is new.
- **Removing an org asks about its history** (`OrgsModel.remove(_:deleteSecrets:deleteHistory:)`, `historySnapshots(of:)`,
  `removalHistoryNote`; Settings' confirmation). The question is asked once the count is known; with history it offers "Remove, Delete
  Its Key and Keep Its History" (the default) and "Remove, Delete Its Key and Delete Its N Snapshots for Good", and the message says the
  snapshots stay unless deleted and that deleting them can't be undone (no copy is kept). The history is deleted first (`removeAll(org:)`,
  which also clears the org's findings), so a history that can't be deleted (a newer version's file, one that won't open) refuses the
  removal and leaves the org, its key and its history as they were. Deleting is also refused while a snapshot is being taken or an import
  or export is running (`OrgsModel.historyDeletionBlocked`, set by `ScreenModels`; the coordinating session's decision): a write in flight
  could land after the deletion. The button is off with the reason, and the model refuses too; removing the org and keeping its history stays
  allowed. The snapshot count is `SnapshotStore.count(org:)`, a `COUNT(*)`, not a list. Without a yes nothing of the history is touched.
- **Screenshots**: `docs/screenshots/changes.png` (CI's `changes` run, over the demo's snapshots) and the refreshed `settings.png`
  (PR #36's History group). The demo's first read waits for its seeding (`beforeFirstLoad`): the first picture drew one snapshot.
- **The demo** (`DemoHistory`, DEBUG only): three fake snapshots of the demo org, `DEMOCHG…` serials and `example.com` addresses, so the
  screen and its screenshot draw a real diff: one change, one partial resource (devices, cut at the page limit, two removals held back),
  one resource not read (People refused), AppleCare read only in the newest.
- **Carried over from the collector's review** (found open or closed after PRs #36 and #37): the `refusal` outliving its run and the old
  org's `isRunning` and `reading` under the new one are fixed, with tests through the model. R2 (a secret nested in a kept attribute)
  was already stopped by #36's scalars-only `keep`; `aSecretNestedInAKeptAttributeNeverReachesTheStore` now holds it end to end. R3: a
  list that failed part-way keeps its items and its error (the policy path was right); what is built from a part-read services list or
  device list (the assignments, the sweeps) is "not read", never invented. R6 was closed by #34's rule (a failed read is never counted as
  none), held by `assignmentsAreNeverCountedAsNoneWhenAListFailed`, and shown on the screen as "not read".
- **Decisions, and who made them.** The coordinating session: the pane in Activity, the opt-in sweeps with estimates, "not read" never a
  removal, the CSV, the removal question, the demo history. The executor, for review: holding back additions of a part-read older side;
  the history deleted before the key and the profile; Snapshot now off for a Mosyle org (its sidebar is unchanged); clearing the chosen
  sweeps after each run; a column set for the diff CSV; at most 100 items of a kind shown.
- **Live checks** (for the operator, read-only, through `live-verify`): Snapshot now on the real org without sweeps, then with each
  sweep, and how long each took against its estimate; Cancel mid-sweep (nothing written); Compare the first real snapshot with an imported
  abapit one (the imported counts omit empty resources); and the CSV's file name and panel words with one and with several clients.

### The Reports screen (merged in PR #39)

Reports (`App/Screens/ReportsView.swift` over `AppModels/ReportsModel.swift`, `ScreenModels.reports`): the six reports of the active
Apple org in a list, the chosen one's filters, source, summary counts, rows and CSV beside it. Everything it says comes from
`ReportsModel`; the report types are Reports' own (`CoverageReport`, `FleetAgeReport`, `ActivationLockReport`, `MigrationReport`,
`ServiceHealth`, `WarrantyReport`). Coverage and fleet age are catalog entries too ("AppleCare coverage ending", "Fleet age"); the catalog resolves
every report's tokens, their one number each included.

- **Where each report's data comes from** (the coordinating session's rule).
  - **The sweep reports** (Coverage, Out of warranty, Activation Lock, and Fleet age's coverage column) read `SnapshotStore.latest` for
    `applecare` or `activation_lock` and **that same snapshot's own device list** (`SnapshotStore.load`, once per snapshot). A live device
    list is never mixed with a snapshot's sweep. The screen's first source line is "From the snapshot of 21 Nov 2026, 3 days old. Its
    own device list and its AppleCare coverage read are used together; nothing is read from Apple now." The file name carries the
    snapshot's stamp.
  - **A newest attempt that read part of the sweep is used, marked part** (the coordinating session's decision, review round 1; the first
    version threw it away). `SnapshotStore.latest` answers `.failed` for any newest attempt with an error, so `ReportsModel.read` tells
    the two apart by `attempt.counts[sweep]`: present (some of it was read: a device failed twice, couldn't be sent, wasn't asked, or its
    list was cut) means **that attempt's own snapshot is loaded and used**, its items with its own device list, never another snapshot's,
    and the read is `.partly("the AppleCare coverage read was cut: HTTP 500 (<the snapshot's note>)")`, so the first summary line and the
    CSV's `listRead` column say it (with the device list's own cut first when both were cut). One device that keeps failing no longer blanks
    three reports for good.
  - **A newest attempt that read none of it** (`errors` only) doesn't hide an older part read: the newest snapshot that read any of the sweep
    is used (`SnapshotStore.newestRead`: `latest`'s second query without its `NOT EXISTS errors` clause), whole or part (marked part, with its own
    code and note), over its own device list; the newer attempt's failure is said ("The newest snapshot that read AppleCare coverage (Oct 5, 2026)
    failed with HTTP 500: <note>, so this is the last good copy, from Sep 21, 2026", or "… so the newest snapshot that read any of it is used, and that
    read was only in part, from …"; a run-level code reads "didn't read it (not asked after HTTP 401)", never "failed with not asked…"). The report
    judges nothing only when **no snapshot read any of the sweep**, and says "No snapshot has read AppleCare coverage". A newest part read beats an
    older whole copy however little it read (the coordinating session's decision; it stays now that the snapshot records which devices were missed). A per-device failure isn't advised away with "take another snapshot". If the part read's own device list wasn't read, the
    source says nothing is judged, not "what it read is used".
  - **Devices without an entry.** In a **whole** AppleCare copy a device with no record was read and has none (`.read([])`, "no coverage
    record (may mean no AppleCare, not expired)"). A **part** read has two cases, by whether **the snapshot used** records `unread` for the sweep
    (its own, never another snapshot's: `Used.unread`, built from the summary of the snapshot the items came from):
    - **With the sweep's key** (the coordinating session's decision, 2026-11-24): a device named in it is `.notRead` (even one with records: its own
      list was cut), and every other device of that snapshot's own device list was read, so one with no record is `.read([])`, "no record". The report
      is still marked part; the first summary line says "…; the devices it missed count as not read, and the rest are judged", and the source says
      "It records which devices it missed: the N devices it missed count as not read, and the rest are judged (a device with no record is shown as
      having none)." An empty list judges every device of the list, and the source says "It records which devices it missed: none, so every device in its list was read and is judged".
    - **Without it** (an older snapshot, an imported abapit one, `{}`, or a key for another sweep only): today's conservative rule. A device with no
      record can't be told from one the sweep didn't reach, so it is left out of the map and counts as not read, and the words say why: "in a part read a
      device with no record counts as not read: this snapshot doesn't record which devices it missed". A missing key is never "all read".
    - **Bounds** (the coordinating session's decision, 2026-11-24, changing the executor's first choice): an id in `unread` that isn't in the snapshot's own
      device list (a list longer than its devices, another fleet's ids) is **counted and said** in the source ("That snapshot lists N ids as not read that
      aren't in its own device list: left out, never matched to a device"), and never shown. Such a list **can't be trusted to name every miss**, so the
      named devices that are in the list are still not read, and the rest follow the **conservative rule** (a device with no record is not read); the
      source and the first summary line say why ("its list names devices this snapshot's device list doesn't hold, so it can't be trusted to name every
      miss"). Ids are compared by bytes.
    - In an Activation Lock copy (one item per device) a device with no item is not read in either case (`ActivationLockReport`'s "the sweep didn't
      reach this device"), never unlocked: a device the sweep read always has its status, so with `unread` the named devices are not read and a device
      with no item that isn't named still is (`activationLockWithUnreadNeverTakesNoItemForUnlocked`). Its words say the missed devices count
      as not read and the rest are judged "where a status was read". An AppleCare record with no serial number can't be given to a device: counted and said on screen ("N coverage records have no
    serial number … counted here and left out of the report"), left out of the report.
  - **The snapshot's device list** is `.whole`, `.partly` when its `counts` and `errors` both have `devices` ("the snapshot's device list
    was cut: page cap (stopped at the page limit: 3 of 5 read, more not read)"), or `.notRead` (not in `counts`). The report's first
    line and the CSV's `listRead` column say it.
  - **No snapshot has read the sweep** (or none gave a whole read): the report judges nothing. It says "No snapshot has read AppleCare
    coverage, so this report judges nothing. It isn't zero: nothing was read. Take one in Activity › Changes › Snapshot now, with
    AppleCare coverage ticked.", has no counts, no rows and no CSV. **The screen never starts a sweep or a snapshot**, and a sweep
    report reads no Apple at all (`theScreenNeverStartsASweepOrASnapshot`).
  - **Fleet age** uses the AppleCare snapshot's devices and coverage when there is one. With none it uses the live device list with no
    coverage data and says why the column is empty ("no snapshot has read AppleCare coverage", or the failed attempt's code, or "the
    snapshot history couldn't be read"); while the history is still read it says so and judges nothing, so it doesn't flip from live to snapshot.
  - **MDM migration and Device management service health** use the live lists `DevicesModel` holds (devices; services with `servicesAbsent`
    and `deviceCount`), read whole or said not to be: loading and idle are "not read" (said, never an empty fleet), the page cap is
    `.partly("showing 1,000 of …: the list stopped at the page limit")`, a failed or refused read that left rows is `.partly`, one that
    left none is `.notRead`. Each service's device count is `DevicesModel.deviceCount`, which holds a count only for a service whose
    device list was read whole; the rest read "not read" (`ServiceHealth`'s fallback is Apple's own `deviceCount` attribute when Apple sent it).
    The source line says when the list was read and how old it is, from the Devices model's own `.loaded(at:)` ("Read live from Apple on Nov 21, 2026 at
    9:41 AM, 3 days old: …"), and the file's name stamps that day (UTC), not today's (the list may be days old: `DevicesModel.load()` reads once per
    generation). "Not read from Apple yet" is only for idle and loading. A read that stopped with rows held says "Read live from Apple in part on …: the
    read stopped: <why>" (`DevicesModel.devicesStoppedAt` and `servicesStoppedAt` keep when it stopped, for the age and the stamp); one with no rows says
    "Not read from Apple: <why>" and the file name says "not read". No new kind of Apple read is made. Selecting a live report asks `DevicesModel.load()` for its lists (the reads the Devices screen makes);
    a sweep report asks Apple for nothing.
- **Filters** are the catalog's `group` and `days` (service health's quiet days), coverage's `days` (1...1825) and fleet age's `years`
  (1...10): each is a token, resolved by `ReportsModel.build(_:tokens:)`, the one function a later Siri intent calls (plan §5; "build report
  X with tokens T from the active org's data"; intents are not built). `ReportCatalog.resolve` (the only resolver) normalizes the catalog's values and its
  `problems` are shown in words; a number out of bounds (service health's days too: 1...1825, the executor's bound) is a problem, never
  clamped, and **a report with a problem isn't run** ("The filters weren't understood, so the report wasn't run."). The screen's controls
  (steppers, a group picker) are tokens through the same function. **A missing token takes the report's default** (coverage 90 days, fleet age 4
  years, service days 30: `defaultCoverageDays` and the others), never the screen's stepper value; the screen passes its values explicitly.
  **An intent will need a way to await the live read** (a live report built before the Devices model has read says "Not read from Apple yet");
  `build` is synchronous over what is held and starts no read. Not built.
- **Rows and caps** (invariant 7, 8). At most 200 rows are listed (`displayLimit`), and the screen says "Showing 200 of 1,000: the rest are
  in the CSV export." The group picker lists each group with its count over the whole report; the report's own summary lines count every group,
  and the groups this version doesn't know are shown and named, never dropped (`lock:BOGUS` under the filter `lock:other`, `status:other`, `no-status`,
  `status-unknown`, `unclear`, `other-status`).
- **Out of warranty's estimate** is always called one: each estimated row says "estimate: past the assumed one year (ended …)", and
  the screen shows `WarrantyReport.assumption` under the summary whenever the report is on screen. An unknown coverage status is named
  and never estimated or counted as out of warranty. Whether Apple lists the standard warranty as a coverage stays a live check.
- **Org kinds.** A Mosyle org doesn't reach the screen (its sidebar is unchanged); the model says "This is a Mosyle Business organization…
  nothing was read from Mosyle" and reads nothing. **Apple School Manager has every read the six reports make**: devices, services, a
  service's device list, AppleCare and Activation Lock per device, and the migration attributes (held against `Contracts/apple/school-1.8.json`
  by `aSchoolOrgRefusesWhatItsAPIHasNotAndNoReportHere`), so none is refused today; `ReportsModel.refusal(_:scope:)` refuses a report that needs a
  `businessOnly` read, in words, with nothing sent, and the test drives it with one that does. **`SidebarItem.reports.reads` stays
  `[]`**, as Activity's: four reports read local snapshots, so a role refused the devices or the services keeps them, and the two live
  reports say "your role can't read this" themselves; listing `[.devices, .mdmServers]` would lock the whole screen when a role is
  refused both. Refresh (⌘R) on Reports reads the history again, and the devices again only when the report on screen reads them live
  (`ReportsModel.usesLiveList`); never a sweep, and no forced Apple read for a sweep report.
- **One org at a time, nothing of the old one on screen.** An org or client switch clears at once (the history read, the chosen report and
  filters, the group; the Devices model clears its own lists) and reads the new org's history if the screen was showing. The history read
  checks its token and the org's generation before it writes (a switch doesn't bump the token, so each guard stands alone) (`afterRead`, stage `load`): a read that returns after a switch is dropped, and one that
  returns after a newer load is dropped (`aReadThatReturnsAfterASwitchOrANewerLoadIsDropped`, with a mutant for each guard in the PR).
- **Dates** on screen are in the user's time zone and locale, as the Changes screen shows them (`ReportsModel.DateWords`: one cached
  `Date.FormatStyle` per kind, `date: .abbreviated`, and with a time `.shortened`); the tests inject a zone and a locale. **File-name stamps are a fixed
  format in UTC** (`20260921T141320Z`, `20261121`), so an evening snapshot in a US zone shows its local day on screen and the next UTC day in the name.
- **CSV** (`ExportHistory.coverageExpiring`/`refreshCandidates`, `ExportPolicy.{activationLockReport,warrantyReport,migrationReport,serviceHealth}`):
  each report's own columns through the one writer, formula guard and denylist; every cell Apple sent goes through `masking`, and a
  bypass code or other secret never leaves (`theCSVMasksSecretsThroughTheExistingPolicy`, a canary per sweep report). The first column after
  `id` is `listRead`, so a part-read list says so in the file, and a part read with no rows is one sentinel row. The Save panel says what the file
  holds: the report, the organization, where the data comes from (the snapshot's date and age), how much of the list was read (the summary's first line), which rows (the whole report whatever
  group is shown; coverage: the expiring coverages only, with unreadable ends, devices with none and devices not read counted on screen), that a secret-named value
  is withheld, no key or token, and, with several clients, that it is that client's data only. The file name is led by the client's name only when the app shows clients
  (`ScreenWords.filename`): `coverage ending within 90 days (snapshot 20261121T080000Z).csv`; a live report's carries the day it was read
  (`mdm migration (read live 20261121).csv`).
- **The demo** (`DemoHistory`, DEBUG only): the newest of its three fake snapshots has an AppleCare read (three records, ending in twelve and in two hundred days
  from the demo's start, and one ended; device 3 has none) and an Activation Lock read (USER, none, MDM), and the devices an order date. Its device list was
  cut at the page limit, so, as the collector marks them, both sweeps are part reads over that list (`errors` "page cap", the collector's note): the screen
  draws Coverage over a part-read list and a part-read sweep, where device 3 counts as not read. The migration and service reports draw over the demo fleet. `DEMOCHG…` serials and
  `example.com` only. Changes' diff of the last two is unchanged but for "Activation Lock" joining the resources the older didn't read, and the newest
  snapshot's marks naming the two part-read sweeps.
- **Screenshot**: `docs/screenshots/reports.png` (CI's `reports` run).
- **Decisions, and who made them.** The coordinating session: the source rule for each report (snapshot or live; the same snapshot's own
  device list; the failed attempt's words and the last good copy; no snapshot judges nothing; the screen never starts a sweep), fleet age's
  fallback, migration and service health live and no new Apple read, School and Mosyle handling, switch guards and mutants, the CSV
  rules, `build(_:tokens:)` for Phase 9, the demo. Changed by the coordinating session after review: **a part-read newest sweep is used**, marked part, over its
  own snapshot's device list (the executor had thrown it away). The executor: `reads` stays `[]`; a device with no AppleCare record in a whole copy has
  none, in a part read is not read, and one with no lock item is not read; the group filter limits the rows
  shown while the CSV holds the whole report; coverage lists expiring and unreadable-end rows only; 200 rows; days 1...1825 for service
  health too; filters and the chosen report reset on a switch; a live report asks the Devices model for its lists only when chosen; file names.
- **Live checks** (for the operator, read-only, through `live-verify`): Reports over a real snapshot taken with the AppleCare and Activation
  Lock sweeps (Activity › Changes › Snapshot now, both ticked): each report's source line and age; Coverage's expiring list against Apple Business;
  an Activation Lock USER lock marked as blocking release; whether Apple lists the standard one-year warranty as a coverage, which decides if Out of
  warranty's "no coverage record" and estimate hold (the caveat in the plan stands until then); the migration and service-health reports against the
  Devices and Services screens; and a CSV's file name and panel words with one and with several clients.

### Needs attention: the store and the local settings (PR #33)

- **What is stored** (plan §8.0, "Stored: only what can't be read again"): `AttentionStore.swift` adds methods to
  `SnapshotStore`, not a second store, because the table is in the same file (`attention`, `PRAGMA user_version` 2) and so
  has the same walk from `/`, modes, refusals and read-only access for a newer file. A row is
  `(org_id, rule, subject, first_seen, last_seen, dismissed_at, snoozed_until)`, primary key `(org_id, rule, subject)`.
  `last_seen` is the one column beyond the plan's list (**a proposal, for the operator to confirm**): without it a finding
  that is gone can't be forgotten after 30 days.
  `subject` is an identifier (a serial number, a service or activity id), never a name. **It never holds** a name, a
  message, a secret or any attribute of the device; what a finding says is computed from the latest snapshot every time.
  The sensitive-key leave-out (`withoutSecrets`) has nothing to act on here, because no attribute is stored.
- **Migration 1 to 2** runs `Schema.toVersion2` (one `CREATE TABLE`, then `user_version = 2`) in one `BEGIN IMMEDIATE`
  transaction, the version read again under the lock. It never names `snapshots`, `items` or a view;
  `aVersionOneFileMigratesAndKeepsEverySnapshotByteIdentical` compares every row before and after. The file safety is
  the snapshot store's, unchanged (`theMigrationKeepsTheFileSafety`: a wider mode is narrowed, a link refused, the file
  left at version 1). A version-1 file must have this app's `snapshots` shape (`org_id` and `counts` columns), else `.notThisAppsFile`, the file
  untouched (a foreign file can carry `user_version` 1). The version is read again under the lock (hook steps
  `foundVersion1`, `migrating`; `twoStoresOpeningAVersionOneFileMigrateItOnce`). A new file is made version 2 in one script. `removeAll(org:)` also deletes the org's findings.
- **Semantics** (the coordinating session's proposals, for the operator to confirm):
  - `seen(org:rule:subjects:at:)` takes every subject one run of a rule found (none is valid). A new subject gets
    `first_seen`; `first_seen` is never written for a row that exists (the conflict clause names only `last_seen`, which
    only moves forward). An empty rule or subject is refused.
  - `dismiss` and `snooze` need a row `seen` made (`.noFinding` otherwise, so no row is invented); the latest choice wins
    (a dismissal clears a snooze and the reverse). A dismissal holds while the finding is there. A snooze hides it until its
    date (`Finding.isHidden(at:)`), then it shows again with its original `first_seen`.
  - **Forgetting** (the 30 days is **the operator's decision, 2026-11-20**: "Yes, forget after 30 days (Recommended)"): each `seen` deletes **that rule's** rows
    of the org not seen for more than 30 days (exactly 30 is kept), a dismissal included. Another rule's rows are never
    aged by the call, so a rule that isn't run keeps its findings and dismissals. This reads "a dismissal holds until the
    finding clears" as "cleared for 30 days", so one failed read doesn't un-dismiss; a finding that returns after that is new,
    with a new `first_seen`. A snooze on a finding gone 30 days goes with it.
  - **The caller's contract**: call `seen` only for a run that judged the rule over a complete read, `[]` included. For a
    rule skipped as not read, or a partial read (cut at a page cap, a resource that failed), don't call it at all, not even
    with `[]`, which would age every finding of the rule. `at` is the current time.
  - **Identifiers only**: `rule` (up to 64 characters) and `subject` (up to 128), and at most four bytes a character in all
    (256 and 512 UTF-8 bytes: "e" with 5,000 combining marks is one character and is refused), can't be empty or hold
    whitespace, a control or format character (U+202E, U+200D and U+200B are refused), a default-ignorable code point
    (U+034F, U+3164, U+115F, U+FE0F: each shows as nothing), a noncharacter (U+FFFF, U+FDD0), a quote, a slash or a backslash
    (`.notAnIdentifier`), so a name with a space ("Jane Example's MacBook Pro") can't be stored. The rule is
    `NeedsAttention.isIdentifier`, which the findings are checked by too. A one-word name would pass: the collectors pass serials and ids, and this is the backstop.
    Subjects are compared by bytes: precomposed and decomposed "e with acute" are two rows.
  - `orgIDs()` lists orgs with snapshots or findings, so an org that has only findings is still a name in use.
  - There is no undo for a dismissal yet; a later screen PR adds it if the operator wants it.
  - Org isolation is the snapshots': every query filters on `org_id`; another org's finding is `.noFinding`.
- **`settings.json`** (`Orgs/LocalSettings.swift`; the file beside `orgs.json`, in the app's container; never
  `UserDefaults` or `@AppStorage`, which `scripts/check_app.sh` fails). It holds the Needs-attention thresholds, in days:
  check-in 30, AppleCare expiring 90, migration deadline 14, quiet service 30 (proposed by the coordinating session; **the
  operator kept them on 2026-11-20**, answering "Keep these defaults (Recommended)").
  `load` reads a value outside 1...3650, or not a whole number, as its default; `save` throws for one (`thresholdOutOfRange`),
  writing nothing. Written atomically (a `0600` temporary file made
  `O_EXCL | O_NOFOLLOW`, synced, renamed), read with `O_NOFOLLOW`; unknown keys, at the top and among the thresholds, are
  kept. **A file it could not read is never written over**: `load` doesn't throw, it returns the defaults with `blocked` set
  (not JSON, an `attention` value that isn't an object, not a file, a link, unreadable, or a newer version, whose values
  are read), and `save` throws that. `save` also reads the file again first and refuses on the same grounds, whatever the
  in-memory value says (a reset to defaults, or a value loaded before the file changed). A missing
  file isn't blocked. A crash between the write and the rename leaves the old file whole and a stale `.settings.json.<uuid>`
  beside it. No slots for the schedule, retention or login item yet: they come with those features.

### Import and export (abapit's history in, a copy out)

Settings has a History group: **Import abapit history…** and **Export a copy…** (`App/Screens/SettingsView.swift`; the model is
`AppModels/HistoryTransfer.swift`, made by `ScreenModels.historyTransfer`; the reading side is
`History/AbapitImport.swift`, the copy is `History/ExportCopy.swift`). Both take a file the operator picks in a panel (the
sandbox's `files.user-selected.read-write`); nothing is read from `~/.local/share/abapit` by any other route.

- **The file is opened read-only, and nothing is written beside it.** `AbapitHistory` opens it `O_NOFOLLOW` first (a regular file; a
  FIFO is refused without opening), looks at each name above it for a link, and holds that descriptor: SQLite is given
  `/dev/fd/N` (`SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW`, URI `mode=ro&immutable=1`, `PRAGMA query_only`), so
  it reads the file that was checked, never what the path leads to a moment later (a FIFO swapped in would hang the open). Only
  SQLite's "can't open" or a permission refusal falls back to the checked path (same flags), and then the path's device and inode
  must equal the descriptor's or the import is refused (`.changed`); any other answer is the file's, and is refused. A refused
  file's descriptor is closed once, by the actor's `deinit` alone (a second close by the init could hit a descriptor some other code had
  just been given, the snapshot store's, say: `aRefusedFilesDescriptorIsClosedOnce` counts the closes). `immutable` means SQLite makes no lock file, journal or WAL. `AbapitImportTests` hold it: bytes, mode,
  modification time and the folder's names unchanged after every read; a read-only file in a read-only folder still reads; the
  connection reports itself read-only and refuses a write (`refusesWrites`).
- **An unfinished write is refused, never read around** (the review of PR 36, invariant 8). `immutable` ignores a hot journal,
  so a crashed abapit's uncommitted pages would be imported as a real snapshot (the reviewer's probe: 13 of 2000 devices, with
  `integrity_check` saying ok). Before opening, `lstat` of `<file>-journal` and `<file>-wal`: either one non-empty (or not a
  regular file) refuses the import in words that say to open the file once in `sqlite3` so SQLite finishes the rollback, then
  import again; an empty one is a leftover, not a write. If a sibling can't be looked at (the sandbox, the system) the import is
  refused and says so, since whether a write was left isn't known. `aHotJournalIsRefusedNotReadAround` builds the crash the way
  the probe did (pages spilled to the file before commit, file and journal copied mid-transaction) and then lets SQLite recover
  it and imports only what was committed.
- **abapit's schema or a refusal in words**: `user_version` 0, and a `snapshots` and an `items` table with exactly abapit's
  columns and types. A file this app wrote (version 1 or more), a newer one, another program's database, a table with
  other columns, a file that isn't SQLite, a folder and a link (as the file or on its path) are each refused, and the file is
  left as it was.
- **Read a snapshot at a time**, oldest first by abapit's id (so the store's ids keep the order the snapshots were taken in),
  by an actor off the main thread: the whole file is never in memory. A row that doesn't read (JSON that isn't, an escape
  of half a character, text that isn't UTF-8) fails that snapshot only, counted as "couldn't be read", in words that quote
  nothing of the row.
- **Mapped by client ID, never by name.** A snapshot goes to the Apple org of the *active client* whose client ID is the
  snapshot's `org_client_id` (trimmed and lower-cased as `OrgsModel.clientKey` compares them). One no org here has is skipped
  and counted (snapshots, and how many accounts), never put under the active org, and the result line never names an id; it says
  "no organization of this client has that client ID" and to switch client to import another customer's (the id may well belong to
  an org of another client). A
  client ID two orgs hold maps to neither; a Mosyle org (no client ID) is never a target. A client holds one Apple org, so
  importing for another customer means switching client and importing again; the same file is safe to import twice (below).
  The orgs and the generation are captured when the import starts: a switch of org or client stops it (`.stopped`), and its
  result is never shown under the new client (the clients rule). Before each write the org is looked up again: removed, or on
  another client ID, since the import started (a change that doesn't bump the generation: the Apple org removed while the
  client's Mosyle org is active), the import stops and says so, and nothing more is written under it.
- **Through the snapshot policy** (the operator's "Minimal" decision and its three later answers: `SnapshotPolicy`): each
  item goes through `SnapshotPolicy.keep` for its resource, compared by bytes. A resource the policy doesn't list is dropped
  whole, a Business-only one is dropped for a School org, and an attribute off the allowlist is dropped and counted ("N
  attribute values left out by the snapshot policy" in that resource's note, the total in the result line). **A custom
  setting's profile is withheld before the policy runs** (`Configuration(resource:).resource`, the operator's 2026-10-31
  decision): abapit stored the single read's profile, with its Wi-Fi and VPN passwords, and the policy keeps
  `customSettingsValues` for the collector's list read, which sends null. The first version of the import kept the password
  (found by the canary test); `record`'s own backstop doesn't catch it, since a profile's name isn't a secret's name.
  `record` still leaves out attributes whose names look like a secret's. That withholding now lives in `SnapshotPolicy.keep` itself, for
  every rule and every caller (the collector's reads too), the single home of "a snapshot keeps no custom setting's profile". `keep`
  also holds the *shape* of a kept attribute: only a scalar or a list of scalars is kept, so a nested object under a kept name
  (a `deviceModel` of `{imei: …}`, a `status` of `{email: …}`, which reached the store in the first version) is left out and counted.
  The checked exception, from `Contracts/apple/` (every kept attribute of every rule, `applecare`, `activation_lock` and
  `mdm_details` included, is a string, a date, an enum, a boolean, a number or a list of strings: a plain `[string]` list is kept too, as `bundleIds` and `supportedOS` are): `customSettingsValues`, an
  object (`CustomSettingsValues`), keeps its two inner keys, `configurationProfile` (the withheld marker) and `filename`, and no other.
- **A future time is no snapshot's**: a `taken_at` more than a day after now is counted as unreadable, "dated in the future", and
  never stored (it would outrank every real snapshot in `latest` and never be pruned).
- **Errors are codes.** abapit's `errors` hold Python's exception text, URLs included. Only the *key* is read: a resource the
  policy keeps becomes `abapit error`, and `applecare_partial` becomes `abapit partial` for `applecare` (its items are kept,
  and the code makes it never a good copy for `latest`). A key for a resource the policy doesn't list is dropped and counted.
- **`counts` is filled** for every resource the snapshot has items for, so `latest` answers from imported history and a
  failed resource shows as failed with the last good copy. abapit stored no empty list, so a resource it read and found empty
  looks like one it didn't read: it is left out of `counts` rather than claimed. A snapshot with no items at all has no counts.
- **No duplicates**: `SnapshotStore.recordImported` writes nothing when a snapshot of the org is already recorded at the same
  `taken_at` by the same writer, `abapit <version>` (the version column's text only if it looks like a version, else
  `abapit`: text from the file is never copied as it stands). The check and the write are one transaction. That key is
  org + `taken_at` + provenance, not a content hash and not abapit's snapshot id (a second abapit file with other ids would
  otherwise import twice, and a hash would need storing). A native snapshot is `swiftabapit <version>`, so never mistaken
  for one. A snapshot at a time this run has itself written for the org (two taken in one second) is written, not skipped; the
  result says the others "had the same time as a snapshot already here", never that they were imported before. Note for the reviewer: moving `history.sqlite` aside (the Add refusal's advice) loses the id protection of
  `takenIDs`, so a moved-back file, or a new org whose slug matches an old one's, could collide; the import doesn't know a
  moved-aside file's ids.
- **Order is by time** (the review of PR 36): `snapshots`, both `latest` queries and `prune` order by `taken_at DESC, id DESC`
  (the id only breaks a tie), so an import, which records old snapshots after new ones, never outranks a newer native snapshot and
  `prune(keep:)` keeps the newest by time. `Schema.takenAt` is fixed-width UTC (`YYYY-MM-DDTHH:MM:SSZ`, 20 bytes), so text order is
  time order, and every writer writes it: `record` and `recordImported` both go through one `insert`, whatever time the caller
  passed (`everyWriterWritesFixedWidthTimes`). `anOlderImportNeverOutranksANewerNativeSnapshot` and
  `twoFilesImportedNewerFirstAreStillOrderedByTime` hold it; `history.json`'s reads and prunes are unchanged by it. The old advice to
  import before an org's first native snapshot is gone.
- **`unread` in an import and an export** (schema version 3): an imported snapshot writes `{}` (`recordImported` passes none: abapit never recorded
  which devices a sweep missed), so a report over an imported part read keeps the conservative rule. `AbapitHistory` still refuses this app's own
  file, now version 3, as "written by this app or a newer one" (`aFileThisAppWroteIsRefused`). An export copy is `VACUUM INTO`, so the column and its
  values are in it, and the narrowing to the active client's orgs deletes whole `snapshots` rows and leaves every column of the rest as it was
  (`anExportCopyKeepsUnread`: whole and narrowed). The copy opens as a store of its own.
- **Export a copy** (`SnapshotStore.exportCopy(to:orgs:)`) is **the active client's only** (the plan's clients rule: no export mixes
  clients; the coordinating session's decision): `VACUUM INTO` a private working file in the store's own `0700` folder (a new
  `0700` folder under the temporary folder for an in-memory store), every other org's snapshots (items go with them) and
  Needs-attention rows deleted, `VACUUM`ed again so no page of theirs survives, and only then written out; a removed org's history
  isn't in it either. The default file name is `ScreenWords.filename("history.sqlite", client: orgs.exportClient)` and the Save
  panel says it holds this client's snapshots (serial numbers, device models, services, the Managed Apple Accounts the policy
  keeps) and Needs-attention choices only, no key or token, and that only the owner can read it. The destination is created by this
  call, by descriptor, and nothing else (the coordinating session's decision; the placeholder path of the first version is gone):
  `open(O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600)`, an ACL on the new file (a folder's inheritable `everyone allow
  read` makes the `0600` file readable by others) **refuses the export and removes the file** (round 3: stripping it left a window in which a
  user the ACL names could open the empty file and keep that descriptor), the bytes copied in and `fsync`ed, then what the path
  leads to is checked (regular, one name, `0600`, no ACL, not empty, the same inode), and a file that fails the check is removed
  while the path still leads to it. **A path that exists, empty or not, is refused ("a copy never replaces a file; choose a new
  name") and left untouched**: never unlinked, truncated or written into. No process-wide `umask`. `O_EXCL` has its own test (`aDestinationMadeAfterTheEarlyLookIsRefusedByOEXCL`, through the `.beforeCreate` hook: a destination made after the early look is
  refused with the other program's bytes intact). **Known limit**: the path is checked, created and (on failure) removed by path, not by the parent
  folder's descriptor (`openat`/`unlinkat`); a process with write access to the folder, acting within microseconds, could swap a
  name there. Removal is only ever of the inode this call created, checked by `lstat` first; a file whose inode can't be read is left, not removed.
  A working copy a crash left
  (`export-<UUID>.tmp`, and its journal) in the store's own folder is removed at the start of an export, that pattern only.
  After narrowing, `sqlite_sequence` is set to the highest id kept so the copy doesn't say how many snapshots the other orgs
  had; **the kept snapshots keep their ids, so gaps show where another org's were (a known limit; not renumbered)**. With one client the panel,
  the summary and Settings never say "client" (`showsClients`). No link on the path (each name `lstat`ed). A newer
  file the store only reads can be copied (`query_only` lifted for the one statement). The copy has this app's schema (version 2), so importing it
  is refused ("written by this app"). `aDestinationWidenedAfterTheCopyIsRefusedAndRemoved`, `aFileSwappedOntoTheDestinationIsRefusedAndLeftAlone` and `aCopyHasNoACL` drive the
  post-copy check through a test hook (the disk changing under the call).
- **Parity** (`HistoryImportParityTests`): a fake abapit database is made from `history.json`'s own schema and seed and
  imported (A, then B as the active client); abapit's `list_snapshots`, `latest_resource` and `snapshot_resource` answers are
  compared with the store's. The listed differences: store ids differ (found by `taken_at`); attributes off the allowlist
  (the seed's `flag`, `tags`, `note` and a user's `name`) are cut from the expected items; error values are the code, not
  abapit's text; `org_name` is the org's name here and `abapit_version` is `abapit 0.2.0`; `limit` -1 is not wired (abapit
  reads it as no limit, the store clamps it to none, PR #30); a client ID no org has, and snapshot ids that don't exist,
  have no call to make; `latest_applecare` and the `prunes` run in order over the imported store (the store's `prune` keeps the newest
  by time; the seed's times rise with its ids, so abapit's answers hold). **Plan defect 13** shows in none of the golden's `latest_resource` cases (an imported snapshot's
  `counts` hold only resources with items, so nothing newer shadows an older copy); `aFailureAtTheNewestSnapshotIsNotHidden
  ByAnOlderCopy` holds the deviation itself: abapit shows the older copy as current, this store says it failed.
- **Live check (the operator's)**: in Settings, Import abapit history…, choose `~/.local/share/abapit/history.sqlite` (the panel
  shows hidden files); read the result line (imported, already here, skipped for no matching client ID, left out by the policy);
  then Export a copy…, and open it in `sqlite3` to see `snapshots`, `items` and `devices_view`. Never done by a session.
  Also confirm the sandbox lets the app look at the files beside the one you pick: **if it can't `lstat` `<file>-journal` and `<file>-wal`,
  every import is refused as unchecked** (it says why), since whether abapit left a write unfinished isn't then known. Opening the file
  through `/dev/fd` needs no check: if the system refuses that name, the path is used.
  If the import says an unfinished write was left beside the file, run `sqlite3 <the file> "select 1"` once and import again.
### Needs attention rules (merged in PR #35)

- **What it is** (plan §8.0, "Deterministic rules in `Reports`"): `Reports/NeedsAttention.swift`, pure (no store, no UI, no
  read of its own), held by `ReportsTests/NeedsAttentionTests`. A model never decides what's overdue: a wrong "nothing's
  overdue" fails silently (invariant 8). No abapit counterpart, so no golden.
- **Input** (`NeedsAttention.Input`, one client): every list as a `Listed` (its items, its `ListRead`, the attributes its
  source sent for no item, `notSent`, and `takenAt`, the snapshot's time, nil for a live read); every per-device sweep
  (AppleCare, Activation Lock, Apple MDM details) as a `Swept` (reads by device id; a device with no entry wasn't reached;
  `takenAt`); the Mosyle org as `.noMosyleOrg` or its device list; and `mosyleServiceID`, which Apple service is the
  client's Mosyle org. `Input()` is "nothing read": every rule is skipped and says why, so a list the caller forgets is
  said, never judged as empty.
- **Output**: one `RuleResult` per rule, in order, with one of three verdicts. Findings carry the rule id, the subject, a
  short reason, the oldest `takenAt` among the rule's inputs, and `isPartial`.
  - `.judged`: over a complete read. **Only this is recorded**: `subjectsToRecord` is every trackable subject, possibly none.
  - `.partial(why)`: over an input read in part (cut at a page limit, some devices not read), or a "missing from" rule whose
    searched list holds devices with no serial number (below). What it found is shown, every finding marked partial, the
    first line says "marked partial" and `why` says on its own line what is uncertain (how much wasn't read, or how many
    devices couldn't be matched: never "read in part" where all was read); `subjectsToRecord` is nil, so `seen` isn't
    called and dismissals and "first seen" stay accurate. **The operator's decision (2026-11-20)**, asked "when a list was
    only partly read (cut at a page limit, or some devices not read), what should a per-device rule do?", answered "Show
    what it found, marked partial (Recommended)": "Lists the problems it did find, says the list was only partly read, and
    doesn't record them as findings (so dismissals and 'first seen' stay accurate)."
  - `.skipped(why)`: nothing could be judged (an input not read at all, a sweep that read no device the rule needs, a
    client with no Mosyle org, an attribute the source sent for no item that the rule needs). No findings, no count;
    `subjectsToRecord` nil, not even `[]`.
- **A comparison is partial only when the list searched for an absence was read whole.** "Missing from Apple MDM" searches
  Apple MDM's list, "missing from Mosyle" Mosyle's, and the two "not in Apple" rules Apple's device list: when that list was
  read in part, an absence can't be judged, so the rule is skipped and names the list ("…was read in part (…), so a device
  can't be called absent from it"). The other side read in part makes it partial.
- **Read whole, but an item's value is missing** (a Mac with no FileVault value, an Activation Lock Apple sent no readable
  `isLocked` for): the item isn't a finding and a note counts it. Its earlier finding then isn't seen, so the store forgets
  it after 30 days unknown: **the operator's decision (2026-11-20)**, "Yes, forget after 30 days (Recommended)".
- **Nothing judged is never "none found"** (the review of PR #35, item 1, invariant 8): when every item a rule read is
  unknown (no value, a family this version doesn't know, no serial, Apple's "no details", an unclear lock, an unreadable
  end or deadline) the rule judged nothing, so it is skipped and says why, never `.judged` with `[]`. And `notSent` is
  honoured for every attribute a rule needs: Apple MDM's `serialNumber` (both Apple MDM comparisons) and `productFamily`
  (FileVault, the firewall), Mosyle's `serialNumber` (both Mosyle comparisons), as for `serverType`,
  `lastConnectedDateTime` and `lastCheckIn`.
- **One rule, two screens**: each rule is its report's rule, never a second implementation, and its edge is the report's
  (each held by a test at the edge and one past it):
  - `missing_from_apple_mdm`: the services (every `serverType` sent), the device list of each `APPLE_MDM` service, and
    Apple MDM's device list (`mdmDevices`, searched). A serial assigned to an `APPLE_MDM` service that the reconciliation
    (`Reconciliation`, joining as it joins: stripped, upper-cased) leaves Apple-only. No `APPLE_MDM` service among those
    read: nothing found. Partial: the services list read in part, a service with no type or a type this version doesn't
    know (said, with the type as sent: it could be an Apple MDM service, invariant 10), an `APPLE_MDM` service's device list
    read in part or not read while another's was, and **Apple MDM devices with no serial number** (User Enrollment, which
    personal devices use, reports none). Such a device could be any assigned one, so the assigned serials no device with a
    serial matches are shown, marked partial, never recorded, with "K of Apple MDM's devices came with no serial number, so
    each device found here could be one of them", and, when more are found than K, "at least (found minus K) of the found are
    really missing" (the coordinating session's decision, 2026-11-21: partial, not skipped, so one personal device never
    switches the rule off). The same when no Apple MDM device has a serial (an org of personal devices): every assigned
    serial is shown, partial, never recorded, so a column Apple didn't fill can't flood the store (the coordinating
    session's decision from the round-3 review, 2026-11-21). "is" or "are" agrees with the number surely missing. Nothing
    found is judged: every assigned serial is matched. Skipped: services read without `serverType`; every service read with
    no type or one this version doesn't know; no `APPLE_MDM` service's devices read; Apple MDM's list not whole;
    `serialNumber` in `notSent`.
  - `missing_from_mosyle`: the same over the client's Mosyle org: the device list of the service `mosyleServiceID` names,
    and Mosyle's device list (searched). Partial: the service's list read in part; Mosyle devices with no serial number (the
    adapter lists such a device by its UDID, or by nothing), treated as on the Apple MDM half: what no serial matches is
    shown, marked partial, with the same words. Skipped: no Mosyle org; the setting not set ("Which Apple service is your
    Mosyle org isn't set"); a whole services list without that service; the service's list not read; Mosyle's list not
    whole; Mosyle's `serialNumber` in `notSent`. No Mosyle device with a serial is partial, as on the Apple MDM half: 5
    personal phones and 40 devices assigned and never enrolled show the 40, with "at least 35 of the 40 found are really
    missing".
  - `apple_mdm_not_in_apple`: Apple MDM's list against Apple's device list (searched): the reconciliation's MDM-only bucket,
    and **every Apple MDM device with no serial number, flagged** under its Apple MDM id ("Enrolled in Apple MDM with no
    serial number (listed by its Apple MDM id): can't be matched with Apple's device list."): such a device can't be shown
    to be Apple's, and the operator's answer is to flag every MDM device Apple doesn't own, personal or not ("Flag them
    all"). One whose id isn't an identifier can't be a subject and is counted in a note. Partial: Apple MDM's list read in
    part; **no device with a serial** (an org made entirely of personal devices): every device is shown under its Apple MDM
    id, marked partial, never recorded, with "if Apple didn't send the serial numbers, these are every device, not only
    personal ones", so a column Apple didn't fill shows rather than floods the store. Skipped: Apple MDM's list not read,
    Apple's list not whole, `serialNumber` in `notSent`.
  - `mosyle_not_in_apple`: the Reconciliation screen's Mosyle-only bucket, serial for serial, over the Mosyle devices listed
    by a serial, and **every Mosyle device with no serial number, flagged** under its UDID ("In Mosyle with no serial number
    (listed by its UDID): can't be matched with Apple's device list."), by the same answer ("Flag them all": personal
    devices, serial-less ones included). One with an empty id (`MosyleAdapter.device` falls back to the UDID, then to
    nothing) or a UDID that isn't an identifier can't be a subject and is counted in a note, never dropped silently.
    Partial: Mosyle's list read in part; no device with a serial, as on the Apple MDM half (every device under its UDID,
    "if Mosyle's serial column wasn't read, these are every device, not only personal ones"). Skipped: Mosyle's list not
    read, Apple's list not whole, Mosyle's `serialNumber` in `notSent`.
  - **The Mosyle collector** (a later PR) must keep `serialNumber` in its allowlist: without it every Mosyle device is
    serial-less to these rules, so both Mosyle comparisons are only ever partial (every device shown, nothing recorded), or
    skipped where the collector says `serialNumber` wasn't sent.
  - `applecare_expiring`: Apple's device list and the AppleCare sweep: `CoverageReport`'s `expiring` with `days` the
    threshold (now to now + days, both ends included, to the microsecond; an ended coverage isn't expiring; "no record" is
    never a finding). A finding is the device id the record sat under: `CoverageReport.Expiring.device`, added here (the
    golden compares attributes only). Partial: the list read in part, some devices' coverage not read (how many, and why).
    Skipped: the list not read, no device's coverage read, every listed device read with an ACTIVE coverage whose end can't
    be read and nothing expiring (`CoverageReport.unreadableEndDevices`, added here). A record under a key no listed device
    has (a device gone from the list) is beside the fleet: over a list read whole it has left the org, so an expiring
    coverage is noted ("for a device no longer in Apple's device list: not counted"), never found; over a list read in
    part it may be in the part not read, so it is found, marked partial. An unreadable end is noted either way, never
    counted toward "every device". Notes: an ACTIVE coverage whose end can't be
    read; a threshold past `CoverageReport.maximumDays` (1825), which is used instead and said (1825 itself says nothing).
  - `mosyle_check_in`: `StaleDevices` over Mosyle's list, `days` the threshold: whole days, floored, the threshold itself
    stale; never checked in (no stamp) and a stamp that isn't a date are found, as that report says. Partial: the list read
    in part. Skipped: the list not read; `lastCheckIn` in `notSent` (the `date_last_beat` column wasn't read).
  - `apple_mdm_check_in`: the same `StaleDevices` rule over each Apple MDM device's `lastCheckInDateTime` (`.read(nil)` is
    Apple's answer that there are no details, a 404). A stamp Apple didn't send is unknown and noted, never "never": Apple
    doesn't say it means that. Partial: the list read in part, some devices' details not read. Skipped: the list not read,
    no device's details read, no device read with a stamp (every one "no details" or none sent).
  - `filevault_off`, `firewall_off`: Macs (`productFamily` `Mac`) in Apple MDM's list, from their details: `false` is off;
    missing, null or not a boolean is unknown, noted, never off. An iPhone, iPad or other family is never flagged; a device
    with no family this version knows is noted. Partial: the list read in part, some Macs' details not read (an iPhone's
    unread details change nothing). Skipped: the list not read, no Mac's details read, `productFamily` not sent, no Mac
    judged (every Mac read had no value, or no device has a family this version knows: "MAC", "macOS"). With a Mosyle org a
    note says this app reads no such value from Mosyle.
  - `activation_lock_user`: Apple's device list and the Activation Lock sweep: `ActivationLockReport`'s `blocksRelease`.
    Partial: the list read in part, some devices' status not read. Skipped: the list not read, no device's status read,
    every status read unclear or a lock type this version can't place. Notes: an unclear status or such a lock type.
  - `quiet_service`: the services: `ServiceHealth`'s `quiet` group, which is `QuietServices` with `days` the threshold (more
    than the threshold by the instant; never connected; a stamp that can't be read; `DELETED` never). Partial: the list
    read in part. Skipped: the list not read; `lastConnectedDateTime` not sent (a default-fields read). Note: `status` not sent.
  - `migration_deadline`: Apple's device list: `MigrationReport`'s rows with a known status other than `SUCCESS` whose days
    left, as the report counts them (rounded down), are at most the threshold, or that are past the deadline (its
    `pastDue`). A deadline that reads 14 days left is near at 14. Partial: the list read in part. Skipped: the list not
    read; every device unknown (a status near or past this version doesn't know, or a deadline that can't be read).
    Unknown or missing status near or past, and a deadline that can't be read: noted, not judged.
- **Subjects** are a serial or an id, never a name: an Apple device's id (Apple sets it to the serial), the serial Apple MDM
  or Mosyle lists, a service's id. **A device with no serial is keyed by the id its MDM lists it by**: a Mosyle device by its
  UDID (the adapter's id: the same whether `serial_number` is "", null or missing, so the key holds; it changes once if
  Mosyle later learns the serial, and the old finding then ages out after 30 days unseen), an Apple MDM device by its
  `mdmDevices` id. Whether that id is stable between reads is not known (apple-reads, "Assumed, check live"): if it changes,
  findings churn and dismissals never stick. `NeedsAttention.isIdentifier` is the store's
  rule, moved here so both check by one: a finding whose subject fails it (a Mosyle serial with a space) is shown, left out of
  `subjectsToRecord`, and said ("can't be kept for later").
- **Thresholds**: `NeedsAttention.Thresholds` has no defaults: `LocalSettings.Thresholds` holds them (Reports doesn't import
  Orgs) and AppModels passes them. Each is measured from `now`; a finding from a snapshot carries the snapshot's time.
- **Words**: counts agree with their nouns ("1 device has", "1 ACTIVE coverage has", "1 Mac has"), and FileVault and the
  firewall are named as nouns ("no firewall value"), each held by a test.
- **Not read yet** (what the rules wait for): the AppleCare and Activation Lock sweeps, and every Apple MDM device's
  details (the Apple MDM screen reads 50 per load, `detailLimit`), come with the collectors; until then those rules are
  skipped (nothing read) or partial (some read) and say how many devices weren't read. The Mosyle-service setting is stored
  per client in `settings.json` (the screen PR, below). Mosyle reads no FileVault or firewall value.
- **Decisions, and who made them.**
  - The operator's build order (2026-11-07, plan §8.0): deterministic rules in Reports, a model never deciding what's
    overdue, the eight rules, and a rule needing Mosyle skipped and said for a client without it.
  - The operator, 2026-11-20: a per-device rule over a partly read list shows what it found, marked partial, and doesn't
    record it ("Show what it found, marked partial (Recommended)"); every device in Apple MDM or Mosyle that Apple doesn't
    own is flagged by the "not in Apple" rules, personal (BYOD) or not ("Flag them all"); a finding whose value went unknown
    is forgotten after 30 days ("Yes, forget after 30 days (Recommended)"); the thresholds keep their defaults, check-in 30,
    AppleCare 90, migration 14, quiet service 30 days ("Keep these defaults (Recommended)").
  - The coordinating session's proposal, for the operator to confirm: the per-client setting naming which Apple service is
    the Mosyle org (none by default, so `missing_from_mosyle` is skipped until it is set). The coordinating session's design
    of the partial verdict (a comparison is partial only when its searched side was read whole, else skipped, naming that
    list), its review findings of PR #35 (nothing judged is skipped; `notSent` honoured; a Mosyle device with no serial
    treated as Apple MDM's is; default-ignorables and noncharacters refused), and its decision of 2026-11-21 from the
    delta review: a "missing from" rule whose searched list holds devices with no serial is partial, not skipped, and the
    "not in Apple" rules flag serial-less devices (the operator's "Flag them all").
  - The executor's, for review: a rule per provider half (and FileVault apart from the firewall), so a skipped half or a
    dismissal never stands for the other; an item read whole with its value missing noted while the rule is judged; the
    migration rule's edge on the report's days; Apple MDM's missing check-in as unknown where Mosyle's reads as never;
    `.read(nil)` for Apple's "no details"; `Expiring.device` and `unreadableEndDevices`; the identifier rule moved to
    Reports; a sweep that read none of the devices a rule needs counts as not read (skipped), one that read some as
    partial; a service of a type this version doesn't know treated as one with no type; the partial line worded for its
    cause; "not in Apple" still skipped when no device has a serial; a gone device's coverage beside the fleet.
- **Decided in the screen PR**: which org a client-level rule's findings are recorded under in `seen(org:)`: the client's
  Apple org (the coordinating session's decision; "The Needs-attention screen", below).

### The Needs-attention screen (branch `phase-3-attention-screen`)

Needs Attention (`App/Screens/NeedsAttentionView.swift` over `AppModels/NeedsAttentionModel.swift`, `ScreenModels.attention`): its own sidebar
section and an Overview card (**the operator's Q6**). Every rule of "Needs attention rules" (above), in order, with its verdict, what it found,
why it couldn't judge more, and where its data came from; Dismiss and Snooze; a CSV. `ABAPIT_SCREEN=needs-attention` draws it for the
screenshot run.

- **Where each rule reads** (`NeedsAttentionModel.source(of:)`): one source per rule, never a live list mixed with a snapshot's.
  - **Live**: the lists the Devices and Mosyle screens read (`DevicesModel`'s devices, services and, new here, each service's own device list as
    its read ended, `serviceDevices`; `MosyleModel`'s devices, a column Mosyle refused or wasn't asked for being `notSent`). Missing from Mosyle,
    in Mosyle and not in Apple, Mosyle check-in, the quiet service, the migration deadline. Loading the screen asks those models for their
    reads (the reads their own screens make); nothing new is read.
  - **A sweep's snapshot**: AppleCare, Activation Lock and the Apple MDM details (check-in, FileVault, the firewall) read **the snapshot the Reports
    screen's rule picks** (`ReportsModel.read`, now shared and keyed by resource: the newest attempt, used marked part when it read some, else the
    newest that read any, with the newer failure said) with **that snapshot's own list** (`devices`, or `mdm_enrolled` for the details, as the
    collector swept them). The per-device maps are the Reports screen's own (`ReportsModel.coverage`, and `lockReads` and `detailReads`, moved
    out of `build` or added beside it): a device the snapshot names in `unread` is not read; in a whole copy, or a part read whose `unread` can be
    trusted, a device with no item was read (no AppleCare record; Apple's "no details", `.read(nil)`); otherwise it isn't reached.
  - **Apple MDM's list from a snapshot**: missing from Apple MDM and enrolled in Apple MDM but not in Apple read `mdm_enrolled` from the snapshot
    the same rule picks, with that snapshot's own devices, services and service device lists (`assignments`, grouped by `serverId`: one read covers
    every service, so a part read of it is every service's part read). **This screen never starts the Apple MDM screen's read**, whose 50 detail
    reads it wouldn't use; an Apple MDM list compared with a live one would call a device enrolled since the snapshot missing (the executor's
    decision). A School org's five Apple MDM rules are skipped: "Apple School Manager's API has no Apple MDM devices to read".
  - No snapshot read the resource: the rule is skipped, "No snapshot has read AppleCare coverage, so this rule judges nothing. It isn't zero:
    nothing was read." with how to take one; a history that won't open skips the snapshot rules with its words, and the live rules are still judged.
  - **The screen never starts a sweep or a snapshot**, and asks Apple for no detail (`snapshotRulesReadTheirSnapshotsOwnListsAndNoSweepIsSent`).
- **What is kept** (**the operator, 2026-11-20**): `SnapshotStore.seen` is called with a rule's `subjectsToRecord`, which is non-nil only when the
  rule was **judged over a complete read**; a partial run's findings are shown, marked partial ("Found over a part read: not kept"), and never
  kept; a skipped rule calls nothing, not even `seen([])`, which would age its findings (`aSkippedOrPartialRuleNeverAgesItsFindings`). `at` is
  the evaluation's time, as the store's contract says.
- **Which org a finding is kept under** (**the coordinating session's decision**): every rule under the client's **Apple org**, the rules that
  span Apple and Mosyle included (every such rule needs the Apple org, and it is where the device lives); **Mosyle check-in**, which reads Mosyle
  alone, under the **Mosyle org** (`NeedsAttentionModel.keeper(of:)`). The findings read back are the Apple org's for its rules and the Mosyle
  org's for Mosyle check-in; another client's are never read or written.
- **Where each line's source words come from**: a rule's source lines are those of only the reads it makes (Apple's devices, the services with their
  device lists, Mosyle's devices; or its snapshot's lines), never another list's. Mosyle's line says when it was read and how old it is, or that it
  was read in part or not at all, and why.
- **The counts, never "nothing open" over less than a whole read** (the review of PR 43, invariant 8): `Summary` (the card's and the screen's words,
  held by `nothingOpenIsNeverSaidOverAPartRead`) counts as clear only the rules judged over a whole read; the rules judged in part are said apart
  ("1 rule judged in part: not every device was read, so it may have missed some, and what it found isn't kept."); the skipped ones are counted;
  and a rule skipped only because a list it reads, or the history, was still being read is "reading", never "skipped" ("Reading: 11 of 12 rules wait
  for a list that is still being read."; the first paint said "12 of 12 rules skipped"). **Only that** (the delta review): a rule one of whose lists
  failed, was refused or can't be read (no Mosyle org), or "missing from Mosyle" without a setting it can use, is skipped with that reason even while
  another of its lists still loads (`aFailedListBesideALoadingOneIsSkippedNotReading`: Mosyle refused beside Apple's devices loading, the services
  refused beside Mosyle loading, the setting Not set, no Mosyle org).
- **When it evaluates**: `load()` reads the history and evaluates; the screen and the Overview's card evaluate again whenever what the rules read
  changes (`inputKey`: each list's state and count, the history's read, the setting, the thresholds). A list still being read is one key however
  many pages have come, so the rules aren't run and recorded again for each page. Recording the same subjects again only moves `last_seen`.
  While what is shown was judged over less than is held now, the screen and the card say "Judging again: …" (`updating`), never the older
  counts as current (the first CI picture of the card said "12 of 12 rules skipped" beside a device list already read).
- **Dismiss and Snooze** (**the operator's Q10**): writes to the local history only (`SnapshotStore.dismiss`, `snooze`), under the finding's
  keeper. **Bound to the org it was evaluated under** (the review of PR 43): each finding carries its keeper's org id (`Finding.keeperOrg`), and a
  Dismiss or Snooze whose keeper is no longer the active client's org, a finding held from before a switch or a switch between the click and the
  write, is refused and writes nothing (`dismissAndSnoozeAreBoundToTheirOrg`). A finding held from before a switch says so ("it was found for an
  organization that isn't the active client's now, so nothing was changed"); a refusal caused by a switch while it waited isn't shown on the new
  client's screen, which a switch clears. A dismissal holds until the finding clears (the store keeps it while the finding is seen, and forgets it 30 days unseen); a snooze holds
  until its date (a week, 30 or 90 days on screen; a date not after now is refused in words). Both are off, with the reason, for a finding not kept
  (found over a part read, an id the store can't keep, or a history that can't be written); a dismissed or snoozed finding is hidden, and shown
  with "Show dismissed and snoozed (N)". No undo for a dismissal yet (the store has none).
- **A history that can't be written** (`.readOnly`, `.notWritable`): what was found is shown, first seen from rows kept before is still read, and
  the screen says "What was found isn't kept for later (first seen, Dismiss, Snooze): " and the store's own words; a Dismiss or Snooze says
  "Not dismissed: " and the store's words (`anUnwritableHistoryIsSaidInItsOwnWords`, both cases).
- **The Mosyle service setting** (**the operator's Q7**: a per-client local setting, none by default; **where it lives is the coordinating
  session's proposal**): `settings.json`'s `mosyle_services`, client id to `{"service": <the Apple service's id>, "mosyle_org": <the Mosyle org's
  id>}` (**the Mosyle org's id is the coordinating session's decision**, from the review of PR 43), through `LocalSettings` (`mosyleService(for:)`,
  `setMosyleService(_:mosyleOrg:for:)`, which refuses a name or words, `notAServiceID`). Only ids are kept: the name is read from Apple each time.
  - **Stale, said, never used**: an entry made for another Mosyle org than the client's now (its Mosyle org was replaced), and an entry in the shape an
    earlier build of this branch wrote (the service's id alone: whose it was can't be told), skip "missing from Mosyle" with why and ask for it to
    be chosen again (`aStaleSettingIsSaidAndNotUsed`).
  - **Dropped with the client's orgs**: removing the client, or removing or separating its Apple or Mosyle org, drops its entry
    (`OrgsModel.dropMosyleServices`), after the org change, which stays whole or not at all on its own and drops nothing when refused; a settings
    file that can't be written keeps the entry and Settings says so (`settingsProblem`); such an entry still reads as stale where its Mosyle org
    differs, and as "isn't among the services" where Apple doesn't list its service (`aClientsSettingGoesWithItsOrgs`, five cases). A move drops the
    entries of the client the org left and the client it is in now, which a separation makes on an id another client may have had
    (`aSeparatedOrgsNewClientNeverKeepsALeftoverEntry`). **Replacing a Mosyle org's credentials drops its client's entry** (the coordinating session's
    decision: new credentials may be another tenant's under the same org id; a rename alone keeps it; `newMosyleCredentialsDropTheClientsEntry`).
    An org added into an existing client drops nothing (the coordinating session's decision): that client had no org of that kind, so it couldn't
    have had a usable entry, and a leftover one names another Mosyle org and reads as stale.
  - **Couldn't be read, never written over**: a `mosyle_services` that isn't an object, or this client's entry of another shape, reads as
    "couldn't be read". The screen says so in the rule's skip, never "isn't set"; Settings can't choose, a choice is refused, and the file is left as
    it was (`aSettingThatCouldntBeReadIsSaidAndNeverWrittenOver`). The thresholds are read either way: a bad `mosyle_services` no longer costs them.
  - **A hand edit is kept**: a choice goes through `OrgsModel.changeSettings`, which reads the file again, makes the one change, saves and adopts what
    was saved (`settingTheServiceKeepsAHandEdit`); `LocalSettings.save` writes its value whole, and its comment now says so. The screen reads the
    file again at each load (`OrgsModel.reloadSettings`), and says when the file couldn't be read and the default thresholds are used. Settings shows it (a "Needs attention" section) only when the
  active client has both an Apple org and a Mosyle org; the choices are the services Apple lists now, by name and type. Not set: "missing from
  Mosyle" is skipped and says the setting isn't set. An id Apple no longer lists is said in Settings ("isn't among the services Apple lists now")
  and the rule is skipped ("The service set as your Mosyle org isn't among the services Apple listed"), never judged against nothing. The demo
  and the tests keep it in memory.
- **Thresholds** (**the operator's Q8**: the defaults stay): read from `settings.json` (`LocalSettings.Thresholds`). Settings has no editor for
  them yet.
- **One client at a time**: a client or org switch clears everything at once (lines, kept findings, sources, notes, "show hidden"), and a read or
  an evaluation that returns after a switch is dropped (its generation guard; `aReadOrAnEvaluationThatReturnsAfterASwitchIsDropped`, a hook at
  each stage). A Mosyle org on screen says where Needs attention runs from; its sidebar is unchanged.
- **The Overview's card**: counts only, no serial or name: each rule with open findings and how many ("(partial)" when not kept), and "N of 12
  rules skipped: open Needs Attention to see why.", with `Summary.words` above; a dismissed or snoozed finding isn't counted. Its button opens the screen. To count, it
  loads what the screen loads: the Devices read the Overview makes anyway, the history, and Mosyle's devices when the client has a Mosyle org
  (the Mosyle screen's read, one more on the Overview than before).
- **Caps** (invariant 7, 8): a rule lists at most 200 findings and says "Showing 200 of N: the rest are in the CSV export."
- **CSV** (`ExportPolicy.needsAttention`: `verdict`, `rule`, `title`, `reason`, `status`, `firstSeen`, `dataFrom`, after the subject as `id`):
  one row per finding, dismissed and snoozed ones included with their state, and one per rule that found none or wasn't judged, so the file is
  never a bare header. `verdict` leads ("judged", "partial: <why>", "skipped: <why>"), so a partial row says so, as the reports' `listRead` does.
  The other cells are this app's words and dates, and carry what the rules' words carry from what was read: a service's name as Apple sent it
  (`serverName`) and a check-in or connection stamp this app couldn't read, as sent (through `shownJSON`, so a value under a secret's name is
  withheld). `dataFrom` joins the source lines of only what that rule reads (a Mosyle check-in row names Mosyle's read and its age, a quiet
  service the services read; `eachRuleNamesOnlyWhatItReads`). Cells go through the one writer and its formula guard, and the denylist drops a
  column whose name looks like a secret's. The name is `needs attention <day>.csv` (UTC), led by the client's name only when the app shows clients (`ScreenWords.filename`).
- **The demo** (DEBUG only): the demo fleet's own data gives the rules real findings (its quiet services, its migrations, Mosyle's devices); the
  demo's Mosyle service is set in memory, so "missing from Mosyle" is judged; `DemoHistory.seedAttention` puts two quiet services first seen
  twelve days back, one snoozed for a week, into the demo's memory store. Nothing is recorded in the real history: the demo's history is in memory.
- **Screenshot**: `docs/screenshots/needs-attention.png` (CI's `needs-attention` run), and the refreshed Overview and Settings pictures.
- **Decisions, and who made them.** The operator: its own section and an Overview card (Q6); the Mosyle service a per-client local setting, none
  by default (Q7); the thresholds' defaults (Q8); a dismissal until the finding clears, a snooze until a date, forgotten after 30 days unseen
  (Q10); recorded only when judged whole, shown partial, skipped said (2026-11-20). The coordinating session: the setting in `settings.json`,
  keyed by client id, ids only, shown for a client with both orgs, a stale id said and the rule skipped; a spanning rule kept under the Apple org,
  a Mosyle-only rule under the Mosyle org; from the review of PR 43, the Mosyle org's id kept in each entry, an entry for another Mosyle org or in
  the earlier shape stale and said, and an entry dropped with its client's orgs (replacing the executor's "a reused client id reads as stale").
  The review kept every other executor's decision below. The executor's, for review: one source per rule, Apple MDM's list (both comparisons) from a snapshot
  with that snapshot's own lists rather than the Apple MDM screen's live read; the details' map by the coverage rule; Snooze's three lengths;
  `verdict` as the CSV's first column; a Mosyle org on screen not reaching the screen (its sidebar unchanged); the card's words; the section after
  the Overview in the sidebar.
- **Live checks** (for the operator, read-only, through `live-verify`): the screen over the real client after a snapshot with each sweep ticked:
  each rule's verdict and source line; "missing from Mosyle" after setting the Mosyle service in Settings; a Dismiss and a Snooze surviving a
  relaunch; the CSV's name and panel words with one and with several clients.

### Reports

- **An export names its columns** (invariant 11): `CSV.text(items, columns:)` takes an
  `ExportPolicy.Columns`, which only the Reports module can make, so a screen exports one of the fixed lists in
  `ExportPolicy` (`devices` today) and an every-key list doesn't compile outside Reports. abapit's union of
  keys is `CSV.union`, internal, for the parity golden only. `ExportPolicy.isSensitive` is the second defence,
  with or without `includeNotByDefault`: it drops a listed column whose folded name (NFKD, then lowercased,
  then letters and numbers by general category, less the modifier letters NFKD leaves) holds a secret stem.
  `notByDefault` is read folded the same way and matched whole, so `last_connected_ip` stays out unasked as
  `lastConnectedIp` does, and `lastConnectedIpCount` isn't held back.
  The allowlist names top-level keys: a listed column whose value is an object or a list of objects (a user's `phoneNumbers` and
  `roleOuList`; a Mosyle device, user or group field sent as one) is written as JSON with every key inside it. `CSV.text` reads the
  denylist inside the cell too (`ExportPolicy.withholdingNested`): a member under a sensitive key, at any depth, is written as
  `AuditEvent.withheld`, a string that holds JSON text of an object or a list is read and walked the same way, and an id cell that
  is a container's text (Mosyle's adapters take an id as Python's `str()`, held to the goldens) is withheld whole. Any other string cell that starts with `{` or `[` and is not JSON (Python's `str()` of an object, as the reconciliation's `serial` is) is withheld whole if it holds a stem and written as it was if not; an id that starts with a bracket (`[Contractor] Pat`) is withheld whether or not it holds one, a known false positive. Still open: a key
  inside a cell whose name holds no stem is written (`key` and `pin` alone are not stems: keyboard, monkey, pinned and shipping would
  go, and a Unicode look-alike the fold doesn't map is not read as its letter), and `MosyleAdapter.device`, `user` and `group` keep a
  container as sent (RULE-FEEDBACK 2026-11-11 and 2026-11-28).
- **The writer works by Unicode scalar**, as Python's `csv` does: quoting is decided by a `,`, `"`, CR or LF
  scalar, and every `"` scalar is doubled.
- **The formula guard** is abapit's (a tab, a CR or `=+-@` first) plus a listed deviation: a cell whose first
  visible scalar is a trigger or reads as one. Visible means not in `check_text.py`'s invisible set (Cc, Cf,
  Zs, Zl, Zp, default-ignorable, U+2800), which holds Python's, .NET's and Java's whitespace. Reads as one:
  U+2212, or a compatibility form starting with `=+-@` or U+2212 (full-width, small, super- and subscript
  forms). `csv.json` lists both sets and `theGuardsSetsAreTheGoldens` holds Swift to them scalar by scalar.
- **Find** trims Python's whitespace (`str.strip()`), the set the serials golden lists, lowercases as
  Python's `lower()` does (`Find.lower`: Swift's `lowercased()` plus Unicode's Final_Sigma rule), and matches
  by code point (UTF-8 bytes), as Python's `==` and `in` do. It matches the device's id and abapit's eight
  identifier fields (`OrgDevice.identifiers`), never a model, family, status or other attribute. Only the
  query is stripped, never an identifier, and every exact hit counts, so an order number shared by several
  devices filters the table.
- **`device_stats`** counts a breakdown by the name shown: Python's `Counter` keys by value (a listed
  deviation, one fleet in `reports.json`). **`AssignmentSummary`** keeps serials as sets of UTF-8 bytes, as
  Python's sets compare code points; the denylist finds a stem in the folded key's bytes.
- **The audit views** (`AuditView`) are fixed sets of `AuditEventType` cases (`eventTypes`; `types` are their
  strings), so the compiler holds each to a type Apple documents and the 50 strings are written once, in AppleModels
  (Phase 2a review L6): abapit's Subscriptions and Device Lifecycle sets (held to the golden's `audit_types`, byte for
  byte and in order) and the new Access & Security. `otherTypes` holds the types no view shows, and
  `everyContractTypeIsPlacedOnce` holds each of the contract's 50 types to exactly one place, so a type Apple adds
  fails a test until it is placed.
- **`AuditDigest`** is abapit's `audit_digest` over Apple's `auditEvents` resources: the set's events newest first
  by instant (a listed deviation: abapit sorted the strings), equal instants in input order, undated events last;
  a count per type over the sorted rows; types matched by bytes. `recent` is the newest `recentLimit` (10) by
  instant, where abapit's dashboard showed the API's first ten. It takes `Resource`s: the client's `AuditEvent`
  pages hand theirs over as `.resource`, and a typed overload waits for a caller it would save code for.
- **`QuietServices`** lists the services more than `days` days of 86,400 s past their last connection (exactly
  `days` isn't), and those that never connected or sent a stamp that isn't a date (said apart: `never`, `unreadable`),
  most stale first; a `DELETED` service is skipped.

### Diff, coverage and fleet age (phase 3)

- **`SnapshotDiff.diff(old:new:)`** is abapit's `diff_snapshots` over two in-memory `Snapshot`s (`{resource: {id:
  attributes}}`, kept as `JSONObject`s, so an NFC and an NFD id stay two). Resources, ids and fields are ordered by
  code point (`Python.precedes`) and are distinct by bytes; a field missing from one side reads as null. Numbers
  compare by value without `Double` where both are integers: `2**53 + 1` differs from `2**53`, `10**16` equals `1e16`
  (an integer against a float compares the float's exact integer value). The store that fills a `Snapshot` from SQLite
  is the History module's. `SnapshotDiff.label` is `item_label` (no golden: abapit's web layer calls it; held by tests).
- **Two listed deviations** (the operator's decisions of 2026-11-20, in the golden's `abapit` field; `DIFF_DEVIATIONS`
  is 6 cases): a boolean is not a number, so `true` against `1` is a change (asked "should swiftabapit report true <-> 1
  as a change", answer "Report it (Recommended)"); an item is changed only when a field really changed, so `null`
  against a missing field is no change and yields no item (answer "Only real changes (Recommended)"). `1` against `1.0`
  is still no change. Two `NaN`s are equal (abapit's `json.loads` shares one `NaN` object and a
  container's `==` takes identity first, so abapit sees no change either; only a `NaN` that is itself a field, in an item
  with another change, abapit would list, since `nan != nan`; the port treats it as no change: **a listed deviation**,
  unreachable from Apple's or Mosyle's JSON, with no golden case). The generator's
  `strict_equal` has the same blind spot: a golden case for `NaN` is a follow-up for the generator.
- **`CoverageReport`** is `coverage_report`: an `ACTIVE` record (exactly) covers its serial; an end between now and
  now + days, both ends included, to the microsecond (`Instant` works in whole microseconds, as a `Date`'s `Double` can't);
  `days_left` is `timedelta.days` (floor); soonest first; equal days keep the order of the records as the device list reaches them (the device list's order, then keys matching no listed device by bytes, then the record's own order within a device; abapit's was the flat list's order, and the two agree on the goldens: **a recorded deviation**). Added, not in abapit: `notRead`, the
  devices whose coverage wasn't read (see "Read as the fleet reports do" below); never `uncovered` (an unread device is not
  an unprotected one); with every device read it is abapit's.
- **`FleetAgeReport`** is `fleet_age_report`: age is `timedelta.days / 365.25` (days floored) from `orderDateTime`, else
  `addedToOrgDateTime` (a value that is empty or doesn't read as a date falls through, but `ordered` shows the order
  text when it is truthy, even unreadable); `ageYears` is `Python.round1`, and candidates (age at least `years`)
  sort by that rounded age, descending, ties in input order. Deviation, the generator's correction (`FLEET_AGE_DEVIATIONS`,
  2 fleets; not one of the operator's two diff decisions): a device ordered more than 365 days ahead is "< 1 yr", never a
  candidate; abapit's
  `bucket_labels[min(int(age), 4)]` read `int(-1.2) = -1` as "4+ yrs". The clamp is on the bucket only: an age is never
  clamped, so a device ahead by days is not a candidate even at `years` 0. The generator's correction is right only for
  `int(age) = -1` (a device 366 to 730 days ahead): a case 731 or more days ahead (`int(age) = -2`, abapit's index -2, "3-4
  yrs") would be corrected from the wrong bucket. A follow-up for the generator; the port clamps every negative to "< 1 yr".
- **Read as the fleet reports do** (follow-up to the reviews of #29 and #31). Both reports take the device list's
  `ListRead` (default `.whole`) and the coverage sweep's reads as a map by device id (`DeviceRead<[Resource]>`: the device's
  own records, or `.notRead(why)`); a device with no entry is not read ("the sweep didn't reach this device"), the rule
  `WarrantyReport` uses. A device not read is in `CoverageReport.notRead`, and has `covered` nil in `FleetAgeReport`
  (counted in `notReadCandidates`, never in `uncoveredCandidates`); it is never covered and never uncovered. `words` says the list's
  read state first, and a list that wasn't read says only that (no zero counts). Both CSVs lead with a `listRead` column
  ("read in full", "read in part: how"), written over any record attribute of that name. Records are a device's by the key
  they sit under; keys that match no listed device still count toward `expiring`, and equal `days_left` keep the device
  list's order, then the other keys by bytes. With every device read and the list whole both reports equal the goldens
  (32 coverage and 35 fleet-age cases, the same two fleet-age deviations). **Recorded deviations from abapit**: the tie order above, and a leading `listRead` column on both history CSVs (abapit's two CSVs had none). Ids are matched by bytes: an NFC id with coverage under the NFD spelling is not that device's read. `FleetAgeReport`'s map is optional: nil is no
  coverage data; an empty map is data in which nobody was read. A list that wasn't read, or was read in part, and left no rows exports one row, `listRead` saying why and every other cell empty (every fleet CSV and both history CSVs; never a bare header).
- **Bounds**: `days` is held to 0...1825 and `years` to 0...10 in the initializers, with no overflow (abapit's routes
  allowed 1...1825 and 1...10; the goldens call `days` 0 and `years` 0, so the lower bound is 0).
- **An unreadable end** (`CoverageReport.unreadableEnd`): an active record whose `endDateTime` is there and not null but
  isn't a date (a number, an empty string, text) is counted apart, as `QuietServices` counts `unreadable`. abapit quietly
  took it as never expiring: a recorded deviation with no golden case (Apple types the field as a date-time;
  none is needed). A missing or null end is still never expiring.
- **`ExportHistory`** writes abapit's two CSVs through `CSV.text`, so the allowlist columns (`ExportPolicy.
  refreshCandidates`, `coverageExpiring`), the denylist and the formula guard apply as for every export. A coverage
  record's other attributes never leave (abapit chose these seven keys too).

## Invariants & failure history

- failure-log 2026-10-16, "Swift matched Characters where Python reads code points" (Phase 1b review H1,
  M2): a quote followed by U+0301 broke CSV quoting and let a formula cell through; the export was a
  denylist that let `escrowKey`, `recoveryKey` and a full-width `TOKEN` out.

## Gotchas / stub-lies traps

- **`standardizedFileURL` drops `/private`**: Foundation turns `/private/var/…` into `/var/…`, and `/var` is a link,
  so every test folder was refused. The store takes the folder's path as given (refusing `.` and `..`), and the tests
  use the temporary folder's `realpath` (`Scratch.folder()`).
- **`SQLITE_OPEN_NOFOLLOW` refuses a link anywhere in the path** (`SQLITE_CANTOPEN_SYMLINK`, 1550), not only the last
  component: `/tmp/…` and `/var/…` fail. The app's container path holds none.
- **abapit's items alone can't tell "read and found none" from "didn't read"**: abapit's `latest_resource` showed an
  older copy as current after a read that came back empty. `counts` records every resource read, zero included, and
  `latest` answers from the newest attempt.
- **The store's own descriptor and SQLite's locks**: the store holds the database's descriptor until it has accepted
  the file (to narrow its mode after) and closes it outside any transaction. POSIX drops a process's `fcntl` locks on a
  file when any descriptor to it closes; the delta review's two-store probe (2026-11-20) found SQLite's locks on this Mac
  unaffected by such a close, and closing outside a transaction keeps it harmless either way.
- **Resource names and the keys of `errors` and `notes` are Swift dictionary keys**, which merge canonically equivalent
  strings. They are the app's ASCII constants; an item's id is never a key (items are an array, ordered by bytes).
- **The editing tool decodes JSON's `\uXXXX`**: a test literal written with `\u0301` and `\ud83d\ude00` landed in
  the file as the characters themselves, and only the test's own failure said so (`check_text.py` passes a visible
  combining mark). Write such escapes from a script, and look for non-ASCII in what you wrote
  (`grep -nP '[^\x00-\x7F]'`).
- **A snapshot keeps no custom-setting profile** (operator, 2026-10-31: what can be read again from Apple isn't kept).
  `Configuration.resource` withholds it; the profile as Apple sent it (`Configuration.received`, `package`) holds Wi-Fi
  and VPN passwords and a certificate's key, and a snapshot is SQLite on disk, outside the Keychain (invariants 3, 11).
  A collector stores the withheld resource, and no hash of the profile (a short password's hash is guessed offline).
  A collector that read `received` would fail `BoundaryTests.onlyTheListedLinesReadTheRawProfile`. A diff sees a
  profile change only through the configuration's other attributes (`updatedDateTime`). Phase 2a verifier round 2: the
  docs had named the snapshots as a use of the raw profile.

- **`String` APIs match `Character`s; Python matches code points.** `replacingOccurrences(of:with:)`,
  `contains(_:)`, `first` and `==` on a `String` see `"` + U+0301 as one `Character` that isn't `"`, and a
  CR LF as one `Character` that is neither CR nor LF. Anything ported from Python that tests or edits
  single characters goes through `unicodeScalars`. Compare bytes in tests (`Array($0.utf8)`). The same
  holds for `Set<String>` and `[String: _]` keys (canonical equivalence), which Python's sets and dicts
  don't have: key them by `Array($0.utf8)`. A dictionary the caller builds (`deviceIDs`, keyed by service ID)
  still merges equivalent keys; service IDs are Apple's ASCII.
- **A Prepend scalar joins what follows it.** U+0600, U+06DD, U+070F, U+0890, U+08E2, U+110BD and U+110CD
  are format characters (blank to the guard) and Grapheme_Cluster_Break=Prepend, so `"\u{600}=1"` starts
  with one `Character` holding U+0600 and `=`. A guard that skipped blank `Character`s would miss the trigger;
  `CSV.safe` skips blank scalars. The golden holds such a cell (verifier round 2).
- **Swift's `lowercased()` isn't Python's `lower()`** on a capital sigma that ends a word: Python gives the
  final U+03C2, Swift U+03C3, so `\u{3A3}` found an order number `A\u{3A3}` that abapit wouldn't. For every
  other code point the two agree (per-scalar full case mapping), apart from letters newer than Python's
  Unicode version. `Find.lower` applies CPython's `handle_capital_sigma` rule, which reads Cased and
  Case_Ignorable. Swift's copies of those are newer than Python 3.12's Unicode 15: they differ on the 194
  code points Unicode 15 doesn't assign, on U+0295 (no longer cased) and on U+1171E (no longer
  case-ignorable). And Apple's data calls 40 private-use scalars from U+F870 to U+F8B8 case-ignorable, which
  Unicode never does, so `Find.isCaseIgnorable` leaves private use out. A sigma followed by a combining
  mark is one `Character` with it: look for U+03A3 by scalar.
- **A golden needs two of a kind to pin an order or a merge.** One non-ASCII unassigned serial, one spelling
  per service, no JSON key needing an escape, no `-0.0`: each let a mutant through (verifier round 2). The
  hand-written `assignment_summary` and `csv` cases now hold NFC and NFD serials in one service and in one
  unassigned list with an ASCII serial between them, and dict keys with a quote, a backslash and controls.
  `FindTests` had the same gap: no fleet had two devices sharing an identifier, so keeping only the first
  exact hit survived (verifier round 3).
- **`.whitespacesAndNewlines` isn't Python's whitespace**: it misses U+001C to U+001F, which `str.strip()`
  and `str.split()` remove. Use the golden's `python_whitespace` list (Find keeps a copy; `SerialParser`
  another; a test pins each to the golden).
- **A denylist is only a backstop.** Apple adds attributes; a new one must not leave until a view lists
  it. `ExportPolicyTests` checks the Devices list is the table's columns, then `OrgDevice.fields` in order
  (a subset check let a dropped or reordered column through), and that the denylist drops none of it (a
  listed column must not vanish silently).
- **Fold order matters.** Lowercase before NFKD missed a modifier-letter or mathematical-bold `TOKEN` (no
  lowercase until it decomposes to `T`); NFKC composed `k` + U+0301 into U+1E31, and `isAlphabetic` kept
  U+0345, so `tok\u{301}en` and `tok\u{345}en` missed `token`. The modifier letters NFKD leaves are mostly
  apostrophes, primes, length marks and the tatweel, so the fold drops them as it drops `'`: `to\u{2BC}ken`
  reads `token`. Homoglyphs (U+0441, a Cyrillic es, for the `c` of `secret`) still pass: the platform has no
  confusables table, and only a constant column list reaches the denylist.
- **A drawn golden misses the edges.** The 25 drawn `device_stats` fleets never had more than 8 models, a
  non-string value, an offset that crosses a month, or an age of exactly 30 days, so five mutants survived.
  Hand-written cases go after the drawn ones (they draw nothing, so nothing drawn moves).
- **Python's `Counter` keys by value**: `True`, `1` and `1.0` are one row, `"5"` and `5` two rows both shown
  as `5`. Swift counts names, the corrected expectation; the generator builds it by running abapit on the
  fleet with each value as `str` shows it (`shown`), and records abapit's output only where the rows read
  differently (`named`), so the other fleets keep abapit's bytes.
- **`Tally`'s `==` compares `String`s**, so a test comparing breakdowns compares bytes and counts instead.
- **A number name is its JSON text**: `1.50` stays `1.50` where Python shows `1.5`. Unreachable from the
  golden (the generator writes canonical JSON) and from Apple (the three fields are strings in the contract).
- **An audit list is ordered by instant, never by its string**, and ties compare `ISODate.date`: `ISODate`'s `==`
  compares the offset too, so two spellings of one instant would not tie.
- **One quiet-service rule, on both screens**: the Overview's card counts with Reports' `QuietServices`, and since the
  Phase 2b review (L4) the Services screen's Last connected column does too (`DevicesModel.connection(of:now:)` over
  `QuietServices.lastConnected` and the same rows), so the two screens share one rule: more than 30 days by the instant
  (not whole days), a date this app can't read said as one (never "Never"), a `DELETED` service never flagged.
  `DevicesModel.quietServices(after:)`, the whole-days rule, is gone. `PanelTests.theServicesColumnIsTheOverviewsQuietRule`
  holds the column to the card's rows.
- **Spreadsheet behaviour is unverified**: whether Excel or Numbers runs `" =1"`, `"\u{200B}=1"`, a
  full-width U+FF1D or `"\u{2212}1"` as a formula wasn't tested; the wider guard costs a `'` on such a cell
  either way. A leading combining mark isn't skipped: it shows on its own, and no trimmer drops it.

## Fleet reports (Phase 3, PR #29)

Pure, deterministic reports in `Reports/`: no UI, no store, no Apple reads of their own. They take what a screen or a
sweep already read, and each says how much of it it was given. No abapit counterpart, so no golden: the tests hold them.
Files: `ReportRead.swift` (`ListRead`, `DeviceRead`, `sent`), `ActivationLockReport`, `MigrationReport`, `ServiceHealth`,
`WarrantyReport`, `ReportCatalog`, `ExportFleet` (the CSV columns and rows); tests beside the others in `ReportsTests`.

- **The input says what was read** (invariant 8). `ListRead` is `.whole`, `.partly("showing 500 of at least 800")` or
  `.notRead("why")`, and the report's first line repeats it; a list that wasn't read prints that line only, no zero counts.
  The per-device reports (Activation Lock, warranty) take the devices plus a map of reads by device id: `.read(value)`,
  `.notRead(why)`, or no entry, which a cut sweep leaves and which counts as not read. A device not read is never an answer.
- **A value Apple sent is never "not sent"**: one in another shape is shown as its JSON text (`sent`, `unreadableDate`,
  the Services screen's `jsonText`), a date this app can't read as Apple sent it.
- **Activation Lock**: groups `lock:USER` ("blocks redeploy and release"), `lock:MDM`, `lock:NONE`, `lock:other` (a type this
  version doesn't know: shown raw in rows and CSV), `unlocked`, `unclear` (read, no readable `isLocked`), `not-read`. The CSV's
  `blocksRelease` is `yes` or `no` only where it can be judged, `unknown` for `unclear` and for a lock type this version can't
  place, `not read` for a device not read. A `USER` type on a device that isn't locked doesn't block.
- **MDM migration**: groups `status:REQUESTED|STARTED|SUCCESS|FAILED`, `status:other` (raw in rows), `no-status`, `no-data`.
  **The day rule**: 24-hour periods counted from now to the deadline instant (UTC instants). Days left round down (10 periods
  ahead is 10, a second short is 9, the instant itself 0); days overdue round up (anything past is at least 1; exactly one
  period past is 1, a second more is 2). **Past due** (`past-due`) means past the deadline with a known status other than
  `SUCCESS`; past the deadline with an unknown or missing status is counted apart (`past-due-status-unknown`) and not called
  past due; an unreadable deadline is counted, shown as sent and never past due. The CSV writes an overdue deadline in its
  own `overdue` column ("overdue N days"), never as bare days, and `pastDue` says `status unknown` or `deadline not readable`
  where it can't say yes or no.
- **Service health**: `quiet` (never connected, a last-connected value this app can't read, or silent more than `days`) is exactly `QuietServices`' rows for the same services, `now` and `days` (one rule for the
  Overview's card and this report; the status is a column beside it), `healthy` is ACTIVE and not quiet, then `inactive`,
  `deleted` (never healthy, never quiet), `other-status` (raw), `cannot-judge`. Services read with default fields: `notSent`
  lists the attributes Apple sent for no service (without `status` the words say deleted services can't be told apart and are counted); a service whose `lastConnectedDateTime` wasn't sent is `cannot-judge`, never
  quiet or "never connected", and the CSV says "not sent by Apple". Days ago are whole days, truncated as the Services screen
  does (0 is "today"); a stamp after now says "in the future". The device count is the relationship's (`exactly` or
  `atLeast`), else Apple's `deviceCount`, else "not read".
- **Out of warranty** keeps four things apart: `no-active-coverage` (records, all known statuses, none ACTIVE), `no-record`
  (the read was empty: may mean no AppleCare, not expired; apple-reads, "Answered live 2026-11-20"), `status-unknown` (a record
  with no status or one this version doesn't know, none ACTIVE: raw, never estimated, never counted as out of warranty) and
  `estimated-past-limit`, an estimate: order date plus one calendar year in UTC (29 February becomes 28), made only for the
  first two. `WarrantyReport.assumption` says it wherever an estimate shows: Apple's one-year limited warranty from the order
  date; the real term varies by country and product and starts at purchase or delivery, not the order date. `not-read` gets no
  estimate. The words count devices with no readable order date. There is no single out-of-warranty number.
- **`ReportCatalog`** is the list a later Siri step maps spoken requests onto (plan §5): four reports with id, title, filter
  tokens, inputs and CSV columns (`quiet-services` isn't one: `service-health`'s `quiet` group answers it). `resolve` takes
  only known values: case and spaces around a value or its colon normalize to the canonical token (`lock:user` and
  `status: SUCCESS` work), anything else (`lock:bogus`) is a problem, so a token never silently matches nothing.
- **A quoted cell** means Apple sent a value in a shape this app didn't expect; it is shown as sent (its JSON text, with any value under a secret-looking key, at any depth, replaced by the audit payloads' withheld marker, never shown: a
  string keeps its quotes). This holds on every row kind: an `orderDateTime` that isn't a date is quoted on active,
  status-unknown, not-read, no-record and no-active-coverage rows alike, and an ACTIVE record whose `endDateTime` isn't a
  date is never exported blank: `activeCoverageEnds` reads `end date not readable: "<as sent>"`, after the latest readable
  end if there is one. A missing or null value is blank.
- **CSV**: `ExportPolicy.{activationLockReport,migrationReport,serviceHealth,warrantyReport}`. Every export leads with a
  `listRead` column ("read in full", "read in part: how", "not read: why"); a list that wasn't read exports no judgment cells
  (they say "not read"). Every value Apple sent is written as sent (a string as it is where text is expected; any other value
  as its JSON text, so a flag sent as the string `"true"` shows its quotes), yes and no only where a value can be judged
  (`isMdmMigrationCapable` is blank when not sent); a lock type sent on any row is written, and `isLocked` beside it. A past
  deadline of a migration that isn't past due says "deadline passed N days ago", never "overdue". Each cell is computed; no source
  attribute is copied beyond the named identifying ones, so a bypass code or nested secret can't leave (a canary test per report);
  the service export never carries `lastConnectedIp`.
- **Who decided what.** The operator asked for out-of-warranty and voice reports (2026-11-20) and "just add and follow the
  plan, do it where it makes the most logical sense". The design is the coordinating session's proposal. The coordinating
  session decided, after review: "unknown" and "not read" cells instead of "no"; a separate group for an unknown coverage
  status; no count lines for an unread input; catalog values normalized and unknown ones refused; one quiet rule and no
  `quiet-services` entry; reads passed by device id; past due counting only known non-SUCCESS statuses (so `SUCCESS` is never
  past due), with the day rule above; the `listRead` column. The executor's choices, for review: the UTC calendar-year estimate,
  `lock:other` and `status:other` as the catalog's names for unknown values, `ListRead`/`DeviceRead` living in Reports, a total
  migration order (readable deadline by instant, then none, then serial).
- **Not decided here**: whether Apple lists the standard limited warranty as a coverage (a live check); the estimate stays an
  estimate until then.

## Testing / live-verification status

- The import and export: `AbapitImportTests` (read-only: bytes, mode, mtime, no side file, a hot journal, a read-only folder; abapit's schema or a refusal; error text never
  carried), `HistoryTransferTests` (client-ID mapping, never by name; the policy with canaries in the stored bytes; counts and `latest`; no duplicates; a switch stops it;
  the copy), `HistoryImportParityTests` (`history.json`). The real import is the operator's live check (the Import and export section).
- The collector: `CollectorTests` (each resource as the policy keeps it; a configuration from the list, never the
  detail; a blueprint without its members; canaries for the profile's password, a package's url and description, a
  service's IP, a user's names, email, phone, job title and department, a device's IMEI, MEID, EID and MAC addresses and
  a blueprint's members, in no byte of the folder's files, and a group's name and org unit and the MDM device name in it, by
  the operator's answer; an attribute off the
  allowlist left out and counted; a package's nested strings masked; a 403 leaving the rest; error codes, never Apple's
  text; the services' default fields; the page cap, a part read, `latest` included; a list failed part-way; assignments in
  part, when every list failed, with an unsendable service id, over a cut services list, and stopped by a sign-in failure;
  a credential failure stopping the asking; an org switch, a client switch, a cancel and a rename mid-run; a switch during
  the write; a refused second run and its words after a switch; School; no org or no history; the history opened again at
  an Add; a new org's id avoiding the history's; the allowlist written out).
- The sweeps: `SweepTests` (each sweep kept as the policy says, the serial on every AppleCare record; opt-in per run; the
  details' identifiers in no byte of the folder's files, the device name kept; four in flight and never a fifth; a failed
  read asked once more and read; every device asked at most twice; a 429 slowing the limiter, the device still read and the
  learned rate recorded; four reads refused at once halving the saved rate once; a cancel and an org switch stopping further
  reads and writing nothing; a cancel during the retry pass; a part read never a good copy, a failure never "no coverage" or
  "unlocked"; the three 404s, and every details 404 counted; an unsendable serial never sent; a cut device list and a device's
  cut coverage list; a failed list; a 403 stopping that sweep only; the transport breaker; a sign-in failure stopping the
  later sweeps; details and a lock status for another serial; a coverage id six devices share; an id twice in one device's
  list; abapit's fallback id; School; the progress before the first answer and through a failure; a switch clearing the
  run's words; the estimates, one across a switch, and the estimate's held rate) and `HTTPCoreTests` (`Retry-After` holding
  the lane; one halving per throttle event; a hold extended, never shortened, by a later 429 or a token exchange's; capped at
  a minute; every `Retry-After` bounded; the write lane free; a cancelled waiter leaving at once); `AppleClientTests` (a
  cancelled list read throws; a transport failure classified for the screen models).
- The store: `SnapshotStoreTests` (what reads back; the last duplicate; `latest` answering from the newest attempt, none
  and failed included; the bounded list; one org at a time; an org with no id; prune by time with its items, counting the
  org's own only; removing an org's history; `orgIDs`; a NUL kept; a secret-looking attribute left out and counted,
  canary and all; the last good copy, empty included, never a part read that failed; an escape of half a character; a fault
  part way through a record; the folder, file and journal modes; the mode the moment the file exists; a wider folder and
  file narrowed; a linked folder, a link above it, a linked file, a link swapped in during the walk and after it, a
  linked journal; a path that isn't the store's; a newer file read-only; a row changed outside the app; text that isn't
  UTF-8) and `SchemaTests` (abapit's `SCHEMA` by SHA-256; the tables, columns, foreign key, index and views a new file
  has, and abapit's statements as SQLite keeps them; a current file isn't migrated again; abapit's file, copied or hard
  linked, refused and unchanged; a file filled after the first look refused under the lock; an empty file made this
  app's; the three views; `StoredJSON` against Python 3.12's `json.dumps(sort_keys=True)`, and the number deviation;
  `taken_at`).
- The store's parity golden, `Tests/Fixtures/parity/history.json`, merged in #28; its `schema` has the SHA-256 the pin
  holds. Its test is wired in the import PR: its reads use abapit's client-id API, and its `latest` cases encode defect
  13 (abapit's `latest_resource` passing over an empty read), so they need a listed deviation there.
- **For the import PR**: imported rows must fill `counts` (abapit's rows have none; without it `latest` passes over
  every imported snapshot).
- Goldens: `csv.json` (88 cases, 43 listed deviations: containers as JSON, and 6 for the wider guard; and
  the guard's `blank` and `triggers` sets) and `reports.json` (`device_stats` 33 cases, 1 deviation, the
  Counter fleet; `assignment_summary` 22 cases; `audit_digest` 26 cases, 15 drawn and 11 hand-written
  (`audit_edges`), 8 listed deviations: 5 rows in another order, 3 where abapit raised; and `audit_types`). The
  generator reads every expected CSV back with Python's
  `csv.reader` and fails if a cell splits, joins or starts (after blanks) with a trigger.
- Mutants for the Phase 1b fixes and verifier rounds 1 and 2 are listed in the branch's commit messages.
- Phase 3 goldens (read in Swift by `SnapshotDiffTests` (diff.json: 72 cases, 6 deviations; history.json's 7 diff reads)
  and `CoverageFleetAgeTests` (reports.json: coverage 32 cases, no deviation; fleet age 35 cases, 2 deviations); the
  rest of history.json waits for the store): `diff.json` (40 drawn + 32 hand-written
  `diff_edges`; 6 deviations, both the operator's decisions of 2026-11-20: a boolean is not a number, asked "should
  swiftabapit report true <-> 1 as a change", answer "Report it (Recommended)" (4 cases); an item is changed only
  when a field really changed, answer "Only real changes (Recommended)" (None against a missing field, 2 cases);
  abapit's output sits in `abapit`; two number cases abapit pins, 2**53 + 1 against 2**53 (changed) and 10**16
  against 1e16 (not), fail a port that compares by Double), `reports.json`'s `coverage_report` (20 + 12
  hand-written, no deviation) and `fleet_age_report` (20 + 15; 2 deviations: an order more than 365 days ahead is
  "< 1 yr", abapit's "4+ yrs" is in `abapit`), and `history.json`: abapit's `SCHEMA`, a fake database's seed rows and
  abapit's own `list_snapshots`, `latest_resource`, `snapshot_resource`, `diff_snapshots`, `latest_applecare` (37
  reads) and, in order, `prune` (8 steps). The generator holds every case of those functions, the drawn ones and
  history.json's diff reads too, to the corrected function and stops on a difference it doesn't list.
- Find has no parity golden (abapit's `/find` is in `web/app.py`, not a pure module): `FindTests` holds it,
  with Python 3.12's own outputs written in for the final-sigma cases.

## To do common tasks here

- **Change the schema**: add `Schema.toVersion2` (never edit abapit's text: `abapitsSchemaIsCopiedByteForByte`), bump
  `Schema.version`, and run it in `SnapshotStore.prepare` for a file at version 1, in the same transaction that reads the
  version again. A file above it stays read-only; a file at 0 that isn't empty is still refused.
- **Export a new view**: add its `Columns` to `ExportPolicy` (documented attributes only, nothing secret),
  call `CSV.text(items, columns: ExportPolicy.<view>)`, and pin the list and the denylist check in
  `ExportPolicyTests`. Never make `Columns.init` public: the compiler is the allowlist's enforcement.
- **Change the guard or the writer**: change `corrected_safe` or `corrected_csv` in `gen_fixtures.py` first,
  regenerate, and keep the deviation count in `everyCSVDeviationIsAContainerOrTheWiderGuard` honest.
