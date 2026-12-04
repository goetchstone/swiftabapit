# 2026-10-17 — Four routes around the screen models' package boundary

- **Symptom:** an adversarial review of the Phase 1b integration commit (`f6253b7`, which moved the screen models into
  their own package, `Packages/AbapitApp`) found the compiler refused every `package` read it tried, and four routes
  around the boundary stayed open, each with every check green (PR #7 lists the mutants). H1: `withUnsafePointer(to:)`
  plus `UnsafeRawPointer.load` read a key's and a secret's bytes from AppModels or the app. H2: a manifest that
  branched on `SDKROOT` (set when `swift` evaluates it, unset under xcodebuild) gave Xcode `-disable-access-control`
  while `scripts/check_graph.py` saw none. M1: `OTHER_SWIFT_FLAGS = -Xfrontend -disable-access-control` in
  `Config/Base.xcconfig`. M2: an unapplied `self.send` in `Transport.swift` or TestSupport, unseen once the needle was
  narrowed to `.send(`. M3: AppModels had lost its import list in the move, so `import Network` passed. L1: a third
  local package in the Xcode project. L3: `MemoryStore.holdNextKey()` reset a waiting write, and an unreleased hold
  spun forever. PR #6 had merged at `f6253b7` before the fix landed, so `main` carried the routes until PR #7 merged
  on 2026-10-30. No tenant was read.
- **Cause:** the boundary was held by access levels and by scans of names. Raw memory, the build's own settings and a
  manifest that reads its environment are outside both, and the graph check evaluated the manifest with `swift`,
  which is not how Xcode builds it.
- **Why not caught:** not recorded in the commit. The move to a package was itself the answer to a verifier round
  (failure-log 2026-10-16, "the screen models had no tests", "At the merge"), and PR #6 merged before the fix for that
  move's own review was ready.
- **Fix:** `c615dbb` (PR #7, merged 2026-10-30). All ten of the review's mutants fail their check.
- **Prevention:** `RouteTests.theAppSideTouchesNoRawMemory` and `BoundaryTests.theScreenModelsTouchNoRawMemory` (H1);
  `check_manifest_text` and `MANIFEST_REFUSED` in `scripts/check_graph.py` (H2);
  `RouteTests.noBuildSettingOpensThePackageBoundary` (M1); `RouteTests.everySendIsADeclarationButHTTPClientsCall` and
  `theSendCounterTellsADeclarationFromAUse` (M2); `BoundaryTests.theScreenModelsImportOnlyTheirModules` (M3);
  `PackageGraphTests.thereAreNoPackageDependencies` (L1). These are scans of names: raw memory inside AbapitKit is
  still review's to read (apple-reads runbook). Backfilled 2026-12-04: `c615dbb` was a `fix:` commit with no entry and
  no `no-failure-log:` reason.
