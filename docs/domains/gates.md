# Domain: the gates (source scans and the Release gate)

**One line:** the checks that hold the invariants the compiler can't: source scans over the app and the
package (`SourceScanTests`), and `scripts/check_app.sh` over the built Release app (plan §3.9).

**Owns invariant(s):** the structural halves of #1–#4 (one door per route, reads by type, the Keychain only in
the Vault, no listener) and plan §3.9's "no debug code in Release". Each invariant's own runbook names its
home; this one says how the homes themselves work and fail.

**Enforcement home:** `ScannerTests` (the scanner finds every spelling each needle list must find, and its
lexer reads literals as Swift does), `TreeTests` (the scans read the whole tree), `DebugOnlyTests`,
`GateScriptTests` (no pipe into `grep -q`), and the mutants recorded in each gate change's PR.
The gate scripts have standing mutants too: `scripts/check_app_mutants.sh` (CI: 24 changed copies of the
Release app, each refused for its own reason) and `scripts/check_graph_selftest.py` (`scripts/test.sh`:
mutant manifests).

## Files
- `Packages/AbapitKit/Sources/TestSupport/Fixtures.swift` — `SourceScan`: `code(_:strings:)` (the lexer),
  `mentions`/`files(in:matching:except:)` (needles), `outsideDebug` (`#if DEBUG` regions), `unreadable` (what
  the lexer can't follow), `imports(of:)`.
- `Packages/AbapitKit/Tests/SourceScanTests/` — `RouteTests` (the needle lists and where each may appear),
  `PackageGraphTests` (edges, imports, `TestSupport` only in debug code), `DebugOnlyTests` (every `ABAPIT_`
  switch, every environment, argument or defaults read, and Vault's `MemoryStore` in debug code), `TreeTests`
  (every file lexes, and only Swift is compiled), `GateScriptTests` (the scripts' pipes), `ScannerTests` (the
  scanner's own tests).
  `ViewWiringTests` holds fixes that live in a view's wiring, where no model test reaches, as the code they are.
  `GoldenTests` holds every parity golden to the pin and to a test that reads it, or to the phase that will.
- `scripts/check_app.sh` — the Release gate; CI runs it on the Release build and again after an incremental
  `DEPLOYMENT_POSTPROCESSING=YES` build (an archive's strip), which costs seconds.
- `scripts/check_app_selftest.sh` — the gate's test of its Info.plist and bundle-folder checks: copies of a Release app,
  each with one inbound door, must each be refused by name. CI runs it after the gate. Of its first ten doors, eight are
  inbound doors and two are guards (the date value JSON can't hold, and `LSEnvironment`); the thirteen added after a review
  are the stamps' type and name, a nested app or extension in `Contents` or `Resources`, a file in a folder the build
  never writes, a scripting definition, `InfoPlist.*` files, a symlink, and a nested app in `MacOS`.
- `Fuzz/AbapitFuzz.swift`, `Fuzz/corpus/`, `Fuzz/abapit.dict`, `scripts/fuzz.sh` — CI's `fuzz (libFuzzer)` job, on Linux: the pure modules compiled as one module; an input's first byte picks the target, and a failed property traps.
- `scripts/check_graph.py`, `scripts/check_text.py` — the manifest SwiftPM evaluates; invisible characters.
- `scripts/check_keys.sh`, `scripts/check_keys_selftest.py` — refuse a private key in a tracked or staged file (the working tree and the index are both read): a PEM private-key header, the base64 of a header's start, the fixed prefix of a P-256 PKCS#8 key (the 138-byte form of the fixture keys and the 150-byte form an Apple `.p8` is believed to hold), and the start of a headerless SEC1 EC key. The Generic-patterns secret-scanning setting is not offered for this repository, so this script is the only content check for a private key. Four files hold throwaway keys or header text and are excluded, but their matching lines are pinned by a hash (`PIN` in the script; update it only when `scripts/gen_fixtures.py` regenerates the fixture or the header text changes: `bash scripts/check_keys.sh --show-pin`). CI's hygiene job runs both. Out of scope: UTF-16, gzip, `.ppk`, a header split across lines, and an untracked, unstaged file; CI sees a key only after it was pushed.
- `scripts/check_graph_selftest.py`, `scripts/check_text_selftest.py` — those two checks' standing mutants:
  15 changed manifests, one for each refusal the graph check can print (`scripts/test.sh`), and 14 files in
  temporary repositories, one for each clause of `invisible` (CI's hygiene job). The text check's file also holds
  the not-UTF-8 and PNG cases and the names the tracked-secret grep in `ci.yml` must match (`CI_YML=<copy>` to weaken it). Each must be refused for its
  own reason. A new refusal in either check gets its mutant there in the same PR. To see one fail, point it
  at a scratch copy of the check with a rule removed (`CHECK_GRAPH=<copy>`, `CHECK_TEXT=<copy>`).

## How it works
- **What a scan reads.** `SourceScan.code` blanks every comment (nested too) and, unless asked to keep them,
  string literals' contents, scalar for scalar with line breaks kept. It follows raw strings, multi-line
  strings, escapes, interpolations (code again), `#/…/#` regex literals and raw identifiers (`` `a // b` ``).
  A line ends at LF or CR, as it does for swiftc.
- **What it can't read, it refuses.** A bare `/…/` regex literal is the one construct the lexer doesn't follow,
  so `TreeTests` refuses any `/` in code that isn't division with a space on each side (`a / b`). Write a regex
  as `#/…/#`. App/ may hold Swift and the inert files a catalog needs; any other file there (an `.m`, a `.c`)
  is refused, since Xcode compiles whatever is put in the synchronized folder. No link may sit at or under a
  root: SwiftPM compiles through a linked folder, and the scans' file walk doesn't descend into one.
- **What counts.** Code and string literals count; comments never do. A string is how a run-time lookup
  names a class (`NSClassFromString("NSURLSession")`), and `nothingLooksCodeUpByName` refuses the lookups.
- **How a needle matches.** Anywhere, inside a longer name too (`URLSession` finds `NSURLSession` and
  `URLSessionConfiguration`), and across whitespace and a raw identifier's backticks. Only a whole `except`
  name is excused (`URLSessionTransport`, in the package only).
- **How a name matches** (`SourceScan.names`, `outsideDebug(…, names:)`): whole, in code only, for a name that
  sits inside common ones: `send` (not `sender`), `Process` (not `ProcessInfo`), `environ` (not `environment`).
- **Debug-only code.** `outsideDebug` reads `#if`/`#elseif`/`#else`/`#endif` from the code alone and counts
  only the true branch of a condition that is exactly `DEBUG`, at any depth. Release code names no `ABAPIT_`
  switch, and no `ProcessInfo`, `CommandLine`, `getenv`, `_NSGetArg…`, `UserDefaults`, `AppStorage`,
  `CFPreferences`, `sysctl`, `KERN_PROC…`, `proc_pid…` or `environ`.
- **Where the transport may be.** Only `AppleClient` builds `URLSessionTransport`, and only `HTTPClient` calls a
  transport's `send` (it takes any `URLRequest`, past the host allowlist and the Executor). The name `send`
  appears in code only in `HTTPCore` and the stubs, so an extension of a conforming type can't call it bare.
- **Who makes a request.** The read and auth makers' needles, and `onlyARequestIsMadeWithAHost`: a call with
  `host:` first is made only on `ReadRequest`, `AuthRequest`, an `init` or `URL.make`, never on another name
  or a bracket (`[ReadRequest].Element(host:…)`, `(ReadRequest)(host:…)`).
  No scan sees every way a request is made, and Apple's two maker files are not counted (`RouteTests.labelled`): what
  holds is `HTTPClient`'s check of each request as it leaves ([http-core.md](http-core.md)).
- **No second door.** Nothing starts a program (`Process`, `posix_spawn`, `execv…`, an AppleScript or a user
  script task): a child inherits the network entitlement and fetches past the transport.
- **No fetch around the transport.** Nothing names `Data(contentsOf:)` and its kin, `AsyncImage`,
  `NSImage(byReferencing:)`, `Stream.getStreamsToHost`, `NSAttributedString(url:` or `NSURLDownload(`, nor takes
  `Data.init`, `NSData.init` or `NSImage.init` unapplied. Nothing makes a `Text` link (`AttributedString(markdown`,
  `LocalizedStringKey(`, a `](http` in a string). Nothing hands a URL to another app through `NSWorkspace`, `openURL`,
  `OpenURLIntent` or `Link` (what else can is in "Not covered" below), in the package or the app. The phase that opens an activity's
  `downloadUrl` in the browser names the one file that may, with an https-only check and its test, as a reviewed change
  to `RouteTests.nothingFetchesOutsideTheTransport`.
- **The Release gate's code checks** run on a stripped copy (`strip -D`, as an archive does) and then on the
  binary as built. Both must be clean. A hit only the second pass finds is in the symbol table alone: the gate
  says so, because an archive would ship that code unseen. It refuses the reads by their selectors and imports:
  `environment`, `arguments`, `standardUserDefaults`, `valueForKey:`, `getenv` and kin, Darwin's `environ`
  getter, `sysctl`, `proc_pid…`, `CommandLine`, the `NSUserDefaults` class, `AppStorage`, `CFPreferences`. It
  refuses a child process's imports (`NSTask`, which is `Process`; `posix_spawn`; `execv…`; the script tasks).
  It refuses TestSupport's names and Vault's `MemoryStore` in `strings -a` and in `nm`.
- **The Release gate's Info.plist check.** The keys are exactly the thirteen the build writes, plus the toolchain's
  stamps, named one by one, each a string (`BuildMachineOSBuild`, `DTCompiler`, `DTPlatformBuild`, `DTPlatformName`,
  `DTPlatformVersion`, `DTSDKBuild`, `DTSDKName`, `DTXcode`, `DTXcodeBuild`): no `DT…` wildcard. A URL scheme, a document
  type, a Service, AppleScript or an activity type is a key, so each is refused by name. `Contents` holds exactly
  `Info.plist`, `PkgInfo`, `MacOS`, `Resources` and `_CodeSignature` (a clean Release build holds just these), `MacOS`
  to exactly `abapit`, `Resources` to no symlink and no `InfoPlist.*` (any case, matching `TreeTests`), so
  `Library`, `XPCServices`, `PlugIns`, `Helpers`, `Extensions`, `SharedSupport` and anything else are refused. `Resources`
  holds no `Info.plist`, `.app`, `.appex`, `.xpc`, `.bundle`, `.framework`, `.sdef` or `InfoPlist.strings`, and
  `TreeTests` refuses an `InfoPlist` string catalog under `App/`.
  `RouteTests.theInfoPlistIsGeneratedFromThreeKeys` holds the build settings: no `INFOPLIST_FILE`, three `INFOPLIST_KEY_`s.
- **No other way to a host.** `RouteTests.nothingReachesAHostAnotherWay` refuses, in the package and the app,
  Foundation's stream pair and `Host`, the resolver (`getaddrinfo`, `gethostby…`), the whole names `socket` and
  `connect` (taken unapplied, `socket(` isn't there to find), an attributed string read from a document or HTML, a web
  view and a sharing service. The Release gate refuses, as imports, exactly these (`_socket`, `_connect`, `_connectx`, `_getaddrinfo`,
  `_gethostbyname`, `_gethostbyname2`, `_gethostbyaddr`, `NSHost`, `CFHost`, `NSStream`, `NSInputStream`,
  `NSOutputStream`, `CFStreamCreatePairWith…`, `AsyncImage`, `NSWorkspace`, `_LSOpen…`, `NSSharingService`,
  `WKWebView`, `_WebKit_SwiftUI`): it reads the binary, so it sees code no scan read. Only `_socket`, `_connect`,
  `_getaddrinfo`, `NSHost` and `NSStream` were proven refused at the binary level (by a probe build). The source scan and the import allowlist hold the rest: `NWConnection`,
  `NSURLConnection`, `CFReadStream`, `dlsym` and other run-time lookups. Both are lists of the routes found so far, not
  every route (failure-log 2026-11-18, "a probe reached a host past every gate").
- **What Xcode compiles.** `TreeTests.theProjectCompilesOnlyTheAppFolder` holds the project to one synchronized
  folder (`App`), one target, four file references and no script, copy or rule phase. A second folder (`Extras/`)
  compiled into the app past every scan. `scripts/check_graph.py` holds the same for SwiftPM (no custom `path`).

## Invariants & failure history
- failure-log 2026-10-16, "the gate checked names, not values" (Phase 0): exact entitlements, one Mach-O,
  the tokenizing import scan.
- failure-log 2026-10-16, "the gate looked for what it could not see" (Phase 1b review H3, M1 and LOW, and a
  pipe that hid every `nm` hit): this runbook's gotchas.
- failure-log 2026-10-17, "four routes around the screen models' package boundary" (the integration review of
  `f6253b7`): raw memory, a manifest that reads its environment, build settings, an unapplied `send`, the import list.
- failure-log 2026-12-03, "the text check skipped what it could not read": a file that isn't UTF-8 now fails
  `check_text.py` (a real PNG, by name and signature together, is the one skip), and CI's tracked-secret grep and `.gitignore` name the same wider set of key and secret files.
- failure-log 2026-12-03, "a commit said each fix had a test": `ViewWiringTests`, the
  pins for fixes that live in a view's wiring.

## Gotchas / traps
- **`\b` in a Swift `Regex` is a Unicode word boundary** (UAX #29). `.` doesn't break a word, so
  `\bURLSession\b` misses `URLSession.shared`, `Foundation.URLSession` and `URLSession.self`. The scans
  compare scalars and use ASCII boundaries.
- **Swift accepts whitespace in a call:** `ReadRequest (host:`, `ReadRequest .init(host:`, and `.init(` with
  `host:` on the next line. Needles have no spaces and are matched with whitespace removed.
- **Swift accepts a backtick around any name**, a plain one included: `` Data(`contentsOf`: url) `` compiles
  with a warning (the package doesn't treat warnings as errors). Needles are matched with backticks removed.
- **An extension calls a method bare.** `extension URLSessionTransport { … send(r, limit: 1) }` has neither
  `.send` nor `extension Transport`, so the scan holds the name `send` itself.
- **A directive can follow code on its line** (`let a = 1; #if DEBUG`); its condition runs to the line's end.
- **Swift keeps a string literal of 15 bytes or fewer inside the instructions.** `strings` never shows
  `ABAPIT_DEMO`, `ABAPIT_SCREEN` or `ABAPIT_SNAPSHOT`. So the gate refuses the *read*: ProcessInfo's
  `environment` and `arguments` selectors, `getenv` and its kin, Swift's `CommandLine`. `DebugOnlyTests`
  holds the names in the source, and `"ABAPIT" + "_DEMO"` passes a name scan, so it holds the reads too.
- **Swift reads Darwin's `environ` through the overlay.** The import is `_$s6Darwin7environ…vg`, never
  `_environ`, so an anchored `^_environ$` never fires for Swift code. `sysctl` with `KERN_PROCARGS2` returns the
  process's own arguments and environment, through `_sysctl` alone.
- **`system`, `popen`, `fork`, `vfork` and the variadic `execl…` are unavailable in Swift** (a compile error),
  and `NSTask` is spelled `Process`. The source scan lists what compiles; the gate looks for `NSTask`, the class
  `Process` imports.
- **`FileManager.subpaths` doesn't descend into a symlinked folder**, and SwiftPM compiles through one. Git
  commits a link as a link (mode 120000). Xcode's synchronized App/ folder doesn't follow one.
- **`UserDefaults` reads launch arguments.** `-demoMode YES` sets the default `demoMode`, so
  `UserDefaults.standard.bool(forKey:)` and `@AppStorage` are debug switches too. Key-value coding
  (`value(forKey: "environment")`) reaches ProcessInfo's environment without its selector.
- **A lone CR ends a `//` comment for swiftc.** A lexer that ends it only at LF reads the code after it as a
  comment. `check_text.py` allows CR, so the lexer, its spot lines and the directive scan all end lines at CR.
- **Swift 6 lexes bare `/…/` regex literals.** `/\/*/` is a regex to swiftc and a block comment to a naive
  lexer, which then hid everything up to the next `*/`. The old line scan caught code the first lexer hid: a
  lexer that fails open is weaker than no lexer, so the scans refuse what it can't read.
- **A stripped binary has no symbol table.** `nm` finds nothing in an archive build. A linked stub still shows
  in `strings` as `_TtC11TestSupport9AppleStub` and as its `#filePath` (`…/Sources/TestSupport/…`).
- **`strings -a` reads every section, not the whole file.** The symbol table isn't in a section, so a free
  function linked from TestSupport shows only in `nm` (mutant FN). `strings -` reads every byte, but in every
  unstripped build it finds `TestSupport` and `AppleStub` in the debug map's object paths (the module is
  linked, compiled empty), so the gate uses `strings -a` and `nm` with the same needles.
- **Never `tool | grep -q` under `pipefail`.** `grep` exits at the first match and the writer dies of SIGPIPE
  once its output outgrows the pipe (64 KiB). The pipeline then fails, and `if` reads that as "no match".
  `nm` prints over 1 MB here: the old check never saw `MemoryStore` in any Release build, or the stub in
  mutant E. Capture the output, then search it. `GateScriptTests` refuses a pipe into `grep -q`, `-m`, `-l`,
  `-L`, `head` or `read` in any script under `pipefail`, read as bash reads it: a line ending in `|` or `\` goes
  on, `command`, `env` and `LC_ALL=C` run the next word, `/usr/bin/grep` is grep, and getopt_long takes
  `--quie` for `--quiet`. Each of those passed a line-at-a-time read, and two blinded the gate on mutant FN.
- **Vault's `MemoryStore` and `Vault.init(store: MemoryStore, …)` are debug code.** Public in every build, the
  store was picked unnamed: `Vault(store: .init(), now: …)` resolves to the only initializer that takes `now:`.
  Compiled out, that is a Release compile error, and the gate refuses its name. A package test needs a debug
  build (`swift test`, not `swift test -c release`).
- **A needle matches across whitespace, in a string too.** The words `open URL` in a button's title read as `openURL`
  and fail the fetch scan: word the title another way.
- **`xcodebuild` registers every app it builds with LaunchServices** (its `RegisterWithLaunchServices` step). A
  `.noindex` folder keeps Spotlight out, not LaunchServices. A mutant with an inbound door is made from a copy
  (`check_app_selftest.sh`: copy, change, sign, read), never built by Xcode, and never opened.

## Testing / verification status
- Offline: `scripts/test.sh` (all four suites). Gate changes are proven by building mutant Release apps from
  a scratch copy and running the gate on each (list them in the PR).
- Standing mutants: `scripts/check_app_mutants.sh <a Release app that passes>` and
  `scripts/check_graph_selftest.py`. To see one fail, run it on a scratch copy of the gate with a rule removed
  (`CHECK_APP_GATE=<that copy> scripts/check_app_mutants.sh <app>`).
- Not covered: a name assembled at run time beyond the lookups listed in `RouteTests.lookups`; a free
  function from TestSupport in a stripped (archive) build, which leaves no trace there. The source holds it
  (no Release code imports TestSupport, `PackageGraphTests`), and CI's unstripped Release build would show it.
  A request initializer taken unapplied through a generic type whose last argument isn't the request
  (`Box<ReadRequest, Int>.Inner.init`, then called without labels): `ReadRequest>.` and `].` catch the rest.
  A Foundation, AppKit or SwiftUI call that fetches or opens a URL and is on neither `RouteTests.fetches` nor `linkName`:
  the lists hold the routes found so far (failure-log 2026-11-18). `ShareLink` and `NSSharingService` hand a URL on
  and are not listed. `String(contentsOf:)` and `NSString(contentsOf:)` reached through an unapplied initializer
  given an explicit function type (`let f: (URL, String.Encoding) throws -> String = String.init`) are not caught:
  `String.init` is used legitimately (`.map(String.init)`) and a substring needle can't tell the two apart; the same
  goes for `NSString.init`. A markdown link built with no `](http` in the source (a scheme joined at run time) and
  a `Text` given a `LocalizedStringKey` through another name. `sed …q` and `awk … exit` after a
  pipe, which no script uses.
- On a new Xcode, re-run the environment-read mutants (an `ABAPIT_DEMO` read, a `getenv`, a `CommandLine`
  read, a `UserDefaults` read, `@AppStorage`). The check reads ObjC selector names and C imports, which a
  Foundation rewrite could move.

## Deferred: CodeQL for Swift
`.github/workflows/codeql.yml` analyses `actions` and `python` only: CodeQL's Swift extractor stops at Swift 6.3
and the app builds with 6.4 (checked 2026-12-05; SECURITY.md says so). At each Dependabot PR for
`github/codeql-action`, read https://codeql.github.com/docs/codeql-overview/supported-languages-and-frameworks/ .
When the Swift row includes 6.4: add `swift` to the workflow's matrix on a macOS runner (CodeQL's Swift analysis
needs macOS), ask the operator to add `Analyze (swift)` to the required checks of the `main: PR gate` ruleset, and
take the bullet out of SECURITY.md.

## To do common tasks here
- **A new guarded API:** add the needle to its `RouteTests` list and its spellings to `ScannerTests`. Then
  check the scan fails with one use added in the package and one in `App/`.
- **A new debug switch:** name it `ABAPIT_…` and read it under `#if DEBUG`. Both gates hold it with no edit.
- **A Release use of `ProcessInfo` or `UserDefaults`** (a preference, the OS version): a reviewed change to
  `DebugOnlyTests.processReads` and to the gate's selector list, with the mutant that shows what it lets in.
- **A second transport user** (Mosyle's client, Phase 7): a reviewed change to
  `RouteTests.onlyTheClientBuildsTheTransportAndOnlyHTTPClientSends`.
- **A gate change:** build each mutant it should refuse, from a scratch copy, and run the gate on each.
  Add one mutant per new rule to `scripts/check_app_mutants.sh` (or `scripts/check_graph_selftest.py`) in
  the same PR, with the reason the gate must print, and raise the count on its last line.
- **A new Info.plist key:** add it to `want` in `scripts/check_app.sh` and its reason to the PR. An inbound door (a URL
  scheme, a document type, a Service) is a design change: stop for the operator.
- **A Release use of `NSWorkspace` or `openURL`** (opening an activity's `downloadUrl` in the browser, by design): a
  reviewed change that excuses the one file by name in `RouteTests` and takes `NSWorkspace` out of the gate's import
  list, with an https-only check and its test in the same PR.
- **What the ten fuzz targets are** (index: target): 0 pasted serials, 1 JSON text, 2 a JSON:API document and an error body,
  3 a Mosyle envelope and its adapters, 4 dates and timestamps, 5 the CSV writer, 6 a webhook address's mask and the
  profile scans, 7 `ProfileURLs.masking` (a canary placed as a URL's password and as a `password` query value must not
  survive; masking twice is not idempotent, so that is not checked), 8 `CSV.text` (a canary under every key
  `ExportPolicy.isSensitive` flags, as an object, as JSON text in a cell and in a list, must not reach the text; the seed
  holds such keys, since the fuzzer alone does not find them quickly), 9 `AuditEvent` and the webhook views (no crash).
  CI runs two fuzz commands: the first on inputs up to 4096 bytes, the second with `-len_control=0 -max_len=65536
  -timeout=10`, so long inputs are tried (the first never passed 366 bytes). Together they take about 4 minutes of the
  job's 20.
- **A new parser of pasted or API text in a pure module:** append its function to `targets` in `Fuzz/AbapitFuzz.swift` (never insert: an index is a seed's first byte), add a seed in `Fuzz/corpus/` whose first byte is that index, and see CI's fuzz job go red on a deliberate `fatalError()` in it. A crash the job finds is a finding (`post-failure`), never a property to loosen. Not fuzzed: `ProfileText.init`, whose property-list reader is Foundation's and differs on Linux.

## The fuzz container pin

- .github/workflows/ci.yml pins the fuzz job's image as swift:6.4@sha256:<digest>. Nothing updates the digest:
  Dependabot's github-actions ecosystem reads uses: lines only, never a job's container image.
- Refresh it whenever a Dependabot PR for .github is merged, and when CI's Xcode moves to a new Swift 6.4.x.
  Read the tag's current digest (no Docker needed):
  curl -fsS https://hub.docker.com/v2/repositories/library/swift/tags/6.4 | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["digest"])'
- Put that value after swift:6.4@ in a PR that changes nothing else. The PR's own fuzz (libFuzzer) job is the proof.
  Never drop the digest or change the tag in that PR.
