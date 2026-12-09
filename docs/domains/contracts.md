# Domain: contracts

**One line:** Apple publishes no OpenAPI spec, so `scripts/apple_contracts.py` turns Apple's DocC JSON
into `Contracts/apple/*.json`, and every model, stub and client is checked against it (plan §3.10;
invariant 10).

**Owns invariant(s):** #10 (forward-compatible decoding), and the "stub lies" rule's source of truth.

**Enforcement home:** `ContractManifestTests` (Phase 0: counts, shapes, examples parse); per-model contract
tests (Phases 1–2); the weekly `Contracts drift` workflow, for Apple's DocC and three of Apple's guides: an issue that
names what moved, and a comment on it when a later crawl finds a drift it hasn't reported. `DriftWorkflowTests` holds the
workflow's shape.

## Files

- `scripts/apple_contracts.py` — the crawler. Standard library only; fetches only `developer.apple.com`
  over HTTPS; every page is data (JSON-parsed, capped at 4 MiB, at most 1,500 pages per root).
- `Contracts/apple/business-2.8.json`, `school-1.8.json` — endpoints (method, path, parameters with
  `allowedValues`/`maximum`, body, status codes, which examples exist), objects (properties) and enums
  (possible values). Sorted, no timestamps: a re-run that finds nothing new changes nothing. Since 2026-12-04 also
  what Apple says only in words: each object property's `description`, an endpoint's `discussion` (its paragraphs and
  table cells, without headings and examples), and `deprecatedAt` and `deprecationSummary` when Apple marks a deprecation
  (none today).
- `Contracts/apple/guides.json` — the words of three guides Apple keeps under another doc root
  (`/documentation/apple-school-and-business-manager-api/`): the changelog, the OAuth guide and the webhook events
  guide. One entry per heading, paragraph or code line; every unbroken run of 50 or more token characters is written
  `(sample)` when it looks like a token (a digest, a JWT part, base64), so Apple's sample tokens stay out of the repo;
  a hyphenated slug or a URL stays (`scrub` in the generator). A guide that is gone stops the crawl.
- `scripts/contract_summary.py` — what moved between two manifests, by name (the version, endpoints, parameters, status
  codes, objects, properties, enum values, and the words that moved: abstract, introducedAt, a parameter's or response's
  type). The drift job puts its output in the issue. Standard library only; reads two local files.
- `scripts/drift_report.sh` — the drift job's report step, kept in a file so `scripts/drift_report_selftest.py` (run by
  `DriftWorkflowTests`) can run it against a stand-in `gh`. Only issues and comments by `github-actions` count as a
  report, and a body is cut at 60,000 bytes (GitHub refuses over 65,536 characters).
- `Tests/Fixtures/docc/<scope>/<slug>.{request,response}.json` — every JSON example Apple wrote.
- `Contracts/mosyle/operations.json` — hand-written, each part of a row citing the source that shows it: Mosyle's
  in-console doc as the operator captured it (not public, not in this repo), the Postman collection, live use. Read the
  source itself before citing it; the plan's Appendix C is a summary, not a source (failure-log 2026-12-09: rows written
  from the summary cited sources that don't show them, and marked as guesses what the doc documents).
