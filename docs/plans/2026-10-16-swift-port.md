# Plan: port abapit to a native Swift macOS app

**Status: IN PROGRESS (this line updated 2026-11-19; the build order is §8.0).** Merged to `main`: Phase 0 (PR #1), 1a
(#3), 1b (#5, #6, #7), 7a (#8), 2a (#10), 2b (#12), profile masking (#13), the build order (#14), the 2.8/1.8 contract
(#15), Mosyle's screens and the reconciliation (#16), the Mosyle org editor (#17), clients (#18), the add-org customer
question (#19), the audit log's one-type rule (#20), the services' default-fields fallback (#21: the list asks again without
the field list when Apple refuses it) and Mosyle's device columns (#22: read Mosyle's reason, learn which columns it
offers). Not built: Phase 3 (history and snapshots), Needs attention, Apple's on-device model, and every write
(Phase 4 waits for the operator's answers to the write-path design). Verified live by the operator on 2026-11-19: S1's
team build (a Personal Team, sandboxed; keychain and vault spikes passed), the first acceptance pass over Apple
Business's reads (docs/domains/apple-reads.md), and Mosyle's login, which worked; Mosyle's device list was refused
(HTTP 400) on that first check; #22's fix ran on the operator's re-check the same day: Mosyle took 32 of the 33 columns
and refused `currentconsolemanageduser` (docs/domains/mosyle.md, "Answered live, 2026-11-19"). Apple School Manager is not verified on a live tenant. Written
2026-10-16 at abapit `9875ee7` (branch `security-dependency-audit`) for agents with no session context.
Mark each phase's **Status** line as it lands. The operator's answers to §0.2 are recorded there.

This plan **supersedes** the draft `docs/plans/2026-10-08-native-mac-app.md`. That draft was never
committed; it exists only in the worktree `.claude/worktrees/youthful-ramanujan-2f615c`. Since it was
written:

- this Mac runs macOS 27.0.1 with Xcode 27.0 (27A266a) and Swift 6.4;
- SwiftGamGui (`../SwiftGamGui`, `bfdb494`) has built and live-verified the
  architecture the draft proposed;
- Apple's API moved to **Apple Business API 2.6** (2026-09-24) and **Apple School Manager API 1.7**
  (2026-09-15).

The draft's Google Workspace phases are **dropped**, because SwiftGamGui owns Workspace.

---

## How to execute this plan (read first)

1. **Read §0–§3 once.** After that, read your phase in §8 and the appendices it cites.
2. **One phase = one branch, one implementing session, one PR.** Name the branch
   `phase-<n>-<slug>`. The phase sections list the files each phase owns. Two sessions never edit
   the same files at once. §8.1 shows which phases can run in parallel and which files are
   serialized.
3. **Port behaviour test-first.** Every behaviour ported from abapit starts as a failing Swift test
   against a golden fixture generated from frozen abapit (§6.2). Then write the code. Prove the tests
   bite by mutating the code by hand and recording the mutants killed in the PR description.
4. **Review.** Before the PR, **one** adversarial review agent reads the diff. Fix each real finding
   with a test.
5. **Merge.** Merge after the single required check `ci-ok` is green.
6. **GitHub account.** Push and open PRs as **goetchstone**:
   `GH_TOKEN="$(gh auth token --user goetchstone)" gh …`. Check first that
   `gh api user --jq .login` prints `goetchstone`. Never switch the global `gh` account; the active
   one is a second account that must never appear in this repo.
7. **Stop and hand to the operator** for any of these. Write what is needed in the PR or the plan
   Status line and move on to something unblocked.
   - Anything that needs Touch ID, an Allow dialog, or a signing team in Xcode.
   - Any read or write against a live tenant.
   - Any design change to the write path (ChangeCore's executor, `WriteTicket`, Guard).
   - Any operator decision in §0.2 that is still open.
8. **Never launch the real app on the operator's screen.** Verify UI through the env-var
   screenshot harness (§6.5) or in CI.
9. **Keep it simple.** If a phase grows past its scope, stop and propose a split. Don't widen the
   phase.

---

## 0. Decisions

### 0.1 Locked (do not revisit without the operator)

Proposed by the plan's author and accepted with the plan as a whole, not asked one by one; §0.2 holds what the
operator answered. The operator can overrule any of them. L8 confirmed by the operator for now (2026-11-07).

| # | Decision | Why |
|---|---|---|
| L1 | Native SwiftUI app, **macOS 27.0 only**, Swift 6 language mode, Xcode 27 | macOS only; no `#available` branches |
| L2 | **No local HTTP server.** Outbound HTTPS to an allowlist only. **App Sandbox on** | Removes abapit's whole loopback/CSRF class (Host check, Origin check, `Sec-Fetch-Site`) |
| L3 | **One write path enforced by the compiler**: planner → held preview → operator confirm → Guard inside the executor → audited send of the **held bytes** | SwiftGamGui's ChangeCore, proven live; closes abapit's "confirm re-plans from the form" defect |
| L4 | **Secrets only in the Keychain** (data-protection keychain, this device only, user presence). Bearer tokens and JWTs live only in memory | abapit keeps PEMs on disk, Mosyle passwords in plaintext `config.json`, and tokens in `tokens.json` |
| L5 | **Zero third-party dependencies.** Apple first-party packages also stay out of the app (Appendix D). The only exception is dev-time scripts, whose output is committed | Supply chain; SwiftGamGui has the same rule |
| L6 | **Hand-written HTTP clients and Codable models**, checked against a **contract manifest** generated from Apple's DocC JSON (§3.10). No swift-openapi-generator | Apple publishes **no OpenAPI spec** for these APIs, and a generated client would hide the request bytes the preview must hold |
| L7 | **Snapshot history in SQLite through the system `SQLite3` module, using abapit's schema**, not SwiftData | Keeps "query it with `sqlite3`/Datasette" and lets abapit's `history.sqlite` be imported as is; SwiftData's Z-prefixed schema can't do either |
| L8 | **No separate CLI binary.** Scripting goes through App Intents and `/usr/bin/shortcuts run` | A CLI can't share the app's Keychain access group without its own provisioning. abapit's `token` and `assign --yes` are deliberately dropped |
| L9 | **Copy, don't share, SwiftGamGui code.** Adapt it into this repo's own package, with a provenance comment `// Adapted from SwiftGamGui <path> @ bfdb494` | `package` access is scoped to one SwiftPM package; a shared package would lose the compile-time chokepoint |

### 0.2 Operator decisions (answered 2026-10-16)

The operator answered on 2026-10-16: **D1** is repo **`goetchstone/swiftabapit`** (lowercase, public;
the Xcode project is `SwiftAbapit.xcodeproj`), display name "abapit", bundle ID
`io.github.goetchstone.swiftabapit`; **D2–D9: every bold default accepted**; **D10** added below. The
repo is set up like SwiftGamGui: rulesets (PR gate on `ci-ok` and CodeQL; no deletion or force-push on
`main`), the libFuzzer job, OpenSSF Scorecard, CodeQL, Dependabot (actions), secret scanning with push
protection, private vulnerability reporting, read-only workflow tokens.

| # | Question | Default |
|---|---|---|
| D1 | Repo, app name, bundle ID. Keychain items and the sandbox container bind to the bundle ID, so it's permanent | **Repo `goetchstone/SwiftAbapit`, display name "abapit", bundle ID `io.github.goetchstone.swiftabapit`** |
| D2 | A separate app, or a module inside SwiftGamGui? | **Separate app.** It can be sandboxed (SwiftGamGui runs unsandboxed and spawns the vendored GAM), it keeps the ABM-key blast radius apart from Google super-admin credentials, and it releases on its own schedule |
| D3 | Which Apple writes to build? | **Parity writes** (assign/unassign; blueprint, configuration and MDM-service CRUD; blueprint relationships) **plus** MDM migration activities and MDM-service certificate rotation. **RELEASE_DEVICES** gets built last, behind a per-org switch that is **off by default** |
| D4 | Which Mosyle device actions to build? | **iOS/iPadOS lost-device set**: lost mode on/off, play sound, request location. **Not built**: wipe, lock, restart, shutdown, Activation Lock on/off, `change_to_limbo`, anything sent to `groups[]`. macOS has no MDM Lost Mode; Macs get an explanation, not `lock_device` |
| D5 | Unattended scheduled snapshots? They need a key that can sign without Touch ID | **Opt-in.** A *second*, read-only API account per org. Its key is stored without the user-presence ACL. It's accepted only when every write probe returns 403 (§3.4.4) |
| D6 | Touch ID cadence | **One authentication per 600 s session**, as in SwiftGamGui. Phase 1's assertion-reuse check may lower prompts further (§3.4.2) |
| D7 | Private Cloud Compute for Foundation Models | **Off.** Serials, names and emails stay on the Mac |
| D8 | Throwaway targets for live verification | Operator lists them: a spare ABM device, scratch blueprint/configuration/MDM service, a Mosyle test iPhone, an ASM tenant if any. **With no ASM tenant, School stays stub-verified only** |
| D9 | abapit (Python) during the port | **Fixes only** from the start of Phase 1; archived with a pointer after Phase 10 |
| D10 | How much may the in-app AI do on its own? (added 2026-10-16: the operator wants to "use AI in this app to do things") | **Answered: drafts, plus a safe-actions list.** A model may read and draft any change for the operator's confirm. In addition, an **off-by-default, per-org safe-actions list** of single-device actions may run without the preview click: Mosyle **play sound** and **request location**, and **assigning one device** to a service (undo: assign it back). Each is read back first, audited with `origin = model`, and goes through the same `Executor` and Guard. Never on the list: release, deletes, wipes, locks, lost mode, migration, anything bulk. **Models: on-device Foundation Models only** (D7 stands: no Private Cloud Compute, no cloud model) |

---

## 1. Starting point

### 1.1 abapit today: the specification

abapit 0.2.0 is Python, FastAPI and Jinja: about 7.2k lines, 37 templates and 124 collected tests.
It is the reference for behaviour, not for structure. The full route-by-route parity checklist is
**Appendix B**. In summary:

- **Apple Business/School reads**:
  - devices, AppleCare, assigned MDM service, MDM services and their device lists;
  - Apple-MDM-enrolled devices;
  - users, user groups, org units, apps, packages, blueprints (with `include` and a fallback when
    the role can't read an include), configurations;
  - audit events, plus the Subscriptions and Device Lifecycle views derived from them.
- **Apple writes**:
  - assign/unassign through `orgDeviceActivities`, with activity tracking;
  - blueprint CRUD and add/remove on its 6 relationships;
  - configuration CRUD (`CUSTOM_SETTING`);
  - MDM-service create/rename/delete;
  - empirical capability probes (read probes, and write probes against the zero UUID).
- **Mosyle Business reads**:
  - devices, iterated per OS;
  - users, user groups, device groups;
  - Logs Stream (compliance, zero trust, admin actions, AV, DNS), drained into a local store.
- **Cross-provider**:
  - ABM↔Mosyle reconciliation;
  - Device 360, which merges ABM ownership, AppleCare and the assigned MDM with Mosyle's live state
    and a timeline;
  - Mosyle OS breakdown and stale check-ins.
- **History**:
  - SQLite snapshots with tables `snapshots` and `items`, plus views `devices_view` and
    `applecare_view`;
  - diffs between snapshots;
  - coverage and fleet-age reports;
  - warm start from the latest snapshot behind a visible "stale" banner.
- **Exports**: CSV everywhere, guarded against formula injection.
- **Settings**: multiple orgs, add/edit/test/probe/delete, and a demo org (84 fake devices,
  seed 42).

The pure modules port almost line for line: `assign.py`, `blueprint_plan.py`, `reports.py`,
`history.py`'s diff, and `mosyle.py`'s adapters. Treat the 124 Python tests as specifications. §6.3
maps each test file to its Swift suite.

### 1.2 SwiftGamGui: what to reuse

SwiftGamGui has 654 Swift Testing tests, a write chokepoint enforced by the compiler, and live-proven
Keychain handling. Copy and adapt the files below (L9). Paths are under `../SwiftGamGui`.

| Area | Copy from | Adapt how |
|---|---|---|
| Write chokepoint | `Packages/GamKit/Sources/ChangeCore/ChangeCore.swift`: `Origin` :14, `WriteStep`, `HeldPreview` :172 (`needsConfirmClick` :197, digest :199), `actor Executor` :269, `unfinished`/`acknowledge` :910-942. `Guard.swift`: `Risk`, `Change`, `OperatorConfirmation`, `Guard.evaluate`/`refusal` | Replace the argv with `WireOperation` (§3.8). Drop GAM-only parts: listed tasks, new-account waits, sweep tolerance, `aliasRefusal`, `deletedAccount`. Set the audit `connector` to `apple_business` / `apple_school` / `mosyle` |
| Audit | `ChangeCore/AuditLog.swift` (JSONL, `0600`, `O_NOFOLLOW\|O_APPEND`, rolls at 16 MiB keeping 10, backward chunked reader, two-layer redaction), `AuditScreen.swift` | Typed fields only; no server bodies |
| Ticket | `GamEngine/GamCommand.swift:52-54`, `package struct WriteTicket { package init() }` | Moves to `HTTPCore` |
| Source-scan tests | `Tests/GamEngineTests/WriteRouteTests.swift` (9 tests, `:45`-`:138`) | New list: who may build `WireOperation`, mint `WriteTicket`, call `send(_:ticket:)`, create `OperatorConfirmation`, touch `URLSession` |
| Keychain | `Vault/SecretStore.swift`, `KeychainStore.swift` (data-protection, `WhenUnlockedThisDeviceOnly` + `.userPresence`, shared `LAContext` in a `Mutex`, name-only index, CAS write-back, whole-or-absent sets), `Vault.swift` (600 s session on `ContinuousClock`), `Credential.swift` `Secret` :51-62, `MemoryStore.failNext` | Generalize the item key away from `Domain`/`Credential`. Add an EC **key** item kind (§3.4.1). Keep the OSStatus rule: only `errSecItemNotFound` means absent |
| Keychain gotchas | `docs/domains/secrets.md` | Read it before Phase 1. Every listed defect becomes a test |
| Siri drafts | `App/SiriIntents.swift`, `App/SiriDrafts.swift`, `App/AppShortcuts.xcstrings` | Same pattern: an intent stores a draft in an `@Observable` via `AppDependencyManager` |
| Preview UI | `App/ChangePreviewSheet.swift` (the only place an `OperatorConfirmation` is made) | Same rule |
| Composition, quit | `App/AppServices.swift` (`make()`/`demo()`), `App/AppDelegate.swift` | No GAM child processes. `.terminateLater` while the executor is busy |
| Tables | `ColumnWidths` in `App/GamGUIApp.swift`; failure-log entry 10-10 table-saved-its-own-widths | Persist hidden columns only |
| Screenshots | `App/Spikes.swift:73-115` (env-var snapshot harness), `scripts/screenshots.sh` (includes `narrow-*` smallest-window runs) | Same env-var scheme with the prefix `ABAPIT_` |
| Build, signing | `Config/Base.xcconfig` (ad-hoc default, `CODE_SIGN_INJECT_BASE_ENTITLEMENTS[config=Release] = NO`, `#include? "Local.xcconfig"`), `Config/*-Team.entitlements`, hand-written `project.pbxproj` with a synchronized `App` folder and a local package | Add the sandbox entitlements (§3.9) |
| CI | `.github/workflows/ci.yml` (hygiene on ubuntu; `runs-on: xcode-27`; a Linux fuzz container; `ci-ok` aggregator; actions pinned by SHA; `permissions: contents: read`), `codeql.yml`, `scorecard.yml`, `dependabot.yml` (actions only) | Drop the GAM steps |
| Release gate | `scripts/check_app.sh`, `scripts/check_text.py` | Exact entitlements list (§3.9). No GAM checks |
| Process | `CLAUDE.md`, `docs/FRAMEWORK.md`, failure-log format, `docs/RULE-FEEDBACK.md`, domains-runbook template, `.claude/skills/*` (start-session, pre-commit, post-failure, end-of-session, improve-rules, live-verify), `.claude/hooks/*` (credential-guard, pre-commit-check, private-terms-check, session-start-check, rules-improver-check), the `gam-command-reviewer` agent | Rename and retarget: credential paths become `*.pem`, `~/.config/abapit/**`, and the Mosyle tokens |

**Do not reuse:**

- GamEngine's GAM half: builders, `GamError`, `GamOutput`, the Python HTML and Unicode tables, `GamRunner`/`posix_spawn`, `EphemeralConfig`.
- `mock_gam.sh` and the GAM pin scripts.
- The Setup, Directory and Stores feature modules.
- The empty `Assist`, `Catalog` and `Jobs` placeholders.

Failure-log entries in SwiftGamGui that apply here:

- display name must match the bundle name;
- a parity oracle can be wrong, so take inputs from the real producer;
- inspector plus split view crashes in narrow windows on macOS 27;
- Siri phrases need `AppShortcuts.xcstrings`;
- a Table saved its own widths;
- a mock failure was invented from convention, not from the real implementation;
- two parallel branches each bent a shared mock;
- load each panel as its own `Result`;
- fail closed on unknown targets, and a quit means "outcome unknown";
- measure time bounds with thread CPU time.

Read each one before the phase that touches its area.

---

## 2. What is missing: the gap register

Research for these tables was done on 2026-10-16. Sources are in Appendix F. **[A]** = Apple docs;
**[3P]** = third party or inference; **[OD]**/**[PM]**/**[LV]** = Mosyle official docs, Mosyle's
Postman collection, live behaviour.

### 2.1 Apple API features abapit does not use

| Feature | Endpoint / field [A] | Value | Phase |
|---|---|---|---|
| **Activation Lock status** (Business 2.5, School 1.7) | `GET orgDevices/{id}/activationLockStatus` → `isLocked`, `lockType` (`MDM`, `USER`, `NONE`) | Shows which devices are locked to a person's Apple Account and so can't be redeployed or released. Can error on an internal-only lock state [A] | 1 (detail), 3 (sweep and report) |
| **Apple-MDM device details** | `GET mdmDevices/{id}/details` (type `mdmDeviceDetails`): OS, last check-in, FileVault, firewall, storage in bytes, lock/erase/lost-mode status | Posture for devices on Apple's built-in management. **abapit calls `mdmDevices/{id}`, which is undocumented**; fix it | 2 |
| App and package detail | `GET apps/{id}` (id = Adam ID), `GET packages/{id}` | Detail pages | 2 |
| User detail and full attributes | `GET users/{id}`; `roleOuList`, `employeeNumber`, `costCenter`, `division`, `phoneNumbers`, `startDateTime` | Person page; abapit never calls `user()` | 2 |
| Org-unit membership | `organizationalUnits/{id}/relationships/users` (abapit fetches it but never shows it) | OU page with members | 2 |
| Linkage-only assigned server | `GET orgDevices/{id}/relationships/assignedServer` → `{type,id}` | Cheaper in sweeps and in the Guard's re-validation reads | 1 |
| Sparse fieldsets | `fields[orgDevices]`, `fields[mdmServers]`, `fields[auditEvents]`, … on every GET (abapit uses none) | Smaller list payloads. `fields[orgDevices]` excludes the 3 migration fields, so request those separately | 1–2 |
| Blueprint include limits | `limit[apps\|packages\|configurations\|orgDevices\|users\|userGroups]` (max 1000 each) | Large blueprints | 2 |
| Audit: server-side filters | `filter[actorId]`, `filter[subjectId]` (one value each), `cursor`, `fields[auditEvents]`. abapit filters by subject on the client | Device 360 and person timelines, by actor ("what did this API key do?") | 2 |
| Audit: 2.6 event types and typed payloads | 50 types; 2.6 adds 17 enum values (its changelog says 18) (`ROLE_*`, `IDP_*`, `DOMAIN_FEDERATION_*`, `BATCH_PASSWORD_RESET_INITIATED`, `ACCOUNT_PASSWORD_CHANGED`, `TERMS_ACCEPTED`, `APPLE_SERVICES_SETTINGS_UPDATED`, `EXTERNAL_ACCOUNT_INVITED`, `ACCOUNT_IMAGE_*`). The payload lives in `eventData<Type>`, keyed by `eventDataPropertyKey` | New **Access & Security** view: roles, API keys created/revoked, IdP and federation changes | 2 |
| MDM-service health fields | `status`, `deviceCount`, `lastConnectedDateTime`, `lastConnectedIp`, `defaultProductFamilies` | "MDM service hasn't connected in N days" on the dashboard | 1 (read), 5 (write) |
| MDM-service certificate rotation and defaults | PATCH `serverCertificate {name, data(base64)}`, `defaultProductFamilies` (`APPLE_TV`, `IPAD`, `IPHONE`, `IPOD`, `MAC`, `VISION`, `WATCH`) | Rotate a service's token certificate without delete/recreate | 5 |
| OrgDevice fields | `releasedFromOrgDateTime` (single GET only), `purchaseSourceType`/`purchaseSourceId`, `productType`, `partNumber`, `isMdmMigrationCapable`, `mdmMigrationStatus` (`REQUESTED`, `STARTED`, `SUCCESS`, `FAILED`), `mdmMigrationDeadlineDateTime` | Inspector, migration report | 1 |
| AppleCare fields | `isCanceled`, `contractCancelDateTime`, `agreementNumber`, payment type `ABE_SUBSCRIPTION` | Coverage report accuracy | 1, 3 |
| **MDM migration activities** (Business 2.3, School 1.6) | `ASSIGN_DEVICES_WITH_MDM_MIGRATION_DEADLINE` (`activityTypeMetadata.mdmMigrationDeadlineDateTime`, ≤ 90 days ahead), `UPDATE_MDM_MIGRATION_DEADLINE`, `CANCEL_MDM_MIGRATION` (no `mdmServer`) | Planned MDM moves with a deadline (for example Jamf → Mosyle) | 6 |
| **Release devices** (Business 2.4 only) | `RELEASE_DEVICES`: removes devices from the org, unenrolls them from built-in management, drops them from blueprints. **Irreversible** | Retirement and resale | 6 (D3) |
| Activity status detail | status `COMPLETED`, `IN_PROGRESS`, `STOPPED`, `FAILED`; 10 `subStatus` values; `downloadUrl` (present only when COMPLETED); activities kept 30 days | Accurate tracking UI | 4 |
| Read-only built-in configuration types | 22 types besides `CUSTOM_SETTING` (WIFI, FILE_VAULT, SOFTWARE_UPDATE, …) | Show them as typed but read-only; only `CUSTOM_SETTING` is writable | 2 |
| Profile validation for `CUSTOM_SETTING` | apple/device-management `mdm/profiles/*.yaml` at `release` commit `9e7fdbe2` ("Release-v27.2") | Catch bad payload keys and platform mismatches before upload. Apple's own Create-a-Configuration example sends `com.apple.airplay.security` with `PLATFORM_IOS`, which the schema marks tvOS-only | 5 |

### 2.2 Mosyle Business features abapit does not use

These rows follow D4. The full matrix is in Appendix C.

| Feature | Operation | Phase |
|---|---|---|
| Admin audit log (non-consuming, filterable) | `/adminlogs` (no `operation`; `filter_options {start_date, end_date, idusers[]}`) [OD] | 7 |
| Device-group members and compliance | `/devicegroups` `get_info` (`options.iddevicegroup`, `security_compliance_status`) [OD, PM] | 7 |
| Custom device attributes (read) | `/devices` `list_custom_device_attributes` (top-level `os`) [OD] | 7 |
| Server-side device filters | `/devices` `list` options: `serial_numbers[]`, `deviceudids[]`, `tags[]`, `osversions[]`, `models[]`, `enrolldate_*`, `updatedate_*`, `supervised`, `specific_columns[]` [OD] | 7 |
| Lost-device actions (iOS/iPadOS, supervised) | `/lostmode` `enable` (message, phone_number, footnote), `disable`, `play_sound`, `request_location` (read back latitude/longitude via `list` + `specific_columns`) [OD, PM] | 8 |
| Device metadata and user assignment (D4: optional) | `update_device` (asset tag, tags, name, notes), `assign_device_user` [OD, PM] | 8 (if D4) |
| **Not built** (D4) | `wipe_devices`, `lock_device`, `restart_devices`, `shutdown_devices`, `enable/disable_activationlock`, `change_to_limbo`, `/variables` writes, user and user-group writes, any `groups[]` fan-out | — |

### 2.3 abapit defects the port must not inherit

| # | Defect (abapit file:line) | Swift design that prevents it | Phase |
|---|---|---|---|
| 1 | **Mosyle `activation_bypass` / `activation_bypass_mdm` (Activation Lock bypass codes) flow into pages and CSV**, because `adapt_device` passes every raw key through and `items_to_csv` exports the union of keys | Field **allowlist** in the Mosyle adapter. Request the list with `specific_columns` that excludes them. A redaction test fails if any `activation_bypass*` key reaches a model, a view, the audit log or a CSV | 7 |
| 2 | Mosyle users, user groups and device groups stop paging when a page has fewer than 500 rows, but the server may cap pages at 50, so rows after 50 are **silently dropped** (`mosyle.py` `_list_objects`) | Never stop on a short page or on `rows`/`rows_count` (whether it is the overall total or the page's count is unconfirmed; it can be an int or a string). Page until the list's own end-of-list status (`DEVICES_NOTFOUND`, `USERGROUP_NOTFOUND`, …), an empty page, a page that adds nothing new, or the cap (shown) | 7 |
| 3 | Mosyle errors inside HTTP 200 (`MISSING_DATA`, `DEVICES_NOTFOUND`, `UNKNOWN_COLUMNS`, …) become empty lists, and probe/ping report "ok" (`mosyle.py:350-368, 413-424`) | Classify `response[0].status` (or `response.status`) with typed codes. `COMMAND_SENT` and `COMMAND_SENDED` both mean success | 7 |
| 4 | Logs Stream drains **page 1 only**, with no retry. A read appears to consume what it returns (seen live once, 2026-06-18: one read returned three events, the next two returned none; Mosyle's doc does not say so), so unread pages may be lost | Drain every page until each requested type's own `TotalLogs` is 0 or its own `TotalPages` is reached (the totals are per type; this end rule is proposed, not decided: Phase 7, "7b: open before it is built"). **Persist each batch before requesting the next.** Retry with backoff, and say when a retried request may have lost a page (proposed, not decided) | 7 |
| 5 | Logs Stream compliance timestamps (`"01:00 PM - 03/12/2024"`, no timezone) are left unparsed | Dedicated parser, documented as local time | 7 |
| 6 | `abapit snapshot` and web POST `/changes/snapshot` crash on a Mosyle org (`history.py:127-128`) | Per-provider collectors; a test runs a snapshot on each provider | 3, 7 |
| 7 | Missing server-side write checks: the blueprint relationship POST, and `/assign`, which ignores the probed capability; `guard()` ignores probed read denials | The Guard checks capability inside the executor. Reads denied by a probe show "your role can't read this" | 1, 4 |
| 8 | Confirm **re-plans from the posted form** (assign, blueprint relationships) | Confirm sends the held `WireOperation` bytes (§3.8) | 4 |
| 9 | No token single-flight; `tokens.json` on disk; `abapit token` bypasses the cache | `TokenBroker` actor, memory only. No token printing | 1 |
| 10 | Secrets on disk: PEMs in `~/.config/abapit/keys/`, Mosyle token/email/password/logs token in plaintext `config.json` | Keychain (L4) | 1, 7 |
| 11 | `GET mdmDevices/{id}` is undocumented | `mdmDevices/{id}/details` | 2 |
| 12 | Audit filtered client-side by subject; demo audit types `DEVICE_ASSIGNED_TO_MDM`/`…_FROM_MDM` are wrong (Apple's are `…_TO_SERVER`/`…_FROM_SERVER`) | `filter[subjectId]`; demo data checked against the contract manifest | 1–2 |
| 13 | `latest_resource` skips a resource that legitimately became empty and serves an older non-empty copy | Latest means the latest snapshot that **collected** that resource without error, even if empty | 3 |
| 14 | Config quirks: strict `Org(**json)` breaks on new fields; editing a Mosyle org wipes its role; the logs token can't be cleared; `team_id` is not settable; removing an org orphans tokens, history and logs; demo mode writes the real config | Versioned, tolerant `orgs.json`. Every field is editable and clearable. Removing an org offers to delete its Keychain items, history and logs. Demo uses an in-memory store | 1 |
| 15 | Configuration platforms can't be cleared on edit; the configuration delete "blast radius" is only a platform count | PATCH sends the full platform list; blast radius = blueprints that reference the configuration | 5 |
| 16 | List truncation at `max_pages` is only logged | Shown in the UI as "showing N of ≥M" | 1 |
| 17 | Device 360 merges with the **first** org of the other provider | An Apple org and its Mosyle org belong to one client, which the operator chooses (§8.0, "Clients") | 7 |
| 18 | No local record of the app's own writes | Audit begin/end records (§3.8) | 4 |
| 19 | Mosyle disk-size unit unclear, and numbers/booleans arrive as strings (`"is_supervised":"1"`, `"battery":"0.81"`, `"total_disk":"64.0000000000"` GB). Several fields are JSON inside strings | Typed adapter with explicit units; JSON-in-string fields decoded | 7 |
| 20 | Write probes treat 400/404/409/422 as "allowed": a heuristic | Keep it, but label it "inferred". Run it only on an explicit **Permissions** click, because POSTs may be rate-limited hard (§3.3) | 4 |

### 2.4 Not offered by the APIs (don't build; watch for these)

- **Apple**:
  - no webhooks or notifications before Business 2.8 (2026-11-04; §8.0);
  - no `sort`;
  - no filters on lists other than audit before Business 2.7 and School 1.8 (2026-10-29), which added them to the device list;
  - **no user or group writes** (WWDC26 session 206 announced them, but the docs at 2.6 are read-only);
  - no subscription or AppleCare+ plan management (only audit events and `paymentType`);
  - app subscription licensing is "coming later";
  - no permissions endpoint (probe empirically);
  - no OpenAPI spec;
  - School has no people, classes, rosters or locations endpoints.

  The contract drift job (§3.10) reports any of these within a week of Apple documenting it (the crawl is weekly).
- **Apps and Books (VPP) licences** are a separate API. One content token binds to one MDM, so
  driving it from this app would revoke Mosyle's licences. Out of scope; show only the blueprint
  `appLicenseDeficient` flag.
- **Mosyle**:
  - no app or profile inventory, clear passcode, bulk endpoint, accounts or classes in Business (those are Mosyle Manager);
  - Mosyle Manager (`managerapi.mosyle.com/v2`) is a different API and out of scope.

### 2.5 Platform features to use

Each symbol was checked against this Mac's `MacOSX27.0.sdk` (Appendix E).

| Feature | Use | Phase |
|---|---|---|
| SwiftUI `Table` + `TableColumnCustomization`, `.searchable`, `.inspector`, `NavigationSplitView` | Device, people and content lists; Device 360 as an inspector | 1–2 |
| `alert(error:)`, `confirmationDialog`, `fileExporter` | Errors; confirms; CSV export through the sandbox's user-selected write access | 1 |
| Liquid Glass (`glassEffect`, `GlassEffectContainer`, `ToolbarSpacer`) | Standard controls only; adopt automatically. **No custom glass over dense tables** | 1 |
| Swift Charts (`BarMark`, `SectorMark`, vectorized `BarPlot`/`LinePlot`) | Dashboard, fleet age, OS breakdown. Skip `Chart3D` | 2–3 |
| `Observations` (macOS 26) | Bridge `@Observable` models to async pipelines (activity polling, Logs Stream drain) | 4, 7 |
| CryptoKit `P256.Signing` (PEM import; DER↔raw signature) + Security `SecKey` | ES256 client assertion (§3.4) | 1 |
| LocalAuthentication `LAContext` | One Touch ID per session | 1 |
| `SMAppService.mainApp` + `MenuBarExtra` + `NSBackgroundActivityScheduler` | Opt-in scheduled snapshots while logged in (D5) | 3 |
| `UNUserNotificationCenter` | Opt-in "N changes since last snapshot" | 3 |
| App Intents: `IntentModes`/`supportedModes`, `SnippetIntent`, `IndexedEntity`/`IndexedEntityQuery`, `@ComputedProperty`/`@DeferredProperty`, `TransientAppEntity`, `AppShortcutsProvider` | Read intents, snippets, Shortcuts scripting (replaces the CLI) | 9 |
| Foundation Models (`SystemLanguageModel.availability`, `@Generable`, `Tool`, `LanguageModelError`) | Drafts only (§5) | 9 |
| `Evaluations`, `AppIntentsTesting` (Xcode 27 frameworks) | Model-quality suite; intent definition tests | 9 |
| Swift Testing: exit tests, attachments (6.2); warnings, image attachments, `Test.cancel` (6.3); per-test-case repetitions (6.4) | §6 | all |
| `os.Logger` with `.private` interpolation | Logging (§3.9) | all |

---

## 3. Architecture

### 3.1 Repository layout

```
SwiftAbapit/                          (D1)
  App/                                synchronized folder; thin SwiftUI layer, MainActor by default
    AbapitApp.swift                   @main, scenes (main window, Settings, MenuBarExtra), Section enum
    AppServices.swift                 composition root: make() real / demo() (DEBUG) stubs + MemoryStore
    AppDelegate.swift                 .terminateLater while Executor busy; unfinished-write banner
    Screens/…                         one file per screen (§4)
    ChangePreviewSheet.swift          the ONLY place an OperatorConfirmation is created
    Intents/…                         App Intents, AppShortcutsProvider, AppShortcuts.xcstrings
    Debug/Snapshots.swift             env-var screenshot harness (DEBUG only)
  Packages/AbapitKit/Package.swift    one local package; the app sits outside it (L9)
    Sources/JSONAPI/                  pure: Document, Resource, Linkage, OpenEnum, ErrorResponse, Paging
    Sources/AppleModels/              pure: attribute structs + enums for Business 2.8 / School 1.8
    Sources/MosyleModels/             pure: envelope, status codes, adapters (with field allowlist)
    Sources/Wire/                     pure: WireOperation, ReadRequest, Host (shared by Planners, HTTPCore, ChangeCore)
    Sources/Planners/                 pure: assign, migration, release, blueprint rel, config, mdm svc, lost mode
    Sources/Reports/                  pure: stats, coverage, fleet age, activation lock, migration,
                                      reconciliation, timeline, OS/stale, audit digests, CSV writer
    Sources/ProfileSchema/            pure: device-management schema validation (Phase 5)
    Sources/Vault/                    Keychain store, Vault session actor, Secret, key import, JWS signing
    Sources/HTTPCore/                 Transport, HostAllowlist, RateLimiter, RetryPolicy, Paginator,
                                      WriteTicket, send(_:ticket:)
    Sources/AppleBusiness/            TokenBroker, AppleClient (reads), AppleWriteBuilders, probes
    Sources/Mosyle/                   MosyleSession, MosyleClient (reads), MosyleWriteBuilders, LogsStream
    Sources/History/                  SnapshotStore (SQLite3), LogsStore, abapit import
    Sources/ChangeCore/               HeldPreview, Guard, Executor (actor), AuditLog, AuditScreen
    Sources/Assist/                   DraftProvider protocol + FoundationModels impl (imports Planners only)
    Sources/TestSupport/              StubURLProtocol, AppleStub, MosyleStub, Fixtures, MemoryStore, FakeClock
    Tests/<Module>Tests/              one Swift Testing target per module + SourceScanTests
  Packages/AbapitApp/                 the screen models' package: AbapitKit's public API only, as the app sees it
    Sources/AppModels/                @MainActor screen models (orgs, devices, inspector)
    Tests/AppModelsTests/             invariant 8's screen-model tests
  Contracts/apple/                    business-2.8.json, school-1.8.json, guides.json (generated, committed; §3.10)
  Contracts/device-management/        profiles-27.2.json (generated from apple/device-management; masking test now, validation Phase 5)
  Tests/Fixtures/                     parity/ (golden from frozen abapit), docc/ (Apple examples),
                                      recorded/ (scrubbed live), demo/
  Config/  Signing/  Fuzz/  scripts/  .github/  .claude/
  docs/plans/  docs/failure-log/  docs/domains/  docs/RULE-FEEDBACK.md  docs/FRAMEWORK.md  docs/screenshots/
  CLAUDE.md  README.md  SECURITY.md  LICENSE (MIT)
```

### 3.2 Modules, dependency direction, access control

`JSONAPI`, `AppleModels`, `MosyleModels`, `Wire`, `Planners`, `Reports` and `ProfileSchema` import only
Foundation. No CryptoKit, Security, SwiftUI or OSLog. That keeps them buildable on Linux for the fuzz
job (§6.6).

```
App → {ChangeCore, AppleBusiness, Mosyle, History, Reports, Planners, Assist, AppModels, Vault(public API only)}
AppModels → {AppleBusiness, AppleModels, Orgs, Vault, Reports, Mosyle, MosyleModels, JSONAPI, History, Assist}   the screen models, in Packages/AbapitApp
                                                               (AbapitKit's products: its public API only); never HTTPCore, Wire or ChangeCore.
                                                               History (Phase 3): the snapshot collector records through SnapshotStore.record
                                                               Assist (Phase 9, S9.7): the Ask's pick, answered through Answers
ChangeCore → {HTTPCore, Wire, Planners, Vault}
AppleBusiness → {HTTPCore, Wire, Vault, Orgs, AppleModels, JSONAPI}
Mosyle → {HTTPCore, Wire, Vault, Orgs, MosyleModels, JSONAPI}
MosyleModels → {JSONAPI}
HTTPCore → {Wire}
History → {Orgs, AppleModels, MosyleModels, Reports, JSONAPI}   stores and reads JSON:API resources
Planners → {AppleModels, MosyleModels, JSONAPI, Wire}  (builds WireOperation via package init)
Reports → {AppleModels, MosyleModels, JSONAPI}
Assist → {Planners, Reports}                            never a client, HTTPCore or ChangeCore
```

A test parses `Package.swift` and fails on any edge not in this list. **Phase 0 change:** `WireOperation`
lives in a pure `Wire` module rather than `HTTPCore`, because Planners (pure) must build one and can't
depend on the transport (RULE-FEEDBACK 2026-10-16). `WriteTicket` and `send(_:ticket:)` stay in
`HTTPCore`.

**Access-control chokepoints.** These are `package`, so the app target can't see them.

- `WireOperation.init`. Built only by `Planners`/`*WriteBuilders`.
- `WriteTicket.init`. Minted only by `Executor`.
- `HTTPCore.send(_:ticket:)`.
- `Secret.bytes` and the `SecretStore` read methods.
- `MosyleRead`/`AppleRead` initializers. Only the read builders construct them; the read allowlist is
  in §3.3.

Source-scan tests (§6.4) back this up for what the compiler can't see.

### 3.3 HTTP core

- **Transport**:
  - one ephemeral `URLSession` per org, with cookies off (Mosyle sets `PHPSESSID`) and no URL cache;
  - HTTP/2 negotiated automatically (abapit's HTTP/1.1 `Transfer-Encoding` issue is moot);
  - `Transport` is a protocol, so tests inject `StubURLProtocol`.
- **Host allowlist**:
  - allowed: `account.apple.com`, `api-business.apple.com`, `api-school.apple.com`,
    `businessapi.mosyle.com`, `businessapilogs.mosyle.com`;
  - every redirect is refused (the operator, 2026-11-28; `willPerformHTTPRedirection`);
  - the activity `downloadUrl` (presigned, unknown host) is **opened in the browser** with
    `NSWorkspace`, never fetched.
- **Read classification**:
  - Apple reads are GETs.
  - Mosyle reads are POSTs whose `(path, operation)` is on a hand-curated allowlist: `devices/list`,
    `devices/list_custom_device_attributes`, `users/list_users`, `usergroups/list_usergroup`,
    `devicegroups/list_devicegroup`, `devicegroups/get_info`, `/adminlogs`, `/login`.
  - Logs Stream `/logsstream` is treated as a read that **consumes** (seen live once, 2026-06-18; Mosyle's doc does
    not say): it runs only from the drain task, never automatically on view (§3.5).
  - Everything else is a write and needs a ticket.
- **Rate limiting**:
  - one `RateLimiter` actor per credential, with separate GET and POST budgets;
  - Apple documents 429 but **no numbers and no `Retry-After`** [A]. Third-party reports say about
    20 GET/min and 10 POST/hour, with `Retry-After` in seconds [3P, unverified];
  - so the limiter adapts: it starts conservative, halves on 429, recovers slowly, and stores the
    learned rate per org in `orgs.json` (not a secret);
  - Phase 1's live check measures the real rate and records it here.
- **Retry policy**:
  - **reads**: transport errors up to 4 retries with backoff; 429 honours `Retry-After` (seconds or
    an HTTP date, capped at 60 s), else exponential backoff;
  - **any request**: 401 → refresh the token once → retry once;
  - **writes**: never retried, except on 429 (Apple rejects those before processing).
- **Pagination**:
  - follow `links.next`, or `meta.paging.nextCursor` with `cursor` (audit);
  - `limit` max 1000;
  - a page cap (default 200 pages); hitting it is **shown in the UI**;
  - streams pages as an `AsyncThrowingStream` so tables fill progressively.
- **Errors**:
  - decode `ErrorResponse {errors:[{id,status,code,title,detail,source{pointer|parameter},links,meta}]}`;
  - classify on HTTP status **plus** the dot-separated `code`, never on prose;
  - `APIError` cases: `.unauthorized`, `.forbidden(section)`, `.notFound`, `.conflict`,
    `.unprocessable(pointer)`, `.rateLimited(retryAfter)`, `.server`, `.transport`,
    `.mosyle(status)`.
- **Decoding** (Apple's stated forward-compatibility rule):
  - unknown keys are ignored;
  - every enum is `OpenEnum<Known>`, where an unknown value becomes `.unknown(String)` and the UI
    shows the raw value;
  - Apple's own enum lists are incomplete (`AuditEventCategory`, `AuditEventSubjectType`) [A].

### 3.4 Apple auth

#### 3.4.1 Key import and storage

1. The operator picks the `.pem` through `NSOpenPanel` (user-selected read).
2. Read it **once**: regular file only, size ≤ 16 KiB, read by descriptor (`O_NOFOLLOW`) as in
   SwiftGamGui's `CredentialFolder`.
3. Normalize, porting abapit's `normalize_private_key`:
   - CRLF/CR → LF, then strip;
   - try the label as given; on failure swap the `EC PRIVATE KEY` and `PRIVATE KEY` labels and retry;
   - golden fixtures cover SEC1, PKCS#8, mislabelled and garbage keys.
4. Parse with `P256.Signing.PrivateKey(pemRepresentation:)`.
5. Turn it into a `SecKey` (`SecKeyCreateWithData` on `x963Representation`,
   `kSecAttrKeyTypeECSECPrimeRandom`, `kSecAttrKeyClassPrivate`).
6. Store it as a `kSecClassKey` item with these attributes:
   - `kSecUseDataProtectionKeychain`;
   - `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`;
   - a `.userPresence` access control;
   - not synchronizable.

   This follows Apple's "Storing CryptoKit keys in the Keychain".
7. Zero the local buffers.
8. Tell the operator where the original file is, and offer to move it to the Trash. That is a
   separate confirm.

#### 3.4.2 Client assertion

- **Header**: `{"alg":"ES256","kid":<keyID>,"typ":"JWT"}`.
- **Claims**:
  - `iss` = team ID if set, else client ID (abapit's rule);
  - `sub` = client ID;
  - `aud` = `https://account.apple.com/auth/oauth2/v2/token` (**v2**, unlike the POST URL);
  - `iat`;
  - `exp` < `iat` + 180 days;
  - `jti` = a UUID.
- **Encoding**: base64url without padding. `.base64URLAlphabet` wasn't found in the SDK headers; if
  it's absent, write the 3-line encoder.
- **Signing**: `SecKeyCreateSignature(.ecdsaSignatureMessageX962SHA256)` returns **DER**. Convert it
  with `P256.Signing.ECDSASignature(derRepresentation:).rawRepresentation` to raw r‖s. The strict
  stub verifies the signature with the test key's public half; DER-in-JWS is the classic ES256 bug.
- **Phase 1 live check, assertion reuse**: does Apple accept the same assertion (same `jti`) for a
  second token request?
  - If yes: sign one assertion per Vault session (memory only, `exp` = 8 h). Hourly token refreshes
    then need no Touch ID.
  - If no: sign per token mint, which means at most one prompt per hour of use within D6.
  - Record the answer here.

#### 3.4.3 TokenBroker

- **Shape**: an actor per org. It merges concurrent requests into one in-flight `Task`.
- **Request**: `POST https://account.apple.com/auth/oauth2/token` with a form-encoded **body**
  (Apple's curl puts it in the query string; don't). Fields:
  - `grant_type=client_credentials`
  - `client_id`
  - `client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer`
  - `client_assertion`
  - `scope=business.api|school.api`
- **Token lifetime**: the token lasts 3600 s. Refresh 60 s early. Invalidate on 401.
- **Rate limits**: the token endpoint rate-limits too, which is why requests are single-flight.

#### 3.4.4 Unattended read-only key (D5)

- A second API account per org whose Apple role has only View permissions. Apple allows up to 50 API
  accounts with per-category permissions [A].
- Accepted only when Phase 4's write probes return **403 for every write category**: assign,
  migration, release, blueprints, configurations, MDM services, and **webhooks** (Business 2.8: `POST /v1/webhooks`,
  `PATCH` and `DELETE /v1/webhooks/{id}`, `POST /v1/webhookPings` and `POST /v1/webhookDeliveries`). A key that can
  create a webhook can stream every device change, serials included, to any URL, with nothing written to a device: it
  is no read-only key (contract-2.8 review M3; check live whether Apple's roles separate webhook management, apple-reads
  runbook, "Webhooks").
- Stored `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` **without** user presence.
- Wrapped in `ReadOnlyAppleClient`, a type with no path to `HTTPCore.send(_:ticket:)`. A source-scan
  test enforces this.
- Used only by the scheduled snapshot task.

### 3.5 Mosyle client

- **Secrets**: per org, four Keychain generic passwords with the §3.4.1 ACL: access token, admin
  email, admin password, and the optional Logs Stream token.
- **Login**:
  - `POST /v1/login` with header `accessToken` and body `{email,password}`;
  - the JWT comes back in the **response** `Authorization` header;
  - its lifetime comes from the JWT `exp` claim, falling back to 23 h;
  - **ignore the `Expires` header** (PHP's fixed 1981 date);
  - single-flight `MosyleSession` actor;
  - re-login once per read on a 401 or a 403, whichever comes first (abapit's single `relogged`, from Mosyle's
    docs; a second refusal is the error);
  - every request is checked as it is sent, by the session, the only way one carries the login (not an `Authorizer`);
  - renew 60 s early, or halfway through a shorter life; an `exp` at or before now reads as unreadable;
  - a login's 429 and 5xx are a rate limit and a server failure, not refused credentials.
  - Tokens can be IP-restricted [3P], so show that hint on 401 after a fresh login.
- **Envelope**:
  - read `response[0].status`, or `response.status` for `devicegroups` and `logsstream`, which return
    an object;
  - the top-level `"status":"OK"` is meaningless;
  - a 200 without that shape (no `response`, a string one, a status that isn't a string, a list key holding no
    list, or any page with neither a list nor its own end-of-list status) is an error, never an empty list (Phase 7a
    review and its verification);
  - a status ends a list only when it is that list's own end-of-list status; any other is an error;
  - typed codes: `MISSING_DATA`, `DEVICES_NOTFOUND`, `UNKNOWN_COLUMNS`, `NO_DEVICE_UPDATED`,
    `USERGROUP_NOTFOUND`, `LOSTMODE_NOTENABLED`, `COMMAND_SENT`/`COMMAND_SENDED`, `DEVICE_UPDATED`,
    `DEVICE_ASSIGNED`;
  - `rows`/`rows_count` may be an int or a string;
  - HTTP errors: 401 `{"error":…}`, 405 `INVALID_METHOD`; the Logs host uses a different 401 shape.
- **Devices**:
  - iterate `os ∈ {ios, mac, tvos, visionos}`;
  - `page_size` 500 (whether Mosyle honours it is unsettled: docs/domains/mosyle.md), paging as defect 2's row says, never until a `rows` total;
  - **`specific_columns` = the adapter's allowlist** (defect 1); on `UNKNOWN_COLUMNS`, asked again without the
    columns Mosyle names, else without `specific_columns`, loudly (the adapter still drops the bypass codes);
  - dedupe by serial, else UDID.
- **Logs Stream**: a single `LogsDrain` task per org, run on demand and on the scheduler.
  - It is bounded: at most N pages per run, with a time budget.
  - Each run: request all enabled `LogType`s, take page *p*, **commit the batch to `LogsStore`
    (SQLite, deduped on `kind|when|label|device|user`)**, then *p* + 1, until each requested type's own
    `TotalLogs` is 0 or its own `TotalPages` is reached: the answer has these totals per type only, never for
    the whole answer. This end rule, and whether *p* + 1 is right after a consumed page, are proposed, not decided
    (Phase 7, "7b: open before it is built").
  - Retention is configurable (default 90 days or 50k rows).
  - CSV export.

### 3.6 Concurrency

- **Package**: Swift 6 language mode, complete strict checking, explicit isolation (as in
  SwiftGamGui), plus `.enableUpcomingFeature("NonisolatedNonsendingByDefault")`. JSON decoding and
  report functions that run long are marked `@concurrent`.
- **App target**: `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`.
- Decide this in Phase 0 and never flip it later. Copied SwiftGamGui code may need small isolation
  annotations.
- **Actors**: clients and `TokenBroker`/`MosyleSession` (per org), `RateLimiter` (per credential),
  `Vault`, `Executor` (app-wide; writes run one at a time), `SnapshotStore`, `LogsStore`.
- **Bounded fan-out**: AppleCare and Activation Lock sweeps run in task groups at the limiter's rate,
  then a slow sequential retry pass (abapit's pattern). They can be cancelled, report progress, and
  run only in snapshots or on an explicit "Fetch for all", never on page load.
- **Time**: TTLs and sessions use `ContinuousClock`, which keeps counting through sleep.
- **CF types** never leave the `Vault` actor.

### 3.7 State and storage

| State | Where | Lifetime |
|---|---|---|
| Apple keys (interactive; D5 unattended), Mosyle token/email/password/logs token | Keychain (§3.4.1, §3.5) | Until the operator removes them |
| Org profiles: id, name, provider, scope, client ID, key ID, team ID, role, capabilities + probed date, learned rate limit; and the clients the orgs belong to (§8.0, "Clients"; an old `paired_org` is kept only until Settings has shown how it was grouped) | `Application Support/<App>/orgs.json`. Versioned, tolerant decode, `0600`, atomic write (SwiftGamGui's `SignatureStore` pattern) | Persistent; **no secrets** |
| Bearer tokens, Mosyle JWTs, signed assertions | Actor memory | ≤ 1 h / 24 h / 8 h; gone on quit |
| Read caches | Memory, keyed `(orgID, generation, resource)` with `fetchedAt`; LRU-bounded | Session. **Stale data always shows its age** |
| Held previews | Inside `Executor`. Single use, 15-minute TTL, at most 8 held, cleared when the generation changes | Memory |
| Audit log (this app's writes) | `Application Support/<App>/audit/*.jsonl` | Persistent |
| Snapshots | `Application Support/<App>/history.sqlite`. abapit schema + `schema_version` + `org_id` column; views `devices_view`, `applecare_view`, plus new `activation_lock_view` | Persistent; retention keeps N per org |
| Mosyle logs | `LogsStore` tables in the same SQLite file | Retention (§3.5) |
| Model drafts | Memory | Never persisted; the audit records only the `origin` |

The storage root is **injected** and never read from a global, so tests can't touch the real
container (SwiftGamGui failure-log 2026-09-25).

### 3.8 ChangeCore: the only write path

This is ported from SwiftGamGui and generalized from argv to HTTP.

- **`WireOperation`** is a fully built request:
  - method, host, path and query;
  - content type and body **bytes**;
  - target canonical IDs (serials, blueprint ID, Mosyle UDIDs);
  - a `kind` (e.g. `.assignDevices`, `.releaseDevices`, `.lostModeEnable`) with a `minimumRisk`.

  Auth headers are added at send time and are excluded from the digest.
- **`Plan`** = changes + no-ops + unknowns + blast radius + `[WireOperation]` + **preconditions**
  (for example, "C02X is assigned to server A" or "blueprint B has app X").
- **`HeldPreview`** = plan + org ID + generation + origin (`form`/`siri`/`model`) + creation instant
  + SHA-256 digest of the serialized operations. `needsConfirmClick = origin != .form || risk ≥ .high`.
- **Confirm** names a preview ID and nothing else. Typed confirmation:
  - the canonical name, for deletes;
  - the device count, above 25 targets;
  - the org name plus count, for `RELEASE_DEVICES`;
  - the device name, for lost mode.

  **The executor sends the held bytes.** It never rebuilds.
- **Guard** (inside `Executor`) checks, in order:
  1. single use;
  2. org and generation;
  3. TTL;
  4. capability (from probes);
  5. typed confirmation;
  6. in-flight target lock;
  7. a bulk hard cap, configurable per kind (the default for assignment is 1000 serials, because
     Apple accepts arrays);
  8. a **re-validation read** of each precondition. If any changed, refuse and ask for a new preview.
- **Audit**:
  - a begin record (fsynced) before the send and an end record after;
  - typed fields: org, connector, kind, target IDs, digest, origin, HTTP status, Apple error `code`,
    Mosyle status, activity ID;
  - an unmatched begin means an **"outcome unknown — verify"** banner at launch.
- **Async outcomes**:
  - Apple activities are polled every 5 s with backoff, for at most 30 min, then "check later".
  - Mosyle lost-mode state is polled through `list` + `specific_columns lostmode_status`
    (`PENDINGTOENABLE` → `ENABLED`), bounded.
  - Results go into the audit end record and a per-write status view.
- **Quitting**: `applicationShouldTerminate` returns `.terminateLater` while a send is in flight.
- **Safe-actions list (D10)**: a preview whose `origin` is `.model` or `.siri` may run without the
  confirm click only when the org's switch is on, its `kind` is on the list (`mosylePlaySound`,
  `mosyleRequestLocation`, `assignDevices` with exactly one serial), it has exactly one target, and the
  read-back was shown. The Executor checks every condition; the switch's standing approval is created
  only by the Settings screen (a source-scan test, like `OperatorConfirmation`'s). Its write-path
  design is part of Phase 4's operator review.
- **Never-list for drafts** (model or Siri can't even draft these): `RELEASE_DEVICES`, deletes, and
  any destructive Mosyle command.

### 3.9 Security

- **Entitlements, exactly**:
  - Ad-hoc/CI build: `com.apple.security.app-sandbox`, `com.apple.security.network.client`,
    `com.apple.security.files.user-selected.read-write`.
  - Team build (`Local.xcconfig`): the same three plus `keychain-access-groups =
    $(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)`, and the `application-identifier` and
    `team-identifier` Xcode adds when it provisions the group. `check_app.sh` compares keys **and values**
    (Phase 0's review: a sandbox set to `0` passed a names-only check); the team values are pinned from
    the operator's first team build (S1).
  - `check_app.sh` diffs `codesign -d --entitlements` against these lists.
- **Hardened runtime**: on, with no exceptions. Release builds are not debuggable.
- **Signing**:
  - Personal Team for real use (SwiftGamGui's spike result: ad-hoc gets `errSecMissingEntitlement`
    (-34018) on every data-protection call).
  - A Personal Team build expires after 7 days.
  - Moving to a paid team changes the access group, so secrets must be re-imported once; the app's
    "credentials missing" path walks the operator through it.
- **Logging**: `os.Logger` with `.private` by default. Never log headers, bodies, assertions or JWTs.
  Each API call logs method, host, path template, status and latency (abapit parity) at `.info`.
- **Sensitive fields**: an allowlist for CSV export (no `activation_bypass*`, no tokens). Apple's
  `lastConnectedIp` is shown but not exported by default.
- **Fixtures**: scrubbed (§6.2). A private-terms hook and a scrub-check test.

### 3.10 API contracts and drift detection

Apple publishes no OpenAPI spec, but its DocC pages are machine-readable JSON
(`https://developer.apple.com/tutorials/data/documentation/applebusinessapi/<slug>.json`, with
`restEndpoint`, `restParameters` including `allowedValues`/`maximum`, `restBody`, `restResponses` and
`properties`).

- **`scripts/apple_contracts.py`** (dev-time; run with `python3 -I`; downloads into a fresh scratch
  directory and treats them as data):
  - crawls both doc roots and writes `Contracts/apple/business-<ver>.json` and `school-<ver>.json`:
    endpoints, params, enums, schemas, and **every example request and response**;
  - the example JSON also becomes `Tests/Fixtures/docc/`.
- **Contract tests**:
  - every `AppleModels` type decodes every DocC example for its resource;
  - every Swift enum's known cases equal Apple's `allowedValues` (excluding the documented gaps);
  - every endpoint the client calls exists in the manifest with the same method and params;
  - every `fields[…]` value we send is allowed.
- **Drift job**: a weekly scheduled GitHub workflow re-runs the crawler and opens an issue (not a PR)
  that names what moved; a later crawl that finds a drift the open issue hasn't reported adds it as a comment
  (failure-log 2026-12-04). Its first job is to detect user/group writes and app licensing when Apple ships them.
- **Mosyle**: Mosyle publishes a Postman collection (machine-readable); this repo records its requests by hand, with the read date
  in the contract. Nothing watches it for change; a watcher was not built, by the operator's decision of 2026-12-09.
  - `Contracts/mosyle/operations.json` is hand-written from the sources Appendix C names, read themselves (Appendix C
    is a summary, not a source), with a source per part of a row.
  - Recorded, scrubbed live responses back each read.
  - Write shapes come only from the official doc and the Postman collection.
  - The "lock_device posted to /variables" Postman bug is noted as untrusted.
- **apple/device-management** (vendored early, 2026-11-03, for `ProfileText`'s masking test; Phase 5 adds the validation):
  - `scripts/device_management_schemas.py` converts `mdm/profiles/*.yaml` at the pinned commit
    `9e7fdbe2` into `Contracts/device-management/profiles-27.2.json`;
  - PyYAML runs only in a dev venv;
  - the output is committed;
  - the commit pin and SHA-256 are recorded in the file header.

---

## 4. UI

- **Window**: `NavigationSplitView` with the sidebar sections Overview, Devices, People, Content,
  Activity, Reports, Settings, mirroring abapit's NAV.
  - Sections are hidden by provider and scope.
  - A section a probe found forbidden shows a lock and "your role can't read this", with **Re-check**.
- **Toolbar**:
  - org switcher (`name · role`), which bumps the generation;
  - **Refresh** (forces live);
  - **Find** (⌘L): exact identifier lookup over serial, IMEI, MEID, EID, order number and
    Wi-Fi/Bluetooth/Ethernet MACs; one hit opens Device 360, several filter the table (abapit
    `/find`);
  - a stale banner, "snapshot data from <time> — refreshing", whenever cached or snapshot data is
    shown.
- **Tables**:
  - `Table` with sort, `.searchable` and filter tokens (family, status, assigned service, Activation
    Lock, migration status);
  - column customization that **persists hidden columns only**;
  - progressive page loading;
  - each list exports CSV through `fileExporter`.
- **Device 360**:
  - an inspector (bound the column widths; snapshot the smallest window) with ABM ownership, AppleCare,
    Activation Lock, assigned MDM service, migration state, Mosyle live posture and the timeline;
  - each panel loads as its own `Result`;
  - actions: Move to MDM, Lost device (if D4), Release (if enabled).
- **Write flows**: always a form, then **ChangePreviewSheet** showing exact changes, no-ops, unknowns
  and blast radius, then the typed confirm, then a status view.
- **Settings**:
  - add/edit/remove org (Apple: name, scope, client ID, key ID, optional team ID, role, key import;
    Mosyle: name, token, email, password, optional logs token);
  - **Test**, **Permissions** (probe), the optional unattended key (D5), login item and scheduled
    snapshot toggles, retention, history import from abapit.
- **Accessibility**: every control has a unique identifier and label. A UI test asserts labels within
  a list are distinct.
- **Demo mode**: launch with `ABAPIT_DEMO=1` (DEBUG) or the Settings "Open demo org" item. Demo uses
  the strict stubs and `MemoryStore`, never real config.

---

## 5. Assist, App Intents and Spotlight (Phase 9)

- **The rule**: a model or Siri only fills a draft, except the D10 safe-actions list (§3.8). `Assist` imports `Planners`/`Reports` only. A
  deterministic resolver validates every field against live data. Serials always come from the
  deterministic parser, never from model output. Only the operator's click on the preview confirms.
  A test proves no intent or Assist symbol reaches `Executor`/`send` (SwiftGamGui's
  `noIntentReachesAWrite`).
- **Foundation Models**, on device only (D7):
  - `DeviceFilter @Generable` for "Macs not checked in for 30 days that ABM says are assigned to
    Mosyle" becomes editable filter tokens;
  - `AssignmentDraft {action, targetServerName}` from pasted text;
  - `LostDeviceDraft {personHint, deviceHint, action}` (iOS only);
  - **a Wi-Fi blueprint draft** (operator, 2026-11-20: "I would like to be able to ask siri to create a blueprint for a
    network config and then state the config and have it build it with the local model based on the rules, is that
    possible?"). **Possible, within this section's rule; the design below is the coordinating session's proposal, not the
    operator's.** It is the operator's D10 decision applied to a bigger draft: the frame does not change.
    - Siri starts it with a write-shaped intent (`.foreground`) that opens only the preview.
    - The operator states the network in words. The on-device model fills a **small typed form** (`WifiDraft`: network
      name, security type picked from Apple's list, platforms picked, auto-join, and similar), never the profile itself.
    - **Code** builds the custom-settings profile deterministically from the form, validates it against Apple's
      device-management schema (Phase 5's profile validation) and against the **operator's own rules**, held in local
      settings (examples of the kind: WPA3 only, no hidden networks, a naming pattern). No rule is written into the repo.
    - The password is typed into a secure field in the app. It is never spoken to Siri, never shown to the model, and
      never logged, snapshotted, audited or stored anywhere, the Keychain included: it is held in memory only until the
      one write is sent, and cleared when the preview is confirmed, discarded or expires. The configuration it goes into
      is Apple's to keep (invariants 3, 11; Phase 3: a snapshot keeps no custom setting's profile).
    - The preview masks the password on screen while the held bytes carry it, and its memory lifetime is bounded by the
      held preview's (invariant 7: 15 minutes).
    - The preview shows the blueprint, the configuration and their link exactly as they will be sent. Only the
      operator's click (and Touch ID) confirms.
    - Apple's API (Business 2.8): `POST /v1/configurations` (custom, `customSettingsValues`), `POST /v1/blueprints` and
      `POST /v1/blueprints/{id}/relationships/configurations`.
    - It depends on Phase 4 (the write path, which waits for the operator's answers to the write-path design) and
      Phase 5 (configuration and blueprint writes, profile validation).
  - Tools are read-only lookups into in-memory caches, with no network.
  - Gate on `SystemLanguageModel.default.availability`; SwiftGamGui's spike saw `.modelNotReady`.
  - Every flow works with no model.
  - An `Evaluations` suite runs about 30 phrasings per draft type; it is recorded, not a gate.
- **App Intents**:
  - read intents with `supportedModes = .background`: count unassigned; look up serial (returns a
    `DeviceEntity` + `SnippetIntent`); stale Macs; coverage expiring in N days; **out of warranty**;
    Activation-locked devices; export a resource as CSV (returns a file); take snapshot (`LongRunningIntent`, D5).
  - **Reports by voice** (operator, 2026-11-20: "or ask for a report of all out of warranty devices, or whatever you
    get it"; the design is the coordinating session's proposal): "Siri, which devices are out of warranty?". The model
    only maps the operator's words onto the **catalog of deterministic reports** (Phase 3) and their filter tokens; it
    never decides who is out of warranty. The report's own code does, and the operator can edit the tokens before the
    report runs.
  - Write-shaped intents use `.foreground` and only open the preview.
  - Org data needs `authenticationPolicy = .requiresLocalDeviceAuthentication`; verify what it does on
    a Mac.
  - `AppShortcuts.xcstrings`; every phrase contains `\(.applicationName)`.
  - `AppIntentsTesting` tests.
  - Scripting replaces the CLI (L8): `shortcuts run "Export devices CSV"`.
- **Spotlight**: `IndexedEntity` for devices is **off by default** (it puts serials in the system
  index); a Settings toggle turns it on.

---

## 6. Testing

### 6.1 Frameworks

- Swift Testing only, for unit and integration tests in the package. Use `.serialized` where a stub
  keeps state.
- XCUIAutomation only if a flow can't be covered through models plus screenshots.
- `swift test --package-path Packages/AbapitKit` runs in CI. `xcodebuild test` runs locally.

### 6.2 Fixtures

1. **Parity goldens from frozen abapit.** `scripts/gen_fixtures.py` runs abapit at a pinned commit in
   its own venv. Hypothesis strategies with `@seed` produce `Tests/Fixtures/parity/*.json` for:
   - `parse_serials`, `assign.plan`, `plan_relationship`;
   - every `reports.py` function with a fixed `now`;
   - `items_to_csv` **bytes** (CRLF, the `'` formula guard, Python-repr dicts: decide here whether to
     keep the repr or emit JSON, and list it as a deviation);
   - `diff_snapshots`;
   - `normalize_private_key`;
   - `adapt_device`, `adapt_user`, `adapt_group`, `normalize_logs`, `_to_iso`;
   - auth claims (without the signature).

   Where abapit is wrong (defects 1–5, 12, 13), the generator records the **corrected** expectation and
   keeps abapit's output in an `abapit` field. A test keeps that deviation list short. Compare bytes,
   never `String ==`. Never edit a fixture to make a test pass.
2. **DocC examples** (§3.10), one per Apple resource and error shape.
3. **Recorded live reads**:
   - captured by the operator with a DEBUG "Record fixtures" command into a folder they choose;
   - `FixtureScrubber` maps serials, UUIDs and IDs to format-preserving fakes, names and emails to
     `example.com`, and drops tokens and `activation_bypass*`;
   - a scrub-check test fails on JWT-shaped strings, non-example email domains or real-looking
     serials;
   - the private-terms hook adds the operator's denylist.
4. **Demo data**: abapit's demo fleet (84 devices, seed 42), with the audit types fixed, subscription
   events added, the new fields (Activation Lock, migration) added, and a **Mosyle demo fleet** (new).

### 6.3 Strict stubs

An unhandled request fails the test. Write each failure mode from the real implementation's
documented behaviour, never from convention (SwiftGamGui failure-log 10-12).

- **AppleStub** (`StubURLProtocol`, keyed per test session):
  - The token endpoint **verifies the ES256 signature** and checks `alg`, `kid`, `iss`/`sub`, `aud`
    (v2) and `exp` < 180 days. Anything else gets `invalid_client`. It can rate-limit.
  - Resources check the bearer and return:
    - 401 once;
    - 403 per section;
    - 400 for a forbidden `include`;
    - 404 for an unassigned `assignedServer`;
    - 409 deleting an MDM service with devices;
    - 422 for malformed write bodies (wrong `type`, missing relationships, a migration deadline more
      than 90 days out, `RELEASE_DEVICES` on School);
    - 429 with and without `Retry-After`.
  - Real cursors and real `ErrorResponse` bodies.
- **MosyleStub**:
  - POST only; both headers required;
  - login returns the JWT in the **response header** plus a 1981 `Expires`;
  - a missing `os` gets `MISSING_DATA` in HTTP 200;
  - past the last page the device list gets `DEVICES_NOTFOUND` (other lists: empty, or the status a switch sets);
  - pages are 50 rows for every list whatever is asked, with a switch for a tenant that honours `page_size`;
  - its own device-column list, so a column Mosyle lacks gets `UNKNOWN_COLUMNS` (never derived from the adapter);
  - a switch for each failure the client handles (invariant 5), the login's included;
  - devicegroups and logsstream return an object;
  - Logs Stream **removes what it returns**;
  - unknown operations fail.
- **MemoryStore.failNext** raises the real OSStatus codes:
  - -25300 not found
  - -128 cancelled
  - -25293 auth failed
  - -25308 interaction not allowed (also the locked-Mac case)
  - -34018 missing entitlement

### 6.4 Source-scan tests (backstop only)

The compiler is the boundary; these tests cover only what it can't see.

- Only `Executor.swift` writes `WriteTicket(`.
- Only `Planners/` and `*WriteBuilders.swift` write `WireOperation(`.
- Only `HTTPCore/Transport.swift` names `URLSession`.
- Only `App/ChangePreviewSheet.swift` creates `OperatorConfirmation`, and that file imports no
  intents or models.
- No `@testable` in `App/`.
- `ReadOnlyAppleClient` never mentions `send(`.
- No `activation_bypass` outside the adapter's deny list and its tests.
- An anti-vacuity check proves the scan actually sees these files.

### 6.5 UI verification

- Thin views; logic lives in `@Observable` models covered by unit tests.
- The env-var screenshot harness (`ABAPIT_SNAPSHOT`, `_SCREEN`, `_SELECT`, `_WINDOW`, `_DEMO`)
  renders each screen from the demo org to a PNG and quits. It includes `narrow-*` smallest-window
  runs and the layout tripwires `columnsTooNarrow` and `controlsOutsideTheWindow`.
- CI uploads the PNGs. A PR that changes a screen commits the refreshed image to `docs/screenshots/`.

### 6.6 Generated-input and fuzz tests

From day one:

- property tests for the serial parser, CSV writer, JSON:API decoding/pagination, Mosyle envelopes
  and dates, and the compliance timestamp parser;
- libFuzzer targets for the same parsers in the Linux CI container (the pure modules build on Linux,
  §3.2).

### 6.7 abapit's tests as specifications

| abapit file (count) | Swift suite | Phase |
|---|---|---|
| test_auth (3), test_token_cache (2) | VaultTests, AppleBusinessTests.Auth (disk persistence becomes memory-only) | 1 |
| test_client (16) | AppleBusinessTests.Client, HTTPCoreTests | 1–2, 5 |
| test_config (7) | OrgStoreTests, VaultTests.Import | 1 |
| test_assign (7) | PlannersTests.Assign, ChangeCoreTests.Probe | 4 |
| test_blueprint_plan (5) | PlannersTests.BlueprintRelationships | 5 |
| test_reports (13) | ReportsTests | 2–3, 7 |
| test_history (6) | HistoryTests | 3 |
| test_mosyle (39) | MosyleTests, ReportsTests.Reconcile | 7 |
| test_web (26) | Screen-model tests plus screenshot specs; the loopback/CSRF cases are retired by L2 and listed as such | 1–7 |

---

## 7. Process

Copied from SwiftGamGui and adapted in Phase 0.

**`CLAUDE.md` invariants.** Numbered; a retired number is never reused. Each one names its enforcement
home.

1. One write path (§3.8): the held bytes are what runs; there is a package ticket.
2. Reads are classified by type, not HTTP method. Only allowlisted reads run automatically. Logs
   Stream drains only from the drain task.
3. Secrets only in the Keychain. Tokens only in memory. `Secret` never prints.
4. No listener. Sandbox on. Host allowlist. Zero third-party dependencies.
5. The stubs fail like the APIs.
6. Parity is a test; deviations from abapit are listed.
7. Bound everything polled, streamed or swept.
8. Stale or truncated data is never silent.
9. A model or Siri only drafts, except the off-by-default safe-actions list (D10). The never-list can't
   be drafted.
10. Decoding is forward-compatible (unknown keys and enum values survive).
11. Sensitive fields never leave the app: bypass codes, tokens, assertions.

**Rules of engagement**:

- no tenant mutation without the operator's per-action yes;
- never touch the operator's credentials (spikes use `swiftabapit-spike*` items only);
- tenant data never enters the repo;
- commits only through PRs with a green `ci-ok`, as goetchstone.

**Other process**:

- **Failure log**: `docs/failure-log/`, one file per incident, five fields (Symptom, Cause, Why not
  caught, Fix, Prevention). A `fix:` commit needs an entry (hook).
- **RULE-FEEDBACK → improve-rules loop**: sessions never edit invariants directly.
- **Runbooks**: `docs/domains/` per area (auth-keychain, apple-reads, apple-writes, mosyle,
  logs-stream, history, change-core, assist-intents), using SwiftGamGui's template.
- **README live-verification table**: one row per write. Status values:
  - `confirmed (YYYY-MM-DD)` from this app's audit log;
  - `request-identical to abapit's live-proven call`;
  - `not yet`.

  Scratch objects only.
- **Read-only acceptance pass**: a DEBUG command the operator runs. It performs every read against
  the real tenant and reports decode success per resource, including counts of unknown enum values
  and unknown keys.

---

## 8. Phases

Sizes are changed lines, excluding generated fixtures and contract JSON. Calibration from the
2026-10-08 draft: about 1.2–1.6% of a weekly usage limit per 100 lines on a new Swift codebase, plus
20–30% for UI polish.

| Phase | Scope | Est. lines | Depends on |
|---|---|---|---|
| 0 | Scaffold, process, spikes, contract and parity generators | 700–1,000 | §0.2 answered |
| 1 | Apple core: Vault, auth, HTTPCore, devices, MDM services, Device inspector, demo, Settings | 2,200–2,800 | 0 |
| 2 | Apple read parity + new reads (people, content, Apple-MDM details, typed audit) | 1,500–2,000 | 1 |
| 3 | History, reports, scheduled snapshots | 1,500–2,000 | 2 |
| 4 | ChangeCore + assign/unassign + write probes | 1,600–2,100 | 1 |
| 5 | Blueprint, configuration, MDM-service writes + profile validation | 1,300–1,800 | 2, 4 |
| 6 | MDM migration activities + release | 700–1,000 | 3, 4 |
| 7 | Mosyle reads, Logs Stream, reconciliation, Device 360 merge | 1,900–2,400 | 1 (3 for snapshots) |
| 8 | Mosyle lost-device actions (D4) | 600–900 | 4, 7 |
| 9 | Assist, App Intents, Spotlight | 1,000–1,400 | 2, 4, 7 |
| 10 | Docs, distribution prep, abapit retirement | 200–400 | all |
| **Total** | | **~13k–18k** | |

### 8.0 Build order (operator, 2026-11-07)

This order replaces the numeric one; the phase numbers stay as names. Most of what this app is for reads data, so
reads, and what they reveal, come before writes.

1. **The live checks** (S1's team build, the operator). Done 2026-11-19: S1's team build and both spikes, the first
   acceptance pass over Apple Business's reads (answers in docs/domains/apple-reads.md), and Mosyle's login, which worked.
   The device list was refused (HTTP 400) on Mosyle's first live check; PR #22 (read Mosyle's reason, learn which
   device columns it offers) is merged, and its live check ran on 2026-11-19: the list was refused with HTTP 400
   `UNKNOWN_COLUMNS` naming no asked column, the 27 documented columns were taken, and the trials found Mosyle takes five
   of the six others and refuses `currentconsolemanageduser` (docs/domains/mosyle.md, "Answered live, 2026-11-19").
   Not done: Apple School Manager, and every other check this plan lists per phase.
2. **Contract update to Business 2.8 and School 1.8**: the device list's `cursor` and filters, the three webhook reads,
   the new audit values. **Status:** merged (PR #15, 2026-11-11; drift issue #11): the contracts at
   Business 2.8 (65 endpoints) and School 1.8 (11); the new audit values, the three webhook types placed in Access &
   Security; `DeviceFilter`, checked when made, and the device list paged by cursor; the three webhook reads with their
   models (URLs shown only as scheme and host, the receiver's body and any secret withheld), the strict stub and three
   acceptance-pass lines. No screen, and no webhooks probe until one (apple-reads runbook, "Webhooks"). S1's team build passed
   2026-11-19; the live checks are the operator's. The phase's adversarial review (2026-11-11) found a delivery withholding only the keys it knew
   and a masked URL hiding the change it was masked to show; fixed before it merged in PR #15 (failure-log 2026-11-11): a delivery
   withholds every attribute it doesn't read and masks the URLs in its error message, every masked URL carries a per-run
   tag, the audit mask walks every payload and both names, and §3.4.4's write probes include the webhooks.
3. **Mosyle's screens and Apple-against-Mosyle reconciliation** (Phase 7). Its collectors and `LogsStore` follow Phase 3's store.
   **Status:** merged (built 2026-11-11): the three reads 7a lacked, each request from its source
   (custom attributes and the admin log now follow their contract rows, from Mosyle's doc: PRs #99 and #100; both are
   still read loudly and named fields not read are said);
   `Contracts/mosyle/operations.json`; abapit's reconciliation, OS breakdown, stale devices and device timeline, held to the
   reports golden with hand-written edges; the Mosyle screen (eight lists), the Reconciliation screen, Device 360's Mosyle
   half and the demo's paired Mosyle org (PR #16, merged 2026-11-12). Then, on `mosyle-org-editor`, the Mosyle org editor
   and its credential storage (PR #17, merged 2026-11-12). The pair picker was replaced by clients (below, "Clients"; PR
   #18, merged 2026-11-12): an Apple org and its Mosyle org belong to one client. Adding an org now asks which customer it
   is for (PR #19, merged 2026-11-19). Decisions the session
   proposed, not the operator's (in the PR): only the active client's Mosyle org is read; a Mosyle org's sidebar is Mosyle
   and Settings; each Mosyle list reads when its tab first shows; reports and the reconciliation only over lists read
   whole. Live checks wait for the operator (docs/domains/mosyle.md, "Assumed, check live").
4. **Phase 3, plus Needs attention** (below).
5. **Apple's on-device model, read-only** (Phase 9's explaining and filtering, and the report intents: "which devices are
   out of warranty?" maps onto Phase 3's reports; placement: the coordinating session's proposal, from the operator's 2026-11-20
   request). D10 stands: Foundation Models only.
6. **The Webhooks screen and the delivery feed, read-only** (the operator, 2026-12-09: a step of its own, after the
   read-only work above). **Status:** not started. A read-only Webhooks screen, the webhooks and their recent
   deliveries, from the three reads step 2 built; and the delivery feed ("Webhooks", below). Nothing is built yet. Its
   limits come from rules already set: no receiver and no port (L2, invariant 4), no write and no way to create a
   webhook (invariant 1; the writes stay step 7's), no new API operation; a URL only as `WebhookURL.shown` shows it,
   a delivery's response body and the `secret` withheld; an empty or refused list said in words (invariant 8). How it
   is built is for its session to propose: for example the webhooks as an `AppleSection` with a probe, which retires
   `AppleAPIError.webhooksNotInScope` as its comment says. Until a webhook exists the screen has nothing to show.
7. **Writes**: Phases 4, 5, 6 and 8, the rest of Phase 9 (including the Wi-Fi blueprint draft, after Phases 4 and 5;
   placement: the coordinating session's proposal, from the operator's 2026-11-20 request), and the webhook writes. Phase 4 still stops for the operator's
   answers in the write-path design.
8. **Phase 10.**

**Needs attention** (new): work that should have been done and hasn't.

- Deterministic rules in `Reports`, tested like every report. A model never decides what's overdue: it can be
  unavailable, and a wrong "nothing's overdue" fails silently (invariant 8). It explains and summarises what the rules found.
- Rules over what's read: assigned to an MDM service but missing from that MDM; in the MDM but not in Apple; AppleCare
  expiring; no check-in for N days; FileVault or the firewall off; Activation Lock blocking a redeploy; a quiet service;
  a migration deadline near. A rule that needs Mosyle says so for an org without it, and is skipped.
- Stored: only what can't be read again, which is when a finding first appeared and whether it was dismissed or snoozed.
- Notifications are opt-in and run through D5's unattended read-only key. They carry counts, never serials or names.
- Thresholds are local settings.

**Webhooks** (Business 2.8): L2 stands, so the app doesn't receive them. The reads are built (step 2); the screen and
the delivery feed are step 6's (the operator, 2026-12-09); the writes are Phase 5's.

- The delivery feed, step 6's (the operator, 2026-12-09); how it works is still proposed: poll
  `GET /v1/webhooks/{id}/deliveries?include=event` as a change feed, and re-read only the devices named.
- Live check: how long Apple keeps deliveries, and what it does when a URL keeps failing.
- The URL is the operator's own and lives only in local settings. Events carry serials, so never a third party's URL.
- `secret` is write-only at Apple, and the app doesn't keep it. A URL is masked as a package's location is.
- Writes go with Phase 5, through the preview, which shows the destination.

**Clients** (operator, 2026-11-12): one app reads several customers' organizations, one customer at a time.

- A **client** owns its orgs: one Apple org (Apple Business or Apple School Manager) and an optional MDM org (Mosyle
  Business) now; a Google Workspace domain later. Every org belongs to exactly one client, and a client has at least one.
  Reconciliation and Device 360 pair within the active client; this replaces a per-org "paired organization".
- With one client there is no client UI: the app looks as it did. A client switcher appears with two or more, and
  Settings then groups orgs by client, with a client picker and a client name per org.
- **Adding an org asks which customer it is for** (the operator, 2026-11-12, "lets do it right"; the details below are
  the parent session's proposal, not the operator's). An org never joins a customer's client by itself, so two customers'
  orgs are never read together unchosen (defect 17):
  - Both add sheets, Apple and Mosyle, ask whenever some client has room for the org's kind. The options are each such
    client by name, then "A new client". Nothing is preselected, and Add stays disabled until there is an answer. When no
    client has room, nothing is asked and the org is a client of its own.
  - With one client the question names the other org ("The same customer as …", "A different customer"), never "client".
  - `OrgStore.add` takes the client, refused as a move is (no such client, or one with an org of that kind) and whole or
    not at all. The model refuses an Add with no answer while a client has room, checks the answer again once the
    credentials are stored, and removes them if it no longer holds. An answer whose client was filled or removed while
    the sheet was open is never taken for another: the sheet says so and asks again.
  - Settings shows an org grouped with another even with one client ("Grouped with …"), with Separate to make it a
    different customer's, so a join can always be seen and undone. With two or more clients, the picker does that. A
    client an org leaves, by Separate or removal, takes the name of the org that stays, unless the operator named it.
  - A client holds at most one org of each kind and an org is in exactly one client. Grouping, the question and Separate
    never touch the Keychain; an Add stores its org's own secrets, as before.
- Switching client clears every screen, selection and in-memory read, as switching org does. No view, report, CSV or
  notification mixes clients, and each export names its client. No cross-client overview yet.
- Existing orgs are grouped once (store version 2), the same way every time:
  - The default client takes the active org (else the first Apple org in the store's order) and the Mosyle org it was
    paired with.
  - Every other Apple org is a client of its own, with its own pair unless the default client took it; Settings says once
    which pairing moved where.
  - A Mosyle org paired with nothing is a client with no Apple org. Names never collide (" (2)").
  - The new file is written atomically and the old one stays readable if that fails; Keychain items, keyed by org, are
    never touched and keep the Vault's protections.
- **Open question**: Mosyle Fuse MSP: whether one API token spans several customers is unknown and unverified; if it
  does, one Mosyle connection would feed many clients, which the client model doesn't support yet. Not built: the model
  stays one Mosyle org per client.

**Schools** (operator, 2026-11-12): a school's own staff, and anyone who manages schools, are a first-class audience.

- A client's Apple org may be Apple School Manager; its screens hide what School's API doesn't offer (§2.4).
- Apple's School API has no people, classes or rosters, so class data will come from Google Classroom when Google joins.
- School support is built from Apple's and Google's published documentation, and the app and the README label it "not
  verified on a live tenant" until a school tests it.

**Other tools**: Google stays its own tool (SwiftGamGui). A total picture later joins on serial and email through
read-only exports, and no tool holds another's keys.

**Public repos**: no business info. No org names, tenant data or org-specific rules; anything org-specific is a local setting.

### 8.1 Parallel tracks and file ownership

After Phase 1 merges, three tracks can run, each in its own `git worktree`:

- **Track A** (Apple reads): 2 → 3 → 6.
- **Track B** (writes): 4 → 5 (after 2) → 8 (after 7).
- **Track C** (Mosyle): 7.
- Phase 9's read-only part waits for 2 and 7; its write-shaped drafts wait for 4.

Shared files are **serialized**: `App/AbapitApp.swift` (sidebar, routing), `AppModels/Navigation.swift` (the
`SidebarItem` enum, since Phase 2b: there `swift test` holds its scope rule), `App/AppServices.swift`,
`Package.swift`, `CLAUDE.md` and `README.md`. The second track to touch one rebases after the first
merges and never stacks a PR on a branch that `--delete-branch` will remove. Each phase owns its
module directories (listed per phase). Stubs in `TestSupport` are per-provider files, so Apple and
Mosyle tracks don't bend a shared mock.

### Phase 0: scaffold, process, spikes, generators

**Status:** merged 2026-10-16 (PR #1). Built: repo, project, package graph (with the pure
`Wire` module, §3.2), process files and skills, CI (hygiene, macOS, libFuzzer, `ci-ok`), CodeQL, Scorecard,
the drift job, `check_app.sh`; **S2** contracts: Business 2.6 = 57 endpoints, School 1.7 = 11; **S3** goldens
from abapit `3890091` (main; its pure modules are identical to `9875ee7`), deterministic across runs, with the serial parser ported as the pilot (5/5 mutants
killed); **S4**: `.unavailable(.modelNotReady)`, 24 languages; **S1 ad-hoc, sandboxed**: every data-protection
call returns -34018 and the spike prints the "sign with your team" guidance. **Pending the operator: S1 with
a Personal Team** (one Xcode build, one Touch ID; steps in `docs/domains/auth-keychain.md`). The review's
findings are fixed in the same PR (failure-log 2026-10-16, "the gate checked names, not values"). **Open for
the operator:** a PR can change its own `ci.yml`, `check_app.sh` or `check_graph.py`, and so its own `ci-ok`;
with one maintainer, a CODEOWNERS review rule would block every merge (RULE-FEEDBACK 2026-10-16).

**Owns:** everything. Nothing runs in parallel with Phase 0.

1. **Repo.** Create the D1 repo as goetchstone, MIT licensed. Copy this plan into `docs/plans/`.
2. **Project.** A hand-written `project.pbxproj`:
   - one app target, a synchronized `App/` folder, the local package `Packages/AbapitKit`;
   - `MACOSX_DEPLOYMENT_TARGET = 27.0`, hardened runtime, `ENABLE_APP_SANDBOX = YES`;
   - the §3.6 concurrency settings;
   - `Config/Base.xcconfig` (ad-hoc), a gitignored `Config/Local.xcconfig` (Personal Team), and the
     two entitlement files from §3.9;
   - command-line builds go to `build/DerivedData.noindex`, so Spotlight and Siri don't index them.
3. **Package.** `Package.swift`, tools 6.2, `platforms: [.macOS("27.0")]`, every target from §3.1 as an
   empty module with one smoke test, and the dependency-edge test (§3.2).
4. **Process files.** `CLAUDE.md` (§7), `docs/FRAMEWORK.md`, failure-log README, `RULE-FEEDBACK.md`,
   domains README; `.claude/skills`, `agents` (retarget `gam-command-reviewer` as
   `abapit-write-reviewer`) and `hooks` (credential paths `*.pem`, `~/.config/abapit/**`,
   `~/.local/share/abapit/**`); a `.claude/settings.json` deny-list.
5. **CI.** `ci.yml` (hygiene, `xcode-27` macOS job, Linux fuzz container, `ci-ok`), `codeql.yml`,
   `scorecard.yml`, `dependabot.yml` (actions only). Plus `scripts/check_app.sh`, `check_text.py`,
   `screenshots.sh` and `test.sh`.
6. **Spike S1, sandbox + Keychain.** SwiftGamGui proved Personal Team + `keychain-access-groups`
   **without** the sandbox. Repeat it **with** `app-sandbox`, using a throwaway `swiftabapit-spike`
   item:
   - add a `kSecClassKey` P-256 item with `.userPresence`;
   - sign;
   - read again within the reuse window;
   - delete;
   - confirm the ad-hoc sandboxed build fails cleanly with -34018 and a "sign with your team"
     message.

   **Stop for the operator** (one build in Xcode, Touch ID). Write the result into §3.4 and §3.9.
7. **Spike S2, contracts.** Write `scripts/apple_contracts.py`. Generate `Contracts/apple/*.json` and
   `Tests/Fixtures/docc/`. Write a test that loads the manifest and asserts 57 Business and 11 School
   endpoints. Add the weekly drift workflow.
8. **Spike S3, parity generator.** Write `scripts/gen_fixtures.py` against abapit at a pinned commit
   (record it). Emit the §6.2 goldens.
9. **Spike S4, model availability.** Log `SystemLanguageModel.default.availability` once (DEBUG).

**Done when**:

- `xcodebuild build`/`test` and `swift test` pass from the CLI;
- CI is green, including `ci-ok`;
- `check_app.sh` passes for an ad-hoc build;
- S1's result is recorded;
- the manifest and goldens are committed;
- one review agent has read the S1 code.

### Phase 1: Apple core

**Status:** merged: 1a in PR #3 (2026-10-16); 1b in PR #5, its review fixes in PR #6 (2026-10-17) and the integration review in PR #7 (2026-10-30). Split in two for review size (2026-10-16). **1a** (package: Vault, Orgs, Wire, HTTPCore, JSONAPI,
AppleModels for devices/coverage/locks/services, AppleBusiness reads and probes, the strict AppleStub). **1b** (the app: Devices, Find, inspector, services, minimal dashboard,
Settings with key import, CSV with the allowlist, the demo org, the acceptance pass). S1's team build passed 2026-11-19; the
live checks below are the operator's.

**Owns:** `Vault/`, `HTTPCore/`, `JSONAPI/`, `AppleModels/` (device + MDM-service types),
`AppleBusiness/`, `TestSupport/AppleStub*`, `App/Screens/{Devices,DeviceInspector,MDMServices,Settings,Dashboard(stub)}`.

**Scope**:

- **Vault**: §3.4.1 import and storage, Mosyle generic-password items (for Phase 7), the 600 s
  session, `MemoryStore`, the OSStatus rule.
- **Org store**: `orgs.json` with the defect-14 fixes, client-ID uniqueness, abapit's slug rules.
- **HTTPCore**: all of §3.3.
- **Auth**: TokenBroker and the assertion (§3.4.2–3).
- **Reads**:
  - `orgDevices` (sparse fields for the list), a single device (all fields, including migration and
    `releasedFromOrgDateTime`);
  - AppleCare (new fields);
  - **activationLockStatus**;
  - assignedServer (full and linkage);
  - `mdmServers` (+ health fields) and `relationships/devices`.
- **Read probes** for every section, `limit=1` each.
- **UI**:
  - Devices table, Find (⌘L), Device inspector (ABM half), MDM services list with health, a minimal
    Dashboard;
  - Settings: add/edit/remove/Test/Permissions (read probes only);
  - CSV export with the allowlist and formula guard (golden bytes);
  - org switching (generation), the stale banner, truncation notices.
- **Demo**: the Apple demo org on AppleStub.
- **Stub**: the strict AppleStub (§6.3, token and device paths).
- **Acceptance pass**: covers the Phase 1 reads.

**Live checks (operator)**:

1. Import a real key. A check the operator runs finds no PEM header in the container, and the
   original file is untouched.
2. Mint a token.
3. The device count and a 20-serial sample match abapit for the same org.
4. **Assertion reuse** (§3.4.2).
5. **Rate measurement**: an Activation Lock fetch for 20 serials, and the 429 behaviour (record
   whether `Retry-After` appears).
6. A role-forbidden section reads "your role can't read this".

**Done when** all of the above hold, every stub is strict, and the review agent has read Vault and
the JWS code.

### Phase 2: Apple read parity and new reads

**Status:** merged: 2a in PR #10 (2026-10-31); 2b in PR #12 (2026-11-07). Split in two for review size (2026-10-30). **2a** (package: AppleModels for people, content, Apple
MDM and audit events with typed payloads, and a custom setting's profile shown with its secrets masked; every Phase 2 read
in AppleRead/AppleClient, School-gated, with the blueprint include fallback and the audit log's checked range, filters
and cursor paging; the strict AppleStub for them; the acceptance pass over them; Reports' audit digests with the new
Access & Security view, services not connected in N days and recent events). **2b**
(2026-10-31: a scaffold, then five screen units built in parallel and merged): the People, Content, Apple MDM, Activity
and Dashboard screens over their screen models in Packages/AbapitApp, each list its own panel and load token, every state
said in words (loading, refused, cut at the page cap, failed and partial, a School org's not in scope, never an empty
table); a group's and an org unit's members, a blueprint's through `BlueprintRead.members`, a configuration's profile only
as `profileText`, a package's location masked; Activity's panes as views over one audit read, and Device 360's audit
timeline by `filter[subjectId]`; the Dashboard in Swift Charts, counting only lists read whole, its recent events from its
own seven-day read; CSV columns in Reports for every list (no profile, no package url, no audit payload); the sidebar's
scope rule in `AppModels/Navigation.swift`; the demo org's people, content, Apple MDM devices and audit events, which
name one another (`DemoTests`). Apple MDM reads up to 50 devices' `/details` as the page loads, one at a time and
cancelled on a switch, a Refresh or leaving the screen (resumed on return), the rest on selection: a bounded deviation
from §3.6's "never on page load". The screens' snapshots are CI's to render, and a `first` run that selects nothing fails.
2b's adversarial review (9dca2ae: one medium, ten lows) is fixed before it merged in PR #12 (`fix(2b): …` commits; failure-log
2026-10-31, "a whole-section lock outlived the per-list models"): a section locks only when every read it shows was
refused; an id that can't go in a path is never sent and says so; a package's location and its nested attributes are
masked by a real address parse; the Dashboard's recent events in Activity's words; one quiet-service rule on both screens;
Apple MDM's inspector says why a selection is missing and the details read pauses when the screen is left; the filter's id
rules in their own words; the shared sentences, export rule and day formatter in `ScreenWords`; Refresh routed by
`ScreenModels`, tested; test gaps for a cut timeline and a list refused part-way. The copied list code waits for Phase 3
(apple-reads runbook). The fix's two verifiers (round 1: both held; every finding low, 14 surviving mutants that were real test gaps) are answered in
`fix(2b): verifier round 1`: a lock tested with each read refused alone, a locked Overview's own sentence, Device 360's
unsendable serial, the location masking's outer schemes, single slashes, a url of another shape and the Description
field, and a test for each surviving pause, export, Refresh and masking mutant. Round 2 (one medium, the rest low) in
`fix(2b): verifier round 2`: coming back to Apple MDM, the details still to read say "Reading…" with the progress note
and Export held while the return reads them; an address inside another's path, a blank inside a Location's password, and
a package's other fields, row and CSV masked; a service id that can't go in a path is never sent; a test for each of 14
surviving mutants. Round 3 (every finding low) in `fix(2b): verifier round 3, …`: a test for each of nine surviving
mutants (five of them Apple MDM's pause and resume) and a fix for an older flaky test; an inner scheme with one slash, a
backslash or none, a path segment's user and password, a blank inside a Location's query, fragment or parameter, a
second address's password, a scheme-less location's query before a glued scheme, and a blueprint's package names
masked. Not changed: one Apple MDM model for every window (apple-reads runbook). S1's team build passed 2026-11-19; the
first acceptance pass over Apple Business ran that day (apple-reads runbook). Since §8.0's step 2 (`contract-2.8`): 53 audit types, the three webhook ones in Access & Security; the device
list paged by cursor; the acceptance pass 28 Business-only lines, the webhooks' three among them.
The profile mask on the Content inspector is a denylist, now said so in its comments and its accessibility label; the operator, 2026-12-02 ("Hide URL credentials too (Recommended)"): the mask also hides credentials inside URLs, built: each URL's user information and its credential-named query and fragment parameters, in any string under any key (`ProfileURLs`; apple-reads runbook).

**Owns:** `AppleModels/` (remaining types), `AppleBusiness/` reads, `Reports/{stats,audit}`,
`App/Screens/{People,Content,AppleMDM,Audit,Dashboard}`.

**Scope**:

- **People**: users (all attributes), **user detail**; user groups + members; org units +
  **members**.
- **Content**:
  - apps + **app detail**; packages + **package detail**;
  - blueprints (+ `include`, `limit[rel]`, and abapit's fallback when an include is rejected);
  - configurations (the detail shows `customSettingsValues` plist, pretty-printed; read-only built-in
    types shown typed).
- **Apple MDM**: the `mdmDevices` list + **`/details`** posture columns.
- **Audit**:
  - typed `AuditEvent` with all 50 types and typed `eventData*` payloads;
  - server-side `filter[type|actorId|subjectId]` and cursor paging;
  - views: Subscriptions & Purchases, Device Lifecycle (correct type names), **Access & Security**
    (new);
  - Device 360's ABM timeline uses `filter[subjectId]`.
- **Dashboard** (Swift Charts):
  - counts by family and status;
  - added per month (12 months);
  - per MDM service;
  - unassigned devices;
  - **services not connected in N days**;
  - recent audit events.
- School scope: sections gated per §2.4.

**Done when**:

- every Appendix B read row has a counterpart that matches the live org;
- contract tests decode every DocC example;
- the acceptance pass covers every read and reports zero unknown keys for known types (or lists them).

### Phase 3: history, reports, scheduled snapshots

**Status:** in progress, split into PRs (2026-11-20). Merged: the parity goldens for diff, coverage, fleet age and abapit's history store (PR #28), the new reports (Activation Lock, migration, service health, out of warranty, the report catalog; `Reports/`, no UI; PR #29), the snapshot store (`History/`, PR #30), the ports of abapit's snapshot diff, `item_label`, coverage report and fleet-age report and the two history CSVs (`Reports/{SnapshotDiff,Coverage,FleetAge,ExportHistory}.swift`, each held to its golden, with the operator's two diff decisions of 2026-11-20 and the generator's fleet-age correction; PR #31), the reports' alignment: coverage and fleet age read devices as the other reports do (`ListRead`, reads by device id, a `listRead` column on the two history CSVs), secrets withheld in raw-JSON cells, a sentinel row for an empty unread or part-read list (PR #32), the Needs-attention store (`SnapshotStore`'s `attention` table, `user_version` 2: first seen, dismissed, snoozed, forgotten after 30 days unseen) with `Orgs/LocalSettings.swift` (`settings.json`, the thresholds), no UI (PR #33); the operator kept the 30 days ("Yes, forget after 30 days (Recommended)") and the default thresholds, check-in 30, AppleCare 90, migration 14, quiet service 30 ("Keep these defaults (Recommended)"), on 2026-11-20, and the Apple collector (PR #34: `AppModels/{SnapshotPolicy,SnapshotCollector}.swift`, no UI), keeping only what the operator chose on 2026-11-20 ("Minimal"), as a per-resource allowlist; the store made in `AppServices`; a new org's id avoiding the history's ids (`orgIDs()`: snapshots and findings); the `AppModels → History` edge. The operator's three later answers (2026-11-20) are in it: the device list's IMEI, MEID and MAC addresses are left out too ("Leave them out (Recommended)"; the eSIM's `eid` with them, the coordinating session's reading, open to the operator's overruling), blueprints are kept, not their members ("Keep them (Recommended)"), and user groups' names and org-unit ids and the device name Apple's MDM reports are kept ("All three"). Merged in PR #35: the Needs-attention rules (`Reports/NeedsAttention.swift`, no UI; docs/domains/history.md, "Needs attention rules"), each recorded only when judged over a complete read, shown marked partial over a part read (the operator, 2026-11-20) and said when skipped; the per-client setting naming which Apple service is the Mosyle org is a proposal for the operator. Merged in PR #37: the per-device sweeps (`AppModels/Sweep.swift`, no UI; docs/domains/history.md, "The sweeps"): AppleCare, Activation Lock and the Apple MDM details, opt-in per run, at most four reads in flight at the org's limiter, one sequential retry pass (a device asked at most twice), a 403 or five transport failures in a row stopping that sweep, cancellable, progress and an estimate, a device not read making the sweep a part read; AppleCare's and Activation Lock's 404 read as not read, the details' as "no details" and counted; a coverage id several devices share kept as `serial:id` (the coordinating session's decision, pending the live check); a 429's `Retry-After` now holds the limiter's read lane, one halving per throttle event (HTTPCore); cancelled whole-list reads throw (AppleBusiness). Merged in PR #36: abapit's history import (`History/AbapitImport.swift`, `AppModels/HistoryTransfer.swift`; Settings' History group): the file opened read-only and immutable, abapit's schema or a refusal, snapshots mapped to the active client's Apple org by client ID (never by name; the rest skipped and counted), every item through `SnapshotPolicy` (a custom setting's profile withheld first), error text never carried, `counts` filled, no duplicates (org, `taken_at`, `abapit <version>`), and Export a copy (a private working copy, `0600` by descriptor, never over a file, no link); held to `history.json` (reads, `latest_applecare` and prunes). A non-empty `-journal` or `-wal` beside the file refuses the import (an unfinished write would otherwise be read as a snapshot); the store orders by `taken_at`, so an import never outranks a newer native snapshot; the export holds the active client's history only. The real import is the operator's live check. Merged in PR #38: the Changes screen (Activity › Changes: the snapshots, two compared, a side not read or read in part never shown as removals; `AppModels/ChangesModel.swift`, `App/Screens/ChangesView.swift`), "Snapshot now" with the sweeps opt-in per run, their estimates before and progress and Cancel during, the comparison as a CSV, the question of deleting an org's history when it is removed, and the demo org's fake snapshots; Activity's `SidebarItem.reads` is empty now; the collector's refusal ends with its run and nothing of the old org's run shows after a switch (docs/domains/history.md, "The Changes screen"). Merged in PR #39: the Reports screen (`AppModels/ReportsModel.swift`, `App/Screens/ReportsView.swift`): the six reports over the active Apple org, the sweep reports from the latest snapshot that read the sweep and that snapshot's own device list (never a live one), migration and service health from the live lists, one `build(_:tokens:)` function for the later Siri step, a CSV each, the demo's fake AppleCare and Activation Lock sweep (docs/domains/history.md, "The Reports screen"). Merged in PR #42: a snapshot records which devices each per-device sweep didn't read (`snapshots.unread`, schema version 3, ids only; the coordinating session's design), so a report over a part-read AppleCare sweep tells "no record" from "not reached" and keeps the conservative rule for a snapshot that doesn't record it (docs/domains/history.md, "The sweeps" and "The Reports screen"). On branch `phase-3-attention-screen`: the Needs-attention screen (`AppModels/NeedsAttentionModel.swift`, `App/Screens/NeedsAttentionView.swift`; docs/domains/history.md, "The Needs-attention screen"): its own sidebar section and an Overview card of counts (the operator's Q6); the twelve rules over the Devices and Mosyle screens' live lists and, for the sweeps and Apple MDM's list, the snapshot the Reports screen's rule picks with that snapshot's own lists; findings recorded only when judged whole, shown marked partial over a part read, a skipped rule said with its reason (the operator, 2026-11-20); kept under the client's Apple org, Mosyle check-in under the Mosyle org (the coordinating session's decision); Dismiss and Snooze (the operator's Q10) in the local history only; the per-client setting naming which Apple service is the Mosyle org in `settings.json`, id only, none by default, shown in Settings for a client with both orgs, a stale id said (the operator's Q7; where it lives, the coordinating session's proposal); a CSV naming its client; the demo's fake findings. No threshold editor yet (the operator kept the defaults, Q8). Not started: the Mosyle collector and scheduled snapshots.

**Owns:** `History/`, `Reports/{coverage,fleetAge,activationLock,migration,diff}`,
`App/Screens/{Changes,Reports}`, `App/Scheduling/`.

**Scope**:

- **SnapshotStore** (SQLite3): abapit's schema + `schema_version` + `org_id`; foreign keys on; dir
  `0700`, file `0600`.
  - **An org's history is never inherited** (coordinating session's proposal, 2026-11-20, for the operator): org ids are
    slugs of names and can come round again, so `OrgStore.uniqueID(for:avoiding:)` also avoids `SnapshotStore.orgIDs()`
    (wired in the collector PR, with the `AppModels → History` edge), and removing an org offers to delete its history
    (`removeAll(org:)`: a question in Settings' removal, so with the Changes screen, the first UI over the history).
- **Import abapit history**: the operator picks `~/.local/share/abapit/history.sqlite` (the open
  panel shows hidden files). Open it read-only, copy rows, map client IDs to org IDs. **Export a
  copy** for sqlite3/Datasette.
  - Imported rows fill `counts` (abapit's have none; `latest` answers from it, docs/domains/history.md), and the store
    refuses abapit's file if it meets one in its own folder: it is imported, never changed in place.
- **Collectors per provider** (Apple now; Mosyle in Phase 7):
  - devices, mdm_servers, assignments, people, content, mdm_enrolled (+ details);
  - **AppleCare sweep** and **Activation Lock sweep** (§3.6);
  - per-resource errors recorded rather than aborting;
  - **decided (operator, 2026-10-31): a snapshot keeps no custom setting's profile.** What can be read again from
    Apple isn't kept, and the profile holds Wi-Fi and VPN passwords while SQLite is outside the Keychain (invariants 3,
    11). A collector stores `Configuration.resource`, the profile withheld, and no hash of it either (a short Wi-Fi
    password's hash is guessed offline); the detail reads the profile live. So a diff sees a profile change only
    through the configuration's other attributes, such as `updatedDateTime`.
- **Diff** (golden parity) and the Changes screen.
  - Activity's `SidebarItem.reads` must change when Changes joins it: Changes is local history, readable in a School org
    and with the audit log refused, but with `[.auditEvents]` alone a School org keeps the section hidden
    (`SidebarItem.shown(for:)`) and a role refused the audit log has it locked (`isLocked(for:)`, Phase 2b review M1).
- **Reports**:
  - coverage (with the new AppleCare fields). **Caution for "out of warranty"**: on the operator's acceptance passes of
    2026-11-19 and 2026-11-20 the one device whose coverage the pass reads had no AppleCare coverage records
    (`orgDevices/{id}/appleCareCoverage: ok, 0 items`; apple-reads runbook, "Answered live"), so "no record" may mean "no AppleCare" rather than "expired". Whether
    Apple lists the standard one-year limited warranty as a coverage is a live check; until it is made, the report says
    so and may estimate from the order date, labelled as an estimate;
  - fleet age;
  - **Activation Lock** (locked devices by `lockType`; `USER` locks flagged "blocks redeploy and
    release");
  - **MDM migration status** (capable / requested / started / failed, deadline countdown);
  - **MDM service health**.
  - Each has a CSV export.
- **Warm start** from the latest snapshot, with the banner.
- **Scheduled snapshots (D5)**:
  - the unattended read-only key (§3.4.4);
  - a login item through `SMAppService.mainApp`;
  - a `MenuBarExtra` (last snapshot, next run, Snapshot now);
  - a daily `NSBackgroundActivityScheduler`;
  - retention: keep N;
  - an opt-in change notification.

**Done when**:

- abapit's own `history.sqlite` imports and the Changes screen shows the same diff abapit shows for
  the same pair;
- reports match the goldens;
- a scheduled run completes with **no Touch ID prompt**, using only the read-only key;
- the review agent has read the unattended-key path.

### Phase 4: ChangeCore and device assignment

**Status:** not started. **Write-path design: stop for operator review of the `WireOperation` and
Guard shapes before implementing** (SwiftGamGui unattended-workflow rule).

**Owns:** `ChangeCore/`, `HTTPCore/{WireOperation,WriteTicket,send}`, `Planners/{assign,probes}`,
`AppleBusiness/AppleWriteBuilders.swift`, `App/ChangePreviewSheet.swift`, `App/Screens/{Assign,Activity,AuditLog}`.

**Scope**:

- **ChangeCore** (§3.8), ported from SwiftGamGui.
- **Audit**: AuditLog + audit screen + CSV.
- **Unfinished-write banner** and `.terminateLater`.
- **Assign/unassign**:
  - the planner (golden parity, including "already assigned" and "not assigned to this service"
    no-ops and unknown serials);
  - a precondition re-read through linkage or the server's device relationships;
  - a bounded activity tracker (status/subStatus), its two enums held to the descriptions of
    `OrgDeviceActivity.Attributes` in the contract;
  - `downloadUrl` opens in the browser.
- **Write probes** in one exemption file. They run only on a Permissions click, and a test guards
  that. One per write category of §3.4.4, the webhooks' among them (Business 2.8): `POST /v1/webhooks` with a body Apple
  must refuse (no `url`), or `PATCH /v1/webhooks/{zero UUID}`, so a key that may manage webhooks is never taken for a
  read-only one (contract-2.8 review M3).
- **Source-scan tests** (§6.4).

**Done when**:

- **One adversarial review agent** tried, by running code, and failed to:
  - replay a preview after an org switch;
  - edit after preview;
  - double-confirm;
  - beat the TTL;
  - quit mid-write;
  - forge a ticket from the app target (must not compile);
  - make a draft execute;
  - send to a non-allowlisted host.
- The lid-close test confirms the TTL counts across sleep.
- `GoldenTests` no longer lists `assign_plan` as awaiting: the planner's parity test reads it.
- After the operator's per-action yes, assign and unassign on a **throwaway device** succeed live. The
  audit digests match the previews, the activity reaches COMPLETED, and the README rows read
  **confirmed**.

### Phase 5: blueprint, configuration, MDM-service writes; profile validation

**Status:** not started. The webhook writes join it (§8.0): create, update, delete, ping and redeliver, each through the
preview, which shows the destination; the reads, `Webhook.asSent` and the URL mask are step 2's.

**Owns:** `Planners/{blueprint,configuration,mdmService}`, `ProfileSchema/`,
`Contracts/device-management/`, `App/Screens/{BlueprintEdit,ConfigurationEdit,MDMServiceEdit}`.

**Scope**:

- **Blueprints**: create (name required; description optional, unlike abapit), update, delete;
  6-relationship add/remove through the planner (golden parity). Apple silently drops invalid IDs, so
  the precondition read verifies membership after the write.
- **Configurations** (`CUSTOM_SETTING`): create, update, delete. Filename must end `.mobileconfig`;
  a PATCH carries at least one field; platforms can be cleared; delete's blast radius = blueprints
  that reference it.
- **MDM services**:
  - create (name + certificate `{name, data(base64)}`, parsed with `SecCertificateCreateWithData` and
    shown before sending);
  - rename;
  - **certificate rotation**;
  - **`defaultProductFamilies`**;
  - `enableMdmDisownFlag`;
  - delete (blocked while devices are assigned; pre-check and explain).
- **ProfileSchema**: parse the plist (`PropertyListSerialization`); check `PayloadType`, key types and
  presence, and platform support against `configuredForPlatforms`; warn about supervised-only keys.
  Warnings don't block, but they appear in the preview.

**Done when** each write is confirmed live on scratch objects, the strict stubs reject every malformed
body shape, and the AirPlay-security example from Apple's docs produces the platform warning.
`GoldenTests` no longer lists `blueprint_relationship` as awaiting: the relationship planner's parity test reads it.

### Phase 6: MDM migration and release

**Status:** not started.

**Owns:** `Planners/{migration,release}`, `App/Screens/{Migration,Release}`.

**Scope**:

- **Migration**: `ASSIGN_DEVICES_WITH_MDM_MIGRATION_DEADLINE` (only for `isMdmMigrationCapable`
  devices; deadline ≤ 90 days, validated with the time zone shown), `UPDATE_MDM_MIGRATION_DEADLINE`
  and `CANCEL_MDM_MIGRATION`, on both scopes. Uses the Phase 3 migration report as its dashboard.
- **`RELEASE_DEVICES`** (Business only; D3):
  - a per-org switch, off by default;
  - on the never-list for drafts;
  - typed org name + device count;
  - blast radius: AppleCare in force, blueprints, Apple-MDM enrollment, and Activation Lock (fetch
    status first; **refuse while `lockType = USER`** unless the operator overrides per device).

**Done when** migration is confirmed live on a throwaway device. Release stays `not yet` until the
operator has a device they mean to release; a strict-stub test is the only coverage until then.

### Phase 7: Mosyle reads, Logs Stream, reconciliation, Device 360

**Status:** 7a merged (PR #8, 2026-10-30); the screens merged (PR #16, 2026-11-12); 7b not started. Split. **7a** (MosyleModels, `MosyleRead`, `MosyleSession`, `MosyleClient` reads, the strict
`MosyleStub`): merged. The rest of the reads, the reports, the screens, Device 360 and the demo fleet: merged
(PR #16; §8.0 step 3). **7b** (the Logs Stream drain, `LogsStore`) and the collectors: after Phase 3's store.
Live checks wait for the operator.

**Owns:** `Mosyle/`, `MosyleModels/`, `Reports/{reconcile,mosylePosture,timeline}`,
`History/{LogsStore,mosyleCollectors}`, `TestSupport/MosyleStub*`, `App/Screens/{Mosyle*,Reconciliation,Device360}`.

**Scope**:

- **Client** (§3.5): `MosyleSession`, envelope classification, pagination to each list's end (defect 2).
- **Devices** with the field allowlist (defect 1) and typed adapters (defect 19).
- **Users, user groups (+ members), device groups (+ `get_info` members and the compliance filter),
  custom device attributes (read), `/adminlogs`** (new).
- **Logs Stream drain** (defect 4) into `LogsStore`, with a CSV export and the compliance timestamp
  parser.
- **Reports**: OS breakdown, stale check-ins (golden parity), reconciliation (golden parity), and a
  device-group compliance view.
- **Device 360 merge** within the active client (§8.0, "Clients").
- **Mosyle snapshot collectors** (defect 6).
- **Mosyle demo fleet.**

**7b: open before it is built** (a review, 2026-11-18). These are proposals for the operator to settle, not
decisions; nothing here is built.

- **The end rule** (proposed, not decided): the answer is keyed by log type, and each type's block has its own
  `Page`, `TotalLogs` and `TotalPages` (compliance per platform, zero_trust under `Events`, dns a bare list), with no
  total for the whole answer. A run ends when every requested type's block reports `TotalLogs` 0 or its `Page` has
  reached its `TotalPages` (an empty bare list counts as done), or at the page cap or the time budget (invariant 7),
  and the screen says which.
- **Paging after a consumed page** (open, no proposal): whether a consumed page shifts the next one is unknown, so the
  drain assumes neither that *p* + 1 is the next unread page nor that page 1 always is. The live check below settles it.
- **A lost answer** (proposed, not decided): HTTPCore retries a transport failure, and a consuming read that Mosyle
  answered but the app never received cannot be asked again. The drain records a transport failure on a request it
  had sent, and the screen says a page may have been consumed and lost.
- **One consumer** (open for the operator): two readers of one Logs Stream queue each lose the other's events.
  abapit (the Python app) may still drain the same queue until it is removed; removing it is the operator's step,
  recorded here with its date before 7b's first live drain.
- **Tripwires that arrive with the drain** (proposed, not decided): a source scan that `logsStream(` has exactly one
  production caller, the drain; a stub Logs read that removes what it returns, with a switch for an answer the app
  never receives.

**Live checks (operator)**:

1. A login, and a 401 from an IP-restricted token reading as such.
2. **The device list's `specific_columns`**: every column the adapter asks for is accepted (no `UNKNOWN_COLUMNS`
   fallback line in the log), both `CurrentConsoleManagedUser` spellings and `os`/`device_type` among them; and
   whether `UNKNOWN_COLUMNS`'s `info` names the columns. None is confirmed: abapit never sent `specific_columns`.
3. The device count per platform against Mosyle's console, and what `rows` means (the page log line shows it).
4. Each list's answer past its last row (users, user groups, device groups): an empty list or which status (any
   other shape fails the read).
5. What a 403 means (a read logs in again once on one, as abapit did; a second refusal is the error).
6. The rest of docs/domains/mosyle.md's "Assumed, check live" list.

**Done when**:

- the acceptance pass is green on the live tenant;
- reconciliation numbers match abapit for the same org pair;
- the user and group counts match Mosyle's console (proving defect 2 is fixed);
- the redaction test passes;
- a drain on a live tenant loses no events across two pages (operator-run).

### Phase 8: Mosyle lost-device actions (D4)

**Status:** not started.

**Owns:** `Planners/lostMode`, `Mosyle/MosyleWriteBuilders.swift`, `App/Screens/LostDevice`.

**Scope**:

- **The flow**: pick a device (or a person, then their devices), then show eligibility:
  - iOS/iPadOS supervised only;
  - macOS gets "no MDM Lost Mode on Mac; use Find My or lock from Mosyle".
- **Actions** through ChangeCore:
  - **enable lost mode** (message required, phone, footnote);
  - **play sound**;
  - **request location**, then read back latitude/longitude through `list` + `specific_columns`,
    shown on a map snapshot with no external tile fetch (or as coordinates only);
  - **disable**.
- **Status polling** of `lostmode_status`. A `LOSTMODE_NOTENABLED` response is classified, not
  guessed.
- **Optional** `update_device` / `assign_device_user` if D4 includes them.

**Done when** each action is confirmed live on the operator's named test device.

### Phase 9: Assist, App Intents, Spotlight

**Status:** the read-only step began 2026-11-24 (operator's Q1, "Six reports + more": the six reports, the Needs-attention
summary and serial lookup). Merged: `ReportCatalog` lists all six reports with bounded number filters and a `holds` line
each, and is the only resolver of report tokens (S9.1). `phase-9-choices-and-evals`: `Assist/Choices` (the run-time pick list, at most 19) and `WordRule` (the plain rule, dev score in `assist-intents.md`), invented dev and held-out samples, code evaluators and the flagged model-eval placeholder. Merged (#48):
`LiveWait`, an intent's bounded, cancellable wait for the screens' own live reads (Apple's devices, services and each service's
device list, Mosyle's devices), a held read under 15 minutes old reused with its age said (the operator, 2026-11-24); the
25-second bound waits on the operator's live check of Siri's and Shortcuts' time limit (docs/domains/assist-intents.md, "Waiting
for a live read"). Merged: `Answers`, one function per question (the six reports, the Needs-attention
summary, serial lookup) in code's words: counts, the data's age and how much was read, at most 10 rows, a fixed phrase for each
error kind, the client named only with two or more (docs/domains/assist-intents.md, "Answers"). Merged (#52): nine read-only App Intents that reach `Answers` alone (the six reports, Needs attention, serial lookup; declared background only, with `.requiresLocalDeviceAuthentication`, both waiting on the operator's live check of what they do on a Mac), one Siri phrase per report in `AppShortcuts.xcstrings`, `check_app.sh` reading the built metadata, `noIntentReachesAWrite`; Needs attention from an intent records nothing (the operator, 2026-11-25: "Don't record (Recommended)") (docs/domains/assist-intents.md, "Intents"). Merged (#51): the model picker, `Assist/{Picker,ModelPicker,Refusals}`, the on-device model's checked pick of a report or rule and its group, refusals before any call, no tools (docs/domains/assist-intents.md, "The model's pick"). On branch `phase-9-ask` (S9.7): the Ask, a question in words on the Reports screen (the operator's Q8, "On the Reports screen") and through Siri (`AskIntent`), a serial sent to the lookup before any model call, the picker's pick answered through `Answers` after "I read that as: …", a draft the operator fills the report with by a click, and with the model off the field off and Siri naming the fixed phrases (docs/domains/assist-intents.md, "The Ask"). S9.10: "Get report CSV" (`GetReportCSVIntent`, Shortcuts only, no Siri phrase) returns a report's CSV as a file, exactly the Reports screen's export for the same report, group and number, through `Answers.reportCSV` (the operator's Q7, "Yes, late this step"); waits on the operator's live check of the file in a Shortcut. On branch `phase-9-explain-attention` (S9.12, the operator's Q3 "Picks + explanations"; the shape the coordinating session's proposal): the Needs-attention screen explains each rule with findings in one to three sentences the on-device model writes from code's facts alone (title, description, threshold, counts, the read, the age), each sentence checked by code and dropped when it fails, shown and never stored, dropped on a switch of client, off and said when the model is; on because its held-out evaluation passed: after the review's fix round (a zero or "all clear" with findings, a part read called whole and a fact's number in another's place now dropped; a scan independent of the checker; a second held-out set written before the fixes) 24 of 24 kept, 0 kept sentences the new scan finds unsupported; Siri doesn't speak it (docs/domains/assist-intents.md, "Explaining what needs attention"). Waits on the operator's look at the screen with the Mac's own model.

**Owns:** `Assist/`, `App/Intents/`.

**Scope**: §5.

**Done when**:

- every assisted flow passes with the model forced unavailable;
- the Evaluations suite reports field accuracy;
- the intent → executor isolation test passes;
- the read intents work from Siri and from `shortcuts run`;
- `check_app.sh` verifies the App Intents metadata and the phrase catalog.

### Phase 10: docs, distribution prep, abapit retirement

**Status:** not started.

- README: build from source (Xcode 27, Personal Team), the live-verification table, history import,
  and a migration note from abapit.
- Developer ID notarization stays deferred until the Developer Program is bought.
- abapit: final release, README pointer, archive.
- Close the open rows in §9.

---

## 9. Risks

1. **Apple rate limits are undocumented.** The third-party reports (about 20 GET/min, 10 POST/hour)
   would make a 1,000-device AppleCare or Activation Lock sweep take close to an hour. Mitigation: the
   adaptive limiter, sweeps only in background snapshots, the linkage-only endpoints, and Phase 1's
   measurement.
2. **The sandbox + Keychain combination** is unproven (SwiftGamGui runs unsandboxed). Phase 0 S1
   settles it. Fallback: sandbox off, with the entitlement check still exact. That is an operator
   decision.
3. **Touch ID friction** if Apple rejects assertion reuse. Mitigation: session reuse (D6) and the
   unattended read-only key for background work.
4. **Personal Team builds expire after 7 days**, and a team change forces re-import. Plan for it in
   the README and the "credentials missing" path.
5. **Mosyle contract uncertainty.** Page sizes, the `remove` key for device groups, `lock_device`'s
   path, `Retry-After` and the Logs Stream page size are unknown. Recorded fixtures and the acceptance
   pass resolve them; never trust Postman examples alone.
6. **Apple API drift.** Apple shipped 7 versions in 6 months. The drift job and `OpenEnum` absorb
   additive changes; breaking changes surface as contract-test failures.
7. **Model availability.** The spike saw `.modelNotReady`. Every flow has a no-model path.
8. **Two apps during the port.** abapit is frozen to fixes; parity goldens pin its behaviour.
9. **The agent sees UI only as images.** Mitigated by thin views, model tests, the screenshot harness
   and the demo org.
10. **App Shortcuts registration for source builds** is unverified (SwiftGamGui confirmed it through
    Shortcuts, but the spoken check is still open).

---

## Appendix A. Apple endpoint matrix

Business = `https://api-business.apple.com/v1/`, School = `https://api-school.apple.com/v1/`.

- `limit` max is 1000.
- Every GET accepts `fields[<type>]`.
- Errors return `ErrorResponse`.
- Doc slug: `developer.apple.com/documentation/applebusinessapi/<slug>`.

| Method and path | B | S | abapit | Phase |
|---|---|---|---|---|
| GET orgDevices; GET orgDevices/{id} | ✓ | ✓ | used | 1 |
| GET orgDevices/{id}/appleCareCoverage | ✓ | ✓ | used | 1 |
| GET orgDevices/{id}/activationLockStatus | ✓ | ✓ | **missing** | 1, 3 |
| GET orgDevices/{id}/assignedServer (404 when unassigned) | ✓ | ✓ | used | 1 |
| GET orgDevices/{id}/relationships/assignedServer | ✓ | ✓ | **missing** | 1 |
| GET mdmServers; GET mdmServers/{id}; GET …/relationships/devices | ✓ | ✓ | used | 1 |
| POST mdmServers; PATCH mdmServers/{id}; DELETE mdmServers/{id} | ✓ | — | used (PATCH: name only) | 5 |
| POST orgDeviceActivities: ASSIGN/UNASSIGN_DEVICES | ✓ | ✓ | used | 4 |
| POST orgDeviceActivities: ASSIGN_DEVICES_WITH_MDM_MIGRATION_DEADLINE, UPDATE_MDM_MIGRATION_DEADLINE, CANCEL_MDM_MIGRATION | ✓ | ✓ | **missing** | 6 |
| POST orgDeviceActivities: RELEASE_DEVICES | ✓ | — | **missing** | 6 |
| GET orgDeviceActivities/{id} | ✓ | ✓ | used | 4 |
| GET mdmDevices | ✓ | — | used | 2 |
| GET mdmDevices/{id}/details | ✓ | — | **missing** (abapit calls undocumented `mdmDevices/{id}`) | 2 |
| GET users; GET users/{id} | ✓ | — | used (`users/{id}` unused) | 2 |
| GET userGroups; GET userGroups/{id}; GET …/relationships/users | ✓ | — | used | 2 |
| GET organizationalUnits; GET …/{id}; GET …/relationships/users | ✓ | — | used (members unused) | 2 |
| GET apps; GET apps/{id} | ✓ | — | list only | 2 |
| GET packages; GET packages/{id} | ✓ | — | list only | 2 |
| GET blueprints (include, limit[rel]); GET blueprints/{id} | ✓ | — | used (no limit[rel]) | 2 |
| POST blueprints; PATCH/DELETE blueprints/{id} | ✓ | — | used | 5 |
| GET/POST/DELETE blueprints/{id}/relationships/{apps,configurations,packages,orgDevices,users,userGroups} (18) | ✓ | — | used | 2 (GET), 5 |
| GET configurations; GET configurations/{id} | ✓ | — | used | 2 |
| POST configurations; PATCH/DELETE configurations/{id} (CUSTOM_SETTING only) | ✓ | — | used | 5 |
| GET auditEvents (filter[startTimestamp], filter[endTimestamp] required; filter[type], filter[actorId], filter[subjectId], cursor) | ✓ | — | used (type only) | 2 |
| GET orgDevices filters (Business 2.7, School 1.8): cursor; filter[serialNumber], [status], [productFamily], [purchaseSourceType], [orderNumber]; filter[addedToOrgDateTime] and filter[orderDateTime], each also [GT], [GTE], [LT], [LTE] | ✓ | ✓ | — (newer) | 8.0 step 2 (`DeviceFilter`, cursor paging); used by Needs attention and 3 |
| GET webhooks; GET webhooks/{id} (2.8) | ✓ | — | — (newer) | 8.0 step 2 |
| GET webhooks/{id}/deliveries (cursor, filter[createdDateTimeAtBefore], filter[createdDateTimeAtOrAfter], filter[deliveryState], include=event) | ✓ | — | — (newer) | 8.0 step 2; the screen and the change feed 8.0 step 6 |
| POST webhooks; PATCH/DELETE webhooks/{id}; POST webhookPings; POST webhookDeliveries (redeliver) | ✓ | — | — (newer) | 5 |
| POST account.apple.com/auth/oauth2/token | ✓ | ✓ | used | 1 |

### Status codes

| Request | Codes |
|---|---|
| GET list | 200/400/401/403/429 |
| GET one | adds 404 |
| POST | 201/400/401/403/409/422/429 |
| PATCH | 200/400/401/403/404/409/422/429 |
| DELETE blueprint or configuration | 204/400/401/403/404/409/429 |
| DELETE mdmServer | 204/400/401/403/404/429 |
| Relationship POST/DELETE | 204/401/403/404/409/422/429 |

### Key enums

The full set is in `Contracts/apple/*.json`.

| Enum | Values |
|---|---|
| OrgDevice `status` | ASSIGNED, UNASSIGNED |
| `productFamily` | iPhone, iPad, iPod, Mac, AppleTV, Watch, Vision (`filter[productFamily]`'s list, 2.7) |
| `purchaseSourceType` | APPLE, RESELLER, MANUALLY_ADDED |
| Activity status | COMPLETED, IN_PROGRESS, STOPPED, FAILED |
| Activity subStatus | SUBMITTED, PRE_PROCESSING, PENDING, PROCESSING, POST_PROCESSING, STOPPING, COMPLETED_WITH_SUCCESS, COMPLETED_WITH_ERROR, COMPLETED_WITH_FAILURE, COMPLETED_POST_PROCESSING_FAILED |
| `lockType` | MDM, USER, NONE |
| AppleCare `status` | ACTIVE, INACTIVE |
| AppleCare `paymentType` | ABE_SUBSCRIPTION, PAID_UP_FRONT, SUBSCRIPTION, NONE |
| MdmServer `serverType` | MDM, APPLE_CONFIGURATOR, APPLE_MDM |
| MdmServer `status` | ACTIVE, INACTIVE, DELETED |
| User `status` | NEW, RELEASED, ACTIVE, DEACTIVATED, LOCKED, LOCKED_FOR_SHARED_IPAD |
| UserGroup `type` | STANDARD, SMART |
| BlueprintStatus | ACTIVE, TO_BE_DELETED |
| ConfigurationPlatform | PLATFORM_MACOS, PLATFORM_IOS (also covers iPadOS), PLATFORM_TVOS, PLATFORM_VISIONOS |
| SupportedOS | SUPPORTED_OS_{UNSPECIFIED, IOS, IPADOS, MACOS, TVOS, WATCHOS, VISIONOS} |
| AuditEventActorType | USER, API_USER, SYSTEM |
| Audit `outcome` | SUCCESS, FAILURE |
| WebhookEventType (2.8) | ORG_DEVICE_ATTRIBUTE_CHANGED, ORG_DEVICE_ATTRIBUTE_MIGRATION_DETAILS_CHANGED, ORG_DEVICE_RELATIONSHIP_ASSIGNED_SERVER_CHANGED, ORG_DEVICE_RELATIONSHIP_WARRANTY_CHANGED |
| Webhook delivery `deliveryState` (2.8) | SUCCEEDED, FAILED, PENDING |
| ConfigurationType (23) | AIR_DROP, AIR_PRINT, APP_ACCESS, APPLE_INTELLIGENCE_SIRI, APPLICATION_LAYER_FIREWALL, AUTHENTICATION_SCREEN_LOCK, CERTIFICATE, CONFERENCE_ROOM_DISPLAY, CONTENT_CACHING, CUSTOM_PROFILE, CUSTOM_SETTING, DATA_MANAGEMENT, ENERGY_SAVER, FILE_VAULT, GATE_KEEPER, ICLOUD, LOGIN_WINDOW, MEDIA_MANAGEMENT, SOFTWARE_UPDATE, VPN, WEB_CLIP, WEB_FILTER, WIFI |

## Appendix B. abapit parity checklist

Routes are in `abapit/web/app.py`. **Retired** means L2/L8 removes the feature by design.

| abapit | Swift | Phase |
|---|---|---|
| `/` dashboard | Overview › Dashboard (+ service health) | 1–2 |
| `/devices`, `/find`, `/devices/{id}` (Device 360) | Devices table, Find ⌘L, inspector (ABM half in 1; Mosyle merge in 7) | 1, 7 |
| `/mdm-servers` list/detail/new/edit/delete | Devices › MDM services (read 1; writes 5) | 1, 5 |
| `/mdm-enrolled` list/detail | Devices › Apple MDM (with `/details`) | 2 |
| `/users`, `/user-groups[/{id}]`, `/org-units[/{id}]` | People (+ user detail, OU members) | 2 |
| `/apps`, `/packages` | Content (+ detail pages) | 2 |
| `/blueprints` list/detail/new/edit/delete/relationships | Content › Blueprints (read 2; writes 5) | 2, 5 |
| `/configurations` list/detail/new/edit/delete | Content › Configurations (read 2; writes 5) | 2, 5 |
| `/audit-events`, `/subscriptions`, `/device-lifecycle` | Activity › Audit, Subscriptions, Lifecycle, **Access & Security** | 2 |
| `/changes`, `/changes/snapshot` | Activity › Changes; Snapshot now | 3 |
| `/assign`, `/activities/{id}` | Devices › Assign; activity status | 4 |
| `/reports/coverage`, `/reports/fleet-age` | Reports (+ Activation Lock, Migration, Service health) | 3 |
| `/reports/mosyle-os-breakdown`, `/reports/mosyle-stale`, `/reports/reconciliation` | Reports › Mosyle posture, Reconciliation | 7 |
| `/device-groups`, `/mosyle-activity` | Mosyle › Device groups (+ members/compliance), Activity & Compliance (+ admin logs) | 7 |
| `/export/{resource}.csv` (all resources and reports) | `fileExporter` on every list and report | 1–7 |
| `/settings` add/edit/activate/delete/probe/test | Settings | 1 |
| `/refresh`, stale banner, warm start | Toolbar Refresh; banner; warm start | 1, 3 |
| CLI `export`, `changes --json`, `snapshot`, `probe`, `orgs` | App Intents via `shortcuts run`; scheduled snapshots | 3, 9 |
| CLI `serve`, `install-app`, `restart-app`, `uninstall-app`, `build_app.sh` | **Retired** (native app; login item in 3) | — |
| CLI `token`, `assign --yes` | **Retired** (L8: no bearer printing; writes only through the preview) | — |
| TrustedHost, cross-origin POST block, `Sec-Fetch-Site` checks | **Retired** (L2: no listener) | — |

## Appendix C. Mosyle Business operation matrix

Host `https://businessapi.mosyle.com/v1`, POST only. Confidence: OD = Mosyle official doc, PM = Postman,
LV = live, 3P = third party, G = guess.

| Path / operation | R/W | Risk | abapit | Port | Conf |
|---|---|---|---|---|---|
| /login | auth | — | used | 7 | OD, PM, LV |
| /devices `list` (os required; filters; `specific_columns`) | R | — | used (os/page only) | 7 | OD, PM, LV |
| /devices `list_custom_device_attributes` | R | — | — | 7 | OD |
| /users `list_users`; /usergroups `list_usergroup` | R | — | used (paging bug) | 7 | PM, OD |
| /devicegroups `list_devicegroup` (os required; object response) | R | — | used | 7 | PM, LV |
| /devicegroups `get_info` (members; compliance filter) | R | — | — | 7 | OD, PM |
| /adminlogs (no operation; date/user filters) | R | — | — | 7 | OD |
| logs host /login, /logsstream (consuming) | R* | consumes | used (page 1) | 7 | OD (shape), LV (consuming: one observation) |
| /lostmode `enable`, `disable`, `play_sound`, `request_location` | W | disruptive / benign | — | 8 (D4) | OD, PM |
| /devices `update_device`, `assign_device_user` | W | low | — | 8 if D4 | OD, PM |
| /devices `change_to_limbo`, `restart_devices`, `shutdown_devices` | W | disruptive | — | not built | OD, PM |
| /devices `wipe_devices`, `lock_device`, `enable/disable_activationlock` | W | **destructive** | — | not built | OD, PM (lock: PM path bug), 3P |
| /devices `create_custom_device_attributes`; /variables `save`/`delete`/`list` | W/R | low–medium | — | not built | OD, PM |
| /users `create_user`/`update_user`; /usergroups `create`/`update`/`insert_users`/`remove_users`; /devicegroups `update_devices` | W | medium | — | not built | PM |

## Appendix D. Apple first-party packages: verdicts

Releases as of 2026-10-16. Verdicts apply to this app (L5).

| Package | Verdict |
|---|---|
| swift-openapi-generator 1.14.1 / runtime 1.13.1 / urlsession 1.3.2 | **Avoid** (no official spec; hides request bytes) |
| swift-http-types 1.8.0, swift-http-structured-headers 1.7.0 | Avoid |
| swift-crypto 5.0.1 / `_CryptoExtras`, swift-asn1 1.7.3, swift-certificates 1.21.0 | Avoid (system CryptoKit + Security cover ES256, PEM and DER certificates) |
| swift-argument-parser 1.8.2 | Avoid (no CLI, L8) |
| swift-async-algorithms 1.1.7, swift-collections 1.7.3 | Avoid (hand-write debounce and ordered keys) |
| swift-log, swift-configuration, swift-system, swift-service-lifecycle, swift-nio, async-http-client | Avoid (os.Logger, URLSession, system frameworks) |
| swift-subprocess 1.0.2 | Avoid (no subprocesses) |
| swift-testing, swift-format | Use the **toolchain** copies; check in a `.swift-format` |
| apple/device-management `release` @ `9e7fdbe2` (Release-v27.2) | **Use as vendored data** (Phase 5) |
| apple/apple-ads-platform-api-swift v1.109.0 | **Read as a reference** for Apple's own ES256 / client-credentials / single-flight token code; don't depend on it |
| apple/foundation-models-utilities 1.1.0-beta1 | Revisit after it leaves beta |

## Appendix E. SDK symbols checked on this Mac (2026-10-16)

Checked against `MacOSX27.0.sdk` (Xcode 27.0 27A266a, Swift 6.4).

| Area | Present |
|---|---|
| Observation | `Observations` (macOS 26) |
| SwiftData | `#Index`, `#Unique`, `HistoryDescriptor`, `fetchHistory` (macOS 15). Not used (L7) |
| SwiftUI | `Table`, `TableColumnCustomization`, `MenuBarExtra`, `inspector`, `searchable`, `ToolbarSpacer`, `alert(error:)`, `tableStyle` |
| Liquid Glass | `glassEffect(_:in:)`, `GlassEffectContainer` |
| Charts | `BarMark`, `SectorMark`, `LinePlot`, `AreaPlot`, `Chart3D` (macOS 26) |
| AppIntents | `IndexedEntity`, `IndexedEntityQuery`, `SnippetIntent`, `IntentModes`, `TransientAppEntity`, `UniqueAppEntityQuery`, `EntityPropertyQuery`, `URLRepresentableEntity`, `AppIntentsPackage`, `@ComputedProperty`/`@DeferredProperty` (with Spotlight `indexingKey`) |
| CoreSpotlight | `CSSearchableIndex.isIndexingAvailable` |
| ServiceManagement | `SMAppService` (`mainApp`, `loginItem(identifier:)`, `agent(plistName:)`) |
| Foundation | `NSBackgroundActivityScheduler` |
| Xcode 27 test frameworks | `Testing`, `XCTest`, `XCUIAutomation`, `AppIntentsTesting`, `Evaluations`, `_Testing_AppKit` |

The 2026-10-08 draft's Appendix A also verified FoundationModels, AppIntents modes, Security, CryptoKit
and LocalAuthentication symbols; Phase 0 re-runs that list.

**Not found or not verified:**

- `Data.Base64EncodingOptions.base64URLAlphabet` (not found by header grep; the fallback is in §3.4.2);
- `ProgressManager`;
- Shortcuts automations on macOS;
- `.requiresLocalDeviceAuthentication` behaviour on a Mac.

## Appendix F. Sources (fetched 2026-10-16)

**Apple API documentation and announcements**

- Apple Business API docs: https://developer.apple.com/documentation/applebusinessapi. The old
  `applebusinessmanagerapi` path returns 404.
- Apple School Manager API: https://developer.apple.com/documentation/appleschoolmanagerapi
- Changelog: https://developer.apple.com/documentation/apple-school-and-business-manager-api/apple-school-manager-and-apple-business-api-changelog
- OAuth: https://developer.apple.com/documentation/apple-school-and-business-manager-api/implementing-oauth-for-the-apple-school-manager-and-apple-business-api
- Permissions: https://support.apple.com/guide/business/axm33189f66a/web
- Release notes: https://support.apple.com/guide/business/release-notes-axm357705f83/web
- WWDC26 session 206: https://developer.apple.com/videos/play/wwdc2026/206
- Apple Business announcement: https://www.apple.com/nz/newsroom/2026/03/introducing-apple-business/

**Rate limits (third party)**

- https://pkg.go.dev/github.com/neilmartin83/terraform-provider-axm
- https://pkg.go.dev/github.com/hitoshiichikawa/apple-business-go

**Apple open source**

- https://github.com/apple/device-management (`release` branch)
- https://github.com/apple/apple-ads-platform-api-swift
- https://github.com/apple/swift-openapi-generator

**Mosyle**

- Postman collection: https://mybusiness.mosyle.com/downloads/api-docs/API%20Business.json
- Mosyle's in-console API doc, as captured in the 2026-06-18 abapit session
- Third-party clients: https://github.com/grokability/snipe-it/issues/19790, https://github.com/SMillerDev/terraform-provider-mosyle, JasonRobertson/PS-Mosyle, christovic/mosyle2snipe
- Integration docs: https://support.1password.com/saas-manager-mosyle/, https://docs.axonius.com/docs/mosyle

**Local reference code**

- SwiftGamGui at `bfdb494`: `CLAUDE.md`, `docs/plans/2026-10-08-native-gamgui.md`, `docs/plans/2026-10-09-write-path-options.md`, `docs/domains/secrets.md`, `docs/failure-log/`
- abapit at `9875ee7`
