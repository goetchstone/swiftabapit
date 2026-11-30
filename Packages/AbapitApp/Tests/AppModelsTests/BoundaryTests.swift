import AppleModels
import Foundation
import JSONAPI
import Testing
import TestSupport

/// The screen models sit outside AbapitKit, in their own package, so the compiler refuses every `package`
/// declaration (a secret's bytes, the Vault's reads and signatures, the read and credential builders, the HTTP
/// client): they see what the app sees. In AbapitKit a source scan held that line, and the review found it missed a
/// read through implicit `self` (Phase 1b review, models verifier round 4); `scripts/check_graph.py` now holds this
/// package to AbapitKit's products and refuses `unsafeFlags`, which could name AbapitKit's package and reopen it.
/// What access control can't stop is left here: reflection reads stored properties whatever their access, and
/// reinterpreting memory forges values the type system guards.
@Suite("Screen-model boundary")
struct BoundaryTests {
    static let directory = "Packages/AbapitApp/Sources/AppModels"

    static let reflection = ["Mirror", "dump", "reflecting", "customMirror", "unsafeBitCast", "unsafeDowncast", "withMemoryRebound",
                             "assumingMemoryBound", "bindMemory", "withUnsafeBytes", "unsafeAddress", "Unmanaged"]

    @Test func theScanSeesTheModels() throws {
        let files = try SourceScan.swiftFiles(in: Self.directory).map(\.path)
        #expect(Set(files).isSuperset(of: ["OrgsModel.swift", "DevicesModel.swift", "DeviceDetailModel.swift"].map { "\(Self.directory)/\($0)" }))
    }

    @Test func theScreenModelsUseNoReflectionOrRawMemory() throws {
        #expect(try SourceScan.files(in: Self.directory, naming: Self.reflection).isEmpty)
    }

    /// `@testable` would compile in Debug and reopen `internal` declarations; Release refuses it, but a Debug build
    /// is what the operator runs from Xcode.
    @Test func theScreenModelsImportNothingTestably() throws {
        #expect(try SourceScan.files(in: Self.directory, matching: ["@testable", "@_spi", "@_implementationOnly"]).isEmpty)
    }

    /// Raw memory reads a key's or a secret's stored bytes whatever their access: `withUnsafePointer(to: key)` and
    /// `UnsafeRawPointer.load(as:)` returned both, with every check green (integration review H1).
    static let rawMemory = ["Unsafe", "unsafe", "Unmanaged", "MemoryLayout"]

