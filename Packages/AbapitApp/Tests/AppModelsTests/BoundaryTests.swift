import AppleModels
import Foundation
import JSONAPI
import Testing
import TestSupport
import Vault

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
    /// for reading a secret (`bytes`, `key`, `secret`, `optionalSecret`, `sign`, `read`, `refresh`), with its modifiers,
    /// read across blanks and line breaks (`SourceScan.declarations`). What hands out bytes or a signature is `package`
    /// and only that, so the app and the screen models can hold a `Secret`, an `ImportedKey`, a `Vault` and a store, and
    /// read or sign with none. `Secret.bytes` made `public`, and then `Vault.secret`, `optionalSecret` and `sign`, each left
    /// every test green (a review; RULE-FEEDBACK 2026-10-30, "The compiler holds it").
    ///
    /// A declaration with no modifier is not listed: it is internal to AbapitKit, a local (`var read = query`), or a
    /// requirement of a protocol, and the app sees none of them. What would make one visible is held by the lists below
    /// instead: every protocol and every extension in the module (a `public extension Vault { func sign }` gives its members
    /// the extension's access, with no modifier on their own line, and a `public protocol` its requirements), every extension
    /// of a type that holds or hands out a secret anywhere in AbapitKit, and no `typealias` naming one of them. A line that
    /// must change is changed here, where review sees it.
    ///
    /// What this is: a source scan. It catches a modifier widened by accident and the evasions a review found (blanks, a
    /// line break, another modifier, an extension, an alias, a wrapper of another name). It does not stop an author who
    /// means to get around it, and review is the second line. Outside it: a `Mirror` or an unsafe cast that reads a stored
    /// value; a generic declaration that reaches a secret through a type parameter or a protocol, with none of the names
    /// above on its line; and `Vault.signForSpike` (a `#if DEBUG` extension, the spike org's throwaway key only), which the
    /// extension list names but does not hold.
    static let secretReaders = [
        "KeyImport.swift: package let key",
        "KeyImport.swift: public static func read",
        "KeychainStore.swift: package func read",
        "KeychainStore.swift: package func sign",
        "Secret.swift: package let bytes",
        "SecretStore.swift: package func read",
        "SecretStore.swift: package func sign",
        "Vault.swift: package func secret",
        "Vault.swift: package func optionalSecret",
        "Vault.swift: package func sign",
        "Vault.swift: @discardableResult package func refresh",
    ]

    /// Every `typealias` in `files` whose right side names one of `names` (`typealias Credential = Secret`,
    /// `typealias Cols = ExportPolicy.Columns`), as `File.swift: typealias X = ...`. An alias lets an extension or a
    /// conformance reach the type under a name no list above searches for.
    static func typealiases(in files: [SourceScan.File], naming names: [String]) throws -> [String] {
        let alias = try Regex(#"typealias\s+\w+(?:<[^>]*>)?\s*=\s*([^\n;{}]*)"#)
        return files.flatMap { file -> [String] in
            let code = SourceScan.code(file.text, strings: false)
            return code.matches(of: alias).compactMap { match in
                let right = String(match.output[1].substring ?? "")
                guard right.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).contains(where: { names.contains(String($0)) }) else { return nil }
                return "\(Self.fileName(file.path)): " + String(code[match.range]).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
        }
    }

    static func fileName(_ path: String) -> String { String(path.split(separator: "/").last ?? "") }

    @Test func whatReadsASecretStaysPackage() throws {
        let names = ["bytes", "key", "secret", "optionalSecret", "sign", "read", "refresh"]
        let vault = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources/Vault")
        #expect(vault.contains { $0.path.hasSuffix("/Vault/Secret.swift") } && vault.contains { $0.path.hasSuffix("/Vault/Vault.swift") })
        func readers(_ files: [SourceScan.File]) throws -> [String] {
            try files.flatMap { file in
                try SourceScan.declarations(in: file, keywords: ["let", "var", "func"], named: names)
                    .filter { declaration in !["func ", "let ", "var "].contains { declaration.hasPrefix($0) } }
                    .map { "\(Self.fileName(file.path)): \($0)" }
            }
        }
        let found = try readers(vault)
        #expect(found == Self.secretReaders, "\(found.joined(separator: "\n"))")
        // Every protocol and extension of the module, and every extension of what holds a secret anywhere in AbapitKit.
        let sources = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        func listed(_ files: [SourceScan.File], _ keywords: [String], _ names: [String]? = nil) throws -> [String] {
            try files.flatMap { file in try SourceScan.declarations(in: file, keywords: keywords, named: names).map { "\(Self.fileName(file.path)): \($0)" } }
        }
        #expect(try listed(vault, ["protocol"]) == ["SecretStore.swift: package protocol SecretStore"])
        #expect(try listed(vault, ["extension"]) == ["Vault.swift: extension Vault", "VaultError.swift: extension VaultItem.Kind"])
        let holders = ["Secret", "ImportedKey", "Vault", "KeychainStore", "KeyImport", "SecretStore"]
        #expect(try listed(sources, ["extension"], holders) == ["Vault.swift: extension Vault"])
        // No alias names any of them: `typealias Credential = Secret` then `extension Credential` is an extension the list above can't see.
        #expect(try Self.typealiases(in: sources, naming: holders).isEmpty)
        let aliased = SourceScan.File(path: "x.swift", text: "typealias Credential = Secret\ntypealias Pair<T> = (T, Vault)\ntypealias Plain = Int\n// typealias C = Secret\n")
        #expect(try Self.typealiases(in: [aliased], naming: holders) == ["x.swift: typealias Credential = Secret", "x.swift: typealias Pair<T> = (T, Vault)"])
        // The scan reads what a widening would write: a second blank, a line break, a public extension; not a comment.
        let mutants = SourceScan.File(path: "x.swift", text: "public  let bytes: Data\npublic\n  func sign() {}\npublic extension Secret { var text: String { \"\" } }\n// public func read\nlet local = 1\n")
        #expect(try readers([mutants]) == ["x.swift: public let bytes", "x.swift: public func sign"])
        #expect(try listed([mutants], ["extension"], holders) == ["x.swift: public extension Secret"])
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

    /// What `ExportPolicy.Columns` is, to the character: `Columns` is declared once in AbapitKit, `public`, `Sendable` and
    /// nothing else, with one stored `names` and the internal initializer, and nothing extends it. A `Decodable` or
    /// `ExpressibleByArrayLiteral` conformance, a `public extension ExportPolicy.Columns { static func of(_:) }`, or a
    /// `public init` makes a list from any names, and the first three left every other test green. (Reports makes each
    /// list from a literal; `whatMakesExportColumnsStaysInternal` holds that.) No `typealias` names it.
    ///
    /// The limit: the initializer is internal to AbapitKit, not `fileprivate`, because the column lists sit in ten files of
    /// `Reports` (about 400 lines), and moving them is not a contained change. A call of `.init(names)` on a line that does
    /// not name `Columns` (a type in Reports whose own initializer builds one, `columns = .init(names)`) is not seen; the
    /// scan holds that Reports names no `Decodable`, `Codable` or literal conformance, the usual route to one, and review
    /// holds the rest. This is a source scan: it catches accidental widening and the known evasions, not a determined author.
    @Test func exportColumnsHaveOnlyTheirOneInternalMaker() throws {
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        func collapsed(_ file: SourceScan.File) -> String { SourceScan.code(file.text, strings: false).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let declared = try files.flatMap { file in try SourceScan.declarations(in: file, keywords: ["struct", "class", "enum", "actor", "typealias"], named: ["Columns"]).map { "\(Self.fileName(file.path)): \($0)" } }
        #expect(declared == ["CSV.swift: public struct Columns"], "\(declared)")
        let extended = try files.flatMap { file in try SourceScan.declarations(in: file, keywords: ["extension"], named: [#"(?:ExportPolicy\.)?Columns"#]).map { "\(Self.fileName(file.path)): \($0)" } }
        #expect(extended.isEmpty, "\(extended)")
        // No alias names it (`typealias ZZColumns = ExportPolicy.Columns` then `extension ZZColumns: Decodable {}`).
        #expect(try Self.typealiases(in: files, naming: ["Columns"]).isEmpty)
        #expect(try Self.typealiases(in: [SourceScan.File(path: "x.swift", text: "typealias ZZColumns = ExportPolicy.Columns\n")], naming: ["Columns"]) == ["x.swift: typealias ZZColumns = ExportPolicy.Columns"])
        // A type in Reports that is built from decoded or literal input could call `.init(names)` on a line that doesn't name
        // `Columns`; the usual ways to get such a call are named nowhere in Reports.
        let reports = files.filter { $0.path.contains("/Sources/Reports/") }
        #expect(!reports.isEmpty)
        #expect(try SourceScan.files(in: "Packages/AbapitKit/Sources/Reports", naming: ["Decodable", "Codable", "ExpressibleByArrayLiteral", "ExpressibleByStringLiteral"]).isEmpty)
        let csv = try #require(files.first { $0.path.hasSuffix("/Reports/CSV.swift") })
        let body = try Regex(#"public struct Columns[^{]*\{(?: [^{}]*|\{[^{}]*\})* \}"#)
        let found = collapsed(csv).matches(of: body).map { String(collapsed(csv)[$0.range]) }
        #expect(found == ["public struct Columns: Sendable { public let names: [String] init(_ names: [String]) { self.names = names } }"], "\(found)")
        // The scan reads a conformance, a second maker and an extension; not a comment.
        let mutant = SourceScan.File(path: "x.swift", text: "public struct Columns: Sendable, Decodable {\n public let names: [String]\n init(_ names: [String]) {}\n}\npublic extension ExportPolicy.Columns { static func of(_ n: [String]) -> Self { .init(n) } }\n// extension Columns\n")
        #expect(try SourceScan.declarations(in: mutant, keywords: ["extension"], named: [#"(?:ExportPolicy\.)?Columns"#]) == ["public extension ExportPolicy.Columns"])
        #expect(collapsed(mutant).matches(of: body).count == 1 && collapsed(mutant).matches(of: body).map { String(collapsed(mutant)[$0.range]) } != found)
    }

    /// A `Secret` is credential bytes that never print, encode or compare as text (invariant 3): it is not `Encodable`,
    /// `Decodable`, `Hashable`, `RawRepresentable` or built from a literal, and nothing it prints, dumps or reflects holds its
    /// bytes. A conformance added in an extension fails `whatReadsASecretStaysPackage`'s extension list too; this holds
    /// it where the extension is spelled some other way.
    @Test func aSecretHasNoWayToPrintOrEncodeItsBytes() {
        // Generic, so the compiler doesn't fold a cast it can see always fails.
        func conformances<T>(_ type: T.Type) -> [String] {
            var found: [String] = []
            if type is any Encodable.Type { found.append("Encodable") }
            if type is any Decodable.Type { found.append("Decodable") }
            if type is any Hashable.Type { found.append("Hashable") }
            if type is any RawRepresentable.Type { found.append("RawRepresentable") }
            if type is any ExpressibleByStringLiteral.Type { found.append("ExpressibleByStringLiteral") }
            if type is any Sequence.Type { found.append("Sequence") }
            return found
        }
        // The check can say yes.
        #expect(conformances(String.self) == ["Encodable", "Decodable", "Hashable", "ExpressibleByStringLiteral", "Sequence"])
        #expect(conformances(Secret.self).isEmpty, "\(conformances(Secret.self))")
        let secret = Secret("CANARYSECRET")
        var dumped = ""
        dump(secret, to: &dumped)
        for text in ["\(secret)", String(reflecting: secret), dumped, "\(Mirror(reflecting: secret).children.map(\.value))", secret.description, secret.debugDescription] {
            #expect(!text.contains("CANARY"), "\(text)")
        }
    }

    /// The lines of `file`'s code where any of `patterns` matches, each once and in order, with its literals as written and
    /// its blanks collapsed, as `lines(of:naming:)` gives them. A match is read over the whole file, so a break inside it
    /// (`headers\n(for:`) doesn't hide it; its line is the one it starts on. A match whose text is in `skipping` doesn't
    /// count. (No `\b` in these patterns: Unicode word boundaries don't split `authorizer.headers` or `bytes.count`.)
    static func lines(of file: SourceScan.File, matching patterns: [Regex<AnyRegexOutput>], skipping: Set<String> = []) -> [String] {
        let code = SourceScan.code(file.text, strings: false)
        let shown = SourceScan.code(file.text, strings: true).split(separator: "\n", omittingEmptySubsequences: false)
        let found = patterns.flatMap { code.matches(of: $0) }.filter { !skipping.contains(String(code[$0.range])) }
        return Set(found.map { code[..<$0.range.lowerBound].count { $0 == "\n" } }).sorted().map {
            "\(file.path): " + shown[$0].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    /// Who calls what hands out a credential, and what else mentions it. `Authorizer.headers(for:)` and
    /// `invalidate(rejected:)` are `package` (`DebugOnlyTests.noCredentialHeaderIsHandedOutsideThePackage` holds each
    /// declaration), and this holds every line in AbapitKit that declares or calls either, so a wrapper of another name
    /// (`public func authorization(for host:) async throws -> String { try await headers(for: host)["Authorization"]! }`,
    /// in a `public extension TokenBroker`) is a new line here and fails. A line that must call one is added here, where
    /// review sees it.
    static let credentialHeaderCalls: [String] = [
        "Packages/AbapitKit/Sources/AppleBusiness/TokenBroker.swift: package func headers(for host: APIHost) async throws -> [String: String] {",
        "Packages/AbapitKit/Sources/AppleBusiness/TokenBroker.swift: package func invalidate(rejected: [String: String]) {",
        "Packages/AbapitKit/Sources/HTTPCore/HTTPClient.swift: func headers(for host: APIHost) async throws -> [String: String]",
        "Packages/AbapitKit/Sources/HTTPCore/HTTPClient.swift: func invalidate(rejected: [String: String]) async",
        "Packages/AbapitKit/Sources/HTTPCore/HTTPClient.swift: let credentials = try await authorizer.headers(for: host)",
        "Packages/AbapitKit/Sources/HTTPCore/HTTPClient.swift: await authorizer.invalidate(rejected: credentials)",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: fileprivate func headers(for host: APIHost) async throws -> [String: String] {",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: fileprivate func invalidate(rejected: [String: String]) {",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: func headers(for host: APIHost) async throws -> [String: String] {",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: sent = try await session.headers(for: host)",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: func invalidate(rejected: [String: String]) async {",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: await session.invalidate(rejected: rejected)",
        "Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: await session.invalidate(rejected: sent)",
    ]

    @Test func onlyTheListedLinesCallACredentialHeader() throws {
        let call = try Regex(#"(?:headers\s*\(\s*for|invalidate\s*\(\s*rejected)(?!\w)"#)
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        #expect(files.contains { $0.path.hasSuffix("/HTTPCore/HTTPClient.swift") } && files.contains { $0.path.hasSuffix("/AppleBusiness/TokenBroker.swift") }, "the scan sees AbapitKit")
        let found = files.flatMap { Self.lines(of: $0, matching: [call]) }
        #expect(found == Self.credentialHeaderCalls, "\(found.joined(separator: "\n"))")
        // It reads a wrapper and a call split across lines, and not a comment or a string.
        let mutants = SourceScan.File(path: "x.swift", text: "public func authorization(for h: H) async throws { try await headers\n(for: h) }\n// headers(for: h)\nlet s = \"invalidate(rejected: x)\"\n")
        #expect(Self.lines(of: mutants, matching: [call]) == ["x.swift: public func authorization(for h: H) async throws { try await headers"])
    }

    /// Every line of AbapitKit that reads a stored value as `.bytes` (a call such as `Instant.bytes(x)` is not one), and
    /// every line of `Secret.swift` that names `bytes`: `Secret.bytes` is `package`, and this holds who reads it, so
    /// `extension Secret { public var text: String { String(decoding: bytes, as: UTF8.self) } }` or a `public func` that
    /// returns `secret.bytes` is a new line here and fails. (The first fails the extension list in
    /// `whatReadsASecretStaysPackage` as well.) A line that must read one is added here, where review sees it. A source
    /// scan, as that test says: not a determined author. `Instant.bytes` (a function, not a read) is skipped in
    /// `Coverage.swift` and `FleetAge.swift` only.
    static let secretByteReads: [String] = [
        #"Packages/AbapitKit/Sources/AppleBusiness/TokenBroker.swift: return ["Authorization": "Bearer " + String(decoding: bearer.bytes, as: UTF8.self)]"#,
        #"Packages/AbapitKit/Sources/AppleBusiness/TokenBroker.swift: guard let token, rejected["Authorization"] == "Bearer " + String(decoding: token.value.bytes, as: UTF8.self) else { return }"#,
        #"Packages/AbapitKit/Sources/AppleBusiness/TokenBroker.swift: ("client_assertion", String(decoding: assertion.bytes, as: UTF8.self)), ("scope", account.tokenScope),"#,
        #"Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: return ["accessToken": String(decoding: token.bytes, as: UTF8.self), "Authorization": "Bearer " + String(decoding: jwt.bytes, as: UTF8.self)]"#,
        #"Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: guard let session, rejected["Authorization"] == "Bearer " + String(decoding: session.jwt.bytes, as: UTF8.self) else { return }"#,
        #"Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: let body: JSONObject = ["email": .string(String(decoding: email.bytes, as: UTF8.self)),"#,
        #"Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: "password": .string(String(decoding: password.bytes, as: UTF8.self))]"#,
        #"Packages/AbapitKit/Sources/Mosyle/MosyleSession.swift: headers: ["accessToken": String(decoding: token.bytes, as: UTF8.self)],"#,
        "Packages/AbapitKit/Sources/Vault/KeyImport.swift: let text = String(decoding: pem.bytes, as: UTF8.self)",
        "Packages/AbapitKit/Sources/Vault/Secret.swift: package let bytes: Data",
        "Packages/AbapitKit/Sources/Vault/Secret.swift: public init(_ bytes: Data) {",
        "Packages/AbapitKit/Sources/Vault/Secret.swift: self.bytes = bytes",
        "Packages/AbapitKit/Sources/Vault/Secret.swift: self.bytes = Data(text.utf8)",
        "Packages/AbapitKit/Sources/Vault/Secret.swift: public var isEmpty: Bool { bytes.isEmpty }",
        #"Packages/AbapitKit/Sources/Vault/Secret.swift: public var description: String { "<secret: \(bytes.count) bytes>" }"#,
        "Packages/AbapitKit/Sources/Vault/Vault.swift: try await timed { [store] in try store.write(secret.bytes, as: item) }",
        "Packages/AbapitKit/Sources/Vault/Vault.swift: return try await timed { [store] in try store.replace(secret.bytes, as: item, ifCurrent: original.bytes) }",
    ]

    @Test func onlyTheListedLinesReadASecretsBytes() throws {
        let member = try Regex(#"\w*\.bytes(?!\w)(?!\s*\()"#)
        let named = try Regex(#"bytes(?!\w)"#)
        let files = try SourceScan.swiftFiles(in: "Packages/AbapitKit/Sources")
        #expect(files.contains { $0.path.hasSuffix("/Vault/Secret.swift") } && files.contains { $0.path.hasSuffix("/AppleBusiness/TokenBroker.swift") }, "the scan sees AbapitKit")
        let found = files.flatMap { file in
            Self.lines(of: file, matching: file.path.hasSuffix("/Vault/Secret.swift") ? [member, named] : [member],
                       skipping: ["/Reports/Coverage.swift", "/Reports/FleetAge.swift"].contains { file.path.hasSuffix($0) } ? ["Instant.bytes"] : [])
        }
        #expect(found == Self.secretByteReads, "\(found.joined(separator: "\n"))")
        // It reads a member read, in code, and not a call, a comment or a string.
        let mutants = SourceScan.File(path: "x.swift", text: "let t = String(decoding: secret.bytes, as: UTF8.self)\nlet n = Instant.bytes(1)\nlet m = xs.map(Instant.bytes)\n// a.bytes\nlet s = \"b.bytes\"\n")
        #expect(Self.lines(of: mutants, matching: [member], skipping: ["Instant.bytes"]) == ["x.swift: let t = String(decoding: secret.bytes, as: UTF8.self)"])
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