- `scripts/device_management_schemas.py` and `Contracts/device-management/profiles-27.2.json`: every MDM profile
  payload in apple/device-management at the pinned `9e7fdbe2` (Release-v27.2). That is 127 payload files (121 payload
  types: `com.apple.MCX` is split over six files, `com.apple.extensiblesso` over two) and 2,324 keys, each with its
  path, type, value type and presence, and each payload's supported OS. `describedAsSecret` marks the 45 keys whose
  description is a secret's (the script's `SECRET`; never a flag); the descriptions themselves aren't stored.
  - How it's fetched: HTTPS from `api.github.com` (the tree, once) and `raw.githubusercontent.com` (each file at
    the commit), with no redirect followed.
  - How it's checked: each file's bytes against the tree's git blob hash, then `yaml.safe_load`. Each file's SHA-256,
    a SHA-256 over their sorted SHA-256s (one per line, so it is recomputable from the output alone), the PyYAML version
    and Apple's MIT licence are in the output. Files are in path order and keys in the YAML's own, so two runs at the
    same pin write the same bytes (checked 2026-11-03).
  - PyYAML runs only in a dev venv. The output is committed, so CI never runs the script.
  - Read since 2026-11-03 by `ProfileSchemaContractTests`, which holds `ProfileText`'s masking to it: every payload
    written with each key in its real nesting, the values masked exactly its `secrets`, `overMasked` and data keys, each
    `describedAsSecret` key on `secrets` or `notSecret`, and the counts and SHA-256 recomputed from the payloads. The
    detail is in [apple-reads.md](apple-reads.md) ("What `ProfileText` masks"). Phase 5 adds the custom-setting
    validation the plan names.
  - The drift workflow's second job (`Profile schema pin`, since 2026-12-04) compares the pin with the head of
    apple/device-management's release branch each week and opens one issue per new head, listing the profile schemas
    that changed. It never moves the pin: that is the operator's decision. The job opens an issue only when none is open for
    that head, so closing it does not end it: while the pin is behind, a new issue is created every week. Staying on the
    current pin therefore means a weekly reminder; the way to stop it is to move the pin (or leave the issue open).
    The pin moved from Release-v27.0 to Release-v27.2 by the operator's decision of 2026-12-09 (one profile schema
    changed: the SSO payload gained `AlwaysUseLoginUI` and an `AdditionalHTTPHeaders` dictionary, whose values the header
    rule masks and `ProfileSchemaContractTests` holds on `secrets`).
- `.github/workflows/contracts-drift.yml` — weekly. One open drift issue at a time. Its body names what moved
  (`contract_summary.py`) and carries a fingerprint of the diff; a crawl whose diff the open issue hasn't reported is
  added to it as a comment; the whole diff is in the run's summary. Until 2026-12-04 a run that found an open issue said
  nothing (failure-log 2026-12-04). A second job watches the profile-schema pin.

## How it works

The crawler starts at `/documentation/applebusinessapi` and `/documentation/appleschoolmanagerapi`,
follows every `references` URL under the same root, and classifies each page by its
`primaryContentSections`: a `restEndpoint` is an endpoint, `properties` an object, `possibleValues` an
enum. Example code listings sit under Request/Response tabs; a JSON listing (or a curl `-d '…'` body) is
written as a fixture.

## First run (2026-10-16)

Business 2.6: 57 endpoints, 272 objects, 27 enums. School 1.7: 11 endpoints, 51 objects, 7 enums. 53
Business and 11 School example files. The counts match the plan's research (§8 Phase 0). The crawl takes
about two minutes.

## Business 2.8 and School 1.8 (2026-11-11, drift issue #11)

Business 2.8: 65 endpoints, 312 objects, 28 enums. School 1.8: 11 endpoints, 51 objects, 7 enums. 72 Business and 18
School example files (61 and 17 before). The crawl took two and a half minutes. What moved:

- **The device list's filters** (Business 2.7 and School 1.8, 2026-10-29): `GET orgDevices` documents `cursor` and 15
  filters: `filter[serialNumber]`, `[status]`, `[productFamily]`, `[purchaseSourceType]`, `[orderNumber]`, and
  `filter[addedToOrgDateTime]` and `filter[orderDateTime]`, each also as `[GT]`, `[GTE]`, `[LT]` and `[LTE]`. None has
  `allowedValues`: the three enum filters list their values in their descriptions ("Possible values: …"), which
  `ModelContractTests` reads, and `ProductFamily` gained `iPod` from that list. `ProductFamily` is also
  `MDMDevice.productFamily`'s type, whose values Apple documents nowhere, so `iPod` reaches it too, unchecked there;
  `ServiceProductFamily` (`MdmServerProductFamily`, a documented enum) lists `IPOD`, which backs it. A second
  device-list example (`get-org-devices.response.2.json`) is a filtered page whose next link carries the filters and
  the cursor.