    @Test func theScreenModelsTouchNoRawMemory() throws {
        #expect(try SourceScan.files(in: Self.directory, matching: Self.rawMemory).isEmpty)
        #expect(SourceScan.mentions(SourceScan.File(path: "x.swift", text: "withUnsafePointer(to: key) { UnsafeRawPointer($0).load(as: Data.self) }"),
                                    Self.rawMemory))
    }

    /// What the screen models may import: Foundation, Observation and their ten AbapitKit products (Mosyle, MosyleModels and
    /// JSONAPI joined with the Mosyle screens, Phase 7; History with the snapshot collector, Phase 3; Assist with the Ask, S9.7).
    /// `import Network` and `import SQLite3` passed every check once the module's list was dropped with the move (integration
    /// review M3). FoundationModels isn't here: the Ask reaches the model through Assist's `Picker.Asking`.
    @Test func theScreenModelsImportOnlyTheirModules() throws {
        let allowed: Set = ["Foundation", "Observation", "AppleBusiness", "AppleModels", "Orgs", "Vault", "Reports", "Mosyle", "MosyleModels", "JSONAPI",
                            "History", "Assist"]
        for file in try SourceScan.swiftFiles(in: Self.directory) {
            let extra = Set(SourceScan.imports(of: file)).subtracting(allowed)
            #expect(extra.isEmpty, "\(file.path) imports \(extra.sorted())")
        }
    }

    /// The scan finds a use in each spelling it is there to catch.
    @Test func theScanFindsAUse() {
        for code in ["let m = Mirror(reflecting: key)", "dump(key)", "_ = String(reflecting: key)", "_ = unsafeBitCast(x, to: Int.self)"] {
            #expect(SourceScan.names(SourceScan.File(path: "x.swift", text: code), Self.reflection), "\(code)")
        }
        #expect(!SourceScan.names(SourceScan.File(path: "x.swift", text: "// Mirror(reflecting: key)\nlet dumped = 1"), Self.reflection))
    }

    /// A custom setting's profile as Apple sent it, and what holds it, are `package` (Phase 2a review M2), so the compiler
    /// refuses them here and in the app; the app side shows a profile only through `profileText`, masked. This keeps
    /// the names out of both should one be made reachable again.
    static let rawProfile = ["configurationProfile", "received", "withholding", "withholdingProfile"]

    @Test func theAppSideNeverNamesTheRawProfile() throws {
        #expect(try SourceScan.swiftFiles(in: "App").count >= 5, "the scan sees the app")
        for directory in [Self.directory, "App"] {
            #expect(try SourceScan.files(in: directory, naming: Self.rawProfile).isEmpty, "\(directory)")
        }
        #expect(SourceScan.names(SourceScan.File(path: "x.swift", text: "let raw = configuration.customSettings?.configurationProfile"), Self.rawProfile))
        #expect(!SourceScan.names(SourceScan.File(path: "x.swift", text: "// configurationProfile\nlet shown = settings.profileText"), Self.rawProfile))
    }

    /// The compiler's half of the line above: every declaration in AppleModels of what holds the profile as Apple sent it
    /// (`Configuration.received`, `CustomSettingsValues.received` and `.configurationProfile`) is `package` and only that,
    /// so naming one here or in the app is a compile error. Widened to `public`, or moved into a `public extension`, each
    /// left every test green with only the name scan behind it (verifier round 1).
    @Test func whatHoldsTheRawProfileStaysPackage() throws {
        let declaration = try Regex(#"^\s*(.*?)\b(?:let|var)\s+(received|configurationProfile)\b"#)
        func declarations(_ code: String) -> [String] {
            code.split(separator: "\n").compactMap { line in
                (try? declaration.firstMatch(in: String(line))).flatMap { $0 }.map { match in
                    let modifiers = match.output[1].substring.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                    return "\(modifiers) \(match.output[2].substring ?? "")"
                }
            }
        }
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources/AppleModels")
        #expect(files.contains { $0.path.hasSuffix("/AppleModels/Content.swift") })
        let found = files.flatMap { declarations(SourceScan.code($0.text, strings: false)) }
        #expect(found == ["package received", "package received", "package configurationProfile"], "\(found)")
        // The scan reads what a widening would write, and not a comment.
        #expect(declarations("    public let received: Resource\n    var configurationProfile: String? { nil }") == ["public received", " configurationProfile"])
        #expect(declarations(SourceScan.code("/// package let received\n", strings: false)).isEmpty)
    }

    /// Invariant 3's first home, held as the raw profile is above: in the Vault module every `let`, `var` and `func` named
    /// for reading a secret (`bytes`, `key`, `secret`, `optionalSecret`, `sign`, `read`, `refresh`), with its modifiers.
    /// What hands out bytes or a signature is `package` and only that, so the app and the screen models can hold a
    /// `Secret`, an `ImportedKey`, a `Vault` and a store, and read or sign with none. `Secret.bytes` made `public`, and
    /// then `Vault.secret`, `optionalSecret` and `sign`, each left every test green (a review; RULE-FEEDBACK
    /// 2026-10-30, "The compiler holds it"). A line with no modifier or with `if` is a local, or a requirement of the
    /// `package` protocol `SecretStore`. A line that must change is changed here, where review sees it.
    static let secretReaders = [
        "KeyImport.swift: package key",
        "KeyImport.swift: public static read",
        "KeyImport.swift: if key",
        "KeychainStore.swift: package read",
        "KeychainStore.swift:  read",
        "KeychainStore.swift: package sign",
        "KeychainStore.swift:  key",
        "KeychainStore.swift:  read",
        "Secret.swift: package bytes",
        "SecretStore.swift:  read",
        "SecretStore.swift:  sign",
        "SecretStore.swift: package read",
        "SecretStore.swift: package sign",
        "Vault.swift: package secret",
        "Vault.swift: package optionalSecret",
        "Vault.swift: package sign",
        "Vault.swift: if secret",
        "Vault.swift: package refresh",
    ]

    @Test func whatReadsASecretStaysPackage() throws {
        let declaration = try Regex(#"^\s*(.*?)\b(?:let|var|func)\s+(bytes|key|secret|optionalSecret|sign|read|refresh)\b"#)
        func declarations(_ code: String) -> [String] {
            code.split(separator: "\n").compactMap { line in
                (try? declaration.firstMatch(in: String(line))).flatMap { $0 }.map { match in
                    let modifiers = match.output[1].substring.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                    return "\(modifiers) \(match.output[2].substring ?? "")"
                }
            }
        }
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources/Vault")
        #expect(files.contains { $0.path.hasSuffix("/Vault/Secret.swift") } && files.contains { $0.path.hasSuffix("/Vault/Vault.swift") })
        let found = files.flatMap { file in
            declarations(SourceScan.code(file.text, strings: false)).map { "\(file.path.split(separator: "/").last ?? ""): \($0)" }
        }
        #expect(found == Self.secretReaders, "\(found.joined(separator: "\n"))")
        // The scan reads what a widening would write, and not a comment.
        #expect(declarations("    public let bytes: Data\n    func sign(_ message: Data) {}") == ["public bytes", " sign"])
        #expect(declarations(SourceScan.code("/// package let bytes: Data\n", strings: false)).isEmpty)
    }

    /// Invariant 11's compiler half for CSV: only Reports makes an export's columns, because the initializer of
    /// `ExportPolicy.Columns` has no access modifier (internal), and Reports makes each list from a literal. Made `public`,
    /// a screen could export every key Apple sent (`Columns(Array(item.attributes.keys))`, the Phase 1b review's M2)
    /// with every test green (a review; RULE-FEEDBACK 2026-10-30 names `Columns.init`).
    @Test func whatMakesExportColumnsStaysInternal() throws {
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        #expect(files.contains { $0.path.hasSuffix("/Reports/CSV.swift") })
        func initializers(_ file: SourceScan.File) -> [String] {
            SourceScan.code(file.text, strings: false).split(separator: "\n")
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .filter { $0.contains("init(_ names: [String])") }
        }
        #expect(files.flatMap(initializers) == ["init(_ names: [String]) { self.names = names }"])
        // Every line that makes one is a constant in Reports, from a literal list.
        let made = files.flatMap { Self.lines(of: $0, naming: ["Columns"]) }.filter { $0.contains("Columns(") || $0.contains("Columns.init") || $0.contains(".init(") }
        #expect(made.count >= 15, "the scan sees the lists")
        let literal = try Regex(#"^Packages/AbapitKit/Sources/Reports/[A-Za-z]+\.swift: public static let [A-Za-z]+ = Columns\(\[.*$"#)
        for line in made {
            #expect((try? literal.wholeMatch(in: line)) != nil, "\(line)")
        }
        // The scan reads what a widening would write.
        #expect(initializers(SourceScan.File(path: "x.swift", text: "        public init(_ names: [String]) { self.names = names }")) == ["public init(_ names: [String]) { self.names = names }"])
        #expect(initializers(SourceScan.File(path: "x.swift", text: "// init(_ names: [String])")).isEmpty)
    }

    /// Every line of code in AbapitKit that names the profile as Apple sent it (`received`, `configurationProfile`), as it
    /// reads with its blanks collapsed: the modifiers above hold the three declarations, and this holds what reads them,
    /// so a public accessor of another name (`public var rawText: String? { configurationProfile }`, `public extension
    /// Configuration { var sent: Resource { received } }`), in any AbapitKit module, fails here (verifier round 2: each
    /// left every test green). A line that must read the profile (Phase 5's writer) is added here, where review sees it.
    static let rawReaders = [
        "Packages/AbapitKit/Sources/AppleModels/Content.swift: package let received: Resource",
        "Packages/AbapitKit/Sources/AppleModels/Content.swift: received = resource",
        #"Packages/AbapitKit/Sources/AppleModels/Content.swift: public var customSettings: CustomSettingsValues? { received.attributes["customSettingsValues"]?.object.map(CustomSettingsValues.init) }"#,
        #"Packages/AbapitKit/Sources/AppleModels/Content.swift: switch received.attributes["customSettingsValues"] {"#,
        "Packages/AbapitKit/Sources/AppleModels/Content.swift: package let received: JSONObject",
        "Packages/AbapitKit/Sources/AppleModels/Content.swift: received = object",
        #"Packages/AbapitKit/Sources/AppleModels/Content.swift: package var configurationProfile: String? { received.string("configurationProfile") }"#,
        #"Packages/AbapitKit/Sources/AppleModels/Content.swift: public var filename: String? { received.string("filename") }"#,
        "Packages/AbapitKit/Sources/AppleModels/Content.swift: public var profileText: ProfileText? { configurationProfile.map(ProfileText.init) }",
    ]

    /// The lines of `file`'s code that name any of `names` whole, comments and string literals not counting, each with its
    /// literals as written and its blanks collapsed.
    static func lines(of file: SourceScan.File, naming names: [String]) -> [String] {
        let code = SourceScan.code(file.text, strings: false).split(separator: "\n", omittingEmptySubsequences: false)
        let shown = SourceScan.code(file.text, strings: true).split(separator: "\n", omittingEmptySubsequences: false)
        return zip(code, shown).compactMap { code, shown in
            guard SourceScan.names(SourceScan.File(path: file.path, text: String(code)), names) else { return nil }
            return "\(file.path): " + shown.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    /// A webhook's and a delivery's resource as Apple sent it (`asSent`, Business 2.8: the URL whole, the receiver's body, a
    /// secret should Apple ever send one) is held as the raw profile is: each declaration `package` and only that, read by
    /// the listed lines alone, and named nowhere on the app side; every public value is the withheld copy (invariant 11).
    @Test func whatAppleSentOfAWebhookStaysPackage() throws {
        for directory in [Self.directory, "App"] {
            #expect(try SourceScan.files(in: directory, naming: ["asSent"]).isEmpty, "\(directory)")
        }
        let declaration = try Regex(#"^\s*(.*?)\b(?:let|var)\s+asSent\b"#)
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        let modifiers = files.flatMap { file in
            SourceScan.code(file.text, strings: false).split(separator: "\n").compactMap { line in
                (try? declaration.firstMatch(in: String(line))).flatMap { $0 }.map { ($0.output[1].substring ?? "").trimmingCharacters(in: .whitespaces) }
            }
        }
        #expect(modifiers == ["package", "package"], "\(modifiers)")
        #expect(files.flatMap { Self.lines(of: $0, naming: ["asSent"]) } == [
            "Packages/AbapitKit/Sources/AppleModels/Webhooks.swift: package let asSent: Resource",
            "Packages/AbapitKit/Sources/AppleModels/Webhooks.swift: asSent = resource",
            "Packages/AbapitKit/Sources/AppleModels/Webhooks.swift: package let asSent: Resource",
            "Packages/AbapitKit/Sources/AppleModels/Webhooks.swift: asSent = resource",
        ])
        // The scan reads what a widening would write, and not a comment.
        #expect(SourceScan.names(SourceScan.File(path: "x.swift", text: "let url = webhook.asSent.attributes"), ["asSent"]))
        #expect(!SourceScan.names(SourceScan.File(path: "x.swift", text: "// asSent\nlet shown = webhook.destination"), ["asSent"]))
    }

    /// What the app can read of a delivery through AbapitKit's public API holds no token, signature or header: its
    /// `errorMessage` quoting the URL, its description, its attributes, an attribute this version doesn't read (the
    /// contract-2.8 review's M1: only `request` and `response` were withheld, the rest handed out as Apple sent it).
    @Test func aDeliveryHandsTheAppNoTokenOrHeader() {
        let delivery = WebhookDelivery(resource: Resource(type: "webhookDeliveries", id: "D1", attributes: [
            "errorMessage": .string("POST https://hooks.example.com/T0/CANARYTOKEN?sig=CANARYSIG failed"),
            "requestHeaders": .object(["x-apple-signature": .string("CANARYSIG")]),
            "request": .object(["url": .string("https://hooks.example.com/T0/CANARYTOKEN")]),
        ]))
        var dumped = ""
        dump(delivery, to: &dumped)
        for text in [delivery.errorMessage ?? "", "\(delivery)", String(reflecting: delivery), JSONValue.object(delivery.attributes).jsonText,
                     delivery.request?.destination ?? "", dumped, "\(Mirror(reflecting: delivery).children.map(\.value))"] {
            #expect(!text.contains("CANARY"), "\(text)")
        }
        #expect(delivery.errorMessage?.hasPrefix("POST https://hooks.example.com/… (tag ") == true && delivery.errorMessage?.hasSuffix(") failed") == true)
        #expect(delivery.unreadAttributes == ["requestHeaders"])
    }

    @Test func onlyTheListedLinesReadTheRawProfile() throws {
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        #expect(files.count >= 50 && files.contains { $0.path.hasSuffix("/AppleBusiness/AppleClient.swift") }, "the scan sees AbapitKit")
        let found = files.flatMap { Self.lines(of: $0, naming: ["received", "configurationProfile"]) }
        #expect(found == Self.rawReaders, "\(found.joined(separator: "\n"))")
        // It reads the accessors the verifier added, and not a comment or a string naming either.
        let mutants = SourceScan.File(path: "x.swift", text: """
            public extension Configuration { var sent: Resource { received } }
                public var rawText: String? {
                    `configurationProfile`
                }
            // received
            let key = "configurationProfile"
            """)
        #expect(Self.lines(of: mutants, naming: ["received", "configurationProfile"])
                == ["x.swift: public extension Configuration { var sent: Resource { received } }", "x.swift: `configurationProfile`"])
    }
}