- **Webhooks** (Business 2.8, 2026-11-04): eight endpoints, three reads (`GET webhooks`, `webhooks/{id}`,
  `webhooks/{id}/deliveries`) and five writes; `WebhookEventType` (4 values); the objects `Webhook`, `WebhookDelivery`
  and `WebhookEvent`. Apple's deliveries example names its event and includes none.
- **Audit values**: `AuditEventType` +3 (`WEBHOOK_CREATED`, `_UPDATED`, `_DELETED`), `AuditEventCategory` +2
  (`ACCESS_MANAGEMENT`, `WEBHOOK_ACTIVITY`), `AuditEventSubjectType` +4 (`ROLE`, `IDP`, `INVITATION`, `WEBHOOK`), and the
  webhook payload objects; `WEBHOOK_DELETED`'s payload has no object, the fifteenth with no fields.
- **Examples fixed or lost**: the device examples now say `purchaseSourceId`, as the field list always did (the one
  known gap is gone); the org unit's member list page was renamed (`get-all-user-ids-for-an-organizational-unit`) and
  lost its example. Every page's `introducedAt` moved to the version.

## Gotchas / stub-lies traps

- Apple's own enum lists are incomplete (`AuditEventCategory`, `AuditEventSubjectType`, plan §3.3): an
  enum's contract test allows the documented gaps, listed in the test, never silently.
- **A value set can live in prose.** The device filters' values are only in their descriptions, so the enums are held to
  the text ("Possible values: A, B, and C"); a rewording breaks that test before it lets a value through unseen.
- **An object property's value set can live in prose too**: `MdmServer.Attributes.serverType` ("MDM, APPLE_CONFIGURATOR,
  APPLE_MDM"), and `OrgDeviceActivity.Attributes.status` and `subStatus` ("Possible values: …"). The contract keeps each
  property's `description` since 2026-12-04; `ModelContractTests` holds `ServiceType` to it, and Phase 4 holds the
  activity enums to theirs.
- **Apple's guides are another doc root** (`/documentation/apple-school-and-business-manager-api/…`), which the crawl of
  the two API roots never reaches. Three are kept by name in `Contracts/apple/guides.json` and watched by the drift job
  since 2026-12-04: the changelog (Apple announces versions, deprecations and removals there), the OAuth guide (the token
  URL, the assertion's audience and lifetime, the scopes) and "Understanding webhook events". No other guide is watched.
  The webhook payloads' shape and types were copied from the third into `WebhookTests` as Apple's five examples on
  2026-11-11: re-read it when a drift issue shows that guide changed.
- Apple's Create-a-Configuration example sends `com.apple.airplay.security` with `PLATFORM_IOS`, which the
  device-management schema marks tvOS-only (plan §2.1): examples are inputs, not truths.
- Some list endpoints have no example (`GET /v1/auditEvents`, `/v1/blueprints`, `/v1/configurations`,
  `/v1/mdmDevices`): their decode tests use recorded, scrubbed responses (Phase 2).

## To do common tasks here

- Regenerate the profile schemas, which changes nothing at the same pin:
  `<a venv with PyYAML>/bin/python -I -B scripts/device_management_schemas.py --out Contracts/device-management`.
  To move the pin (the operator's decision), set `COMMIT`, `RELEASE` and `VERSION`, regenerate, then update
  `ProfileSchemaContractTests` (the pin and counts in `theContractIsThePinnedRelease`, the needle count, and a list
  entry for each newly marked or newly masked key, with Apple's description read), the plan's Appendix E row and this
  file.
- Regenerate: `python3 -I -B scripts/apple_contracts.py --out Contracts/apple --examples Tests/Fixtures/docc`,
  then `scripts/test.sh`. A version bump renames the file; update `ContractManifestTests`' arguments and
  the plan.
