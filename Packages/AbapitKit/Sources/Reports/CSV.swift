import AppleModels
import Foundation
import JSONAPI

/// abapit's `items_to_csv` (held to `Tests/Fixtures/parity/csv.json`): an `id` column, then the columns; every
/// cell, header included, guarded against formula injection; written as Python's `csv` module writes (minimal
/// quoting, `""` for a quote, CRLF), scalar by scalar, as Python reads a string.
///
/// Two listed deviations: a dictionary or a list inside a cell is JSON (sorted keys, compact), not Python's repr;
/// and the formula guard also catches a look-alike trigger and a trigger after invisible leading scalars. And one
/// rule abapit didn't have: an export names its columns (invariant 11). abapit exported the union of every key
/// Apple sent; here that union is only the parity golden's (Phase 1b review M2).
public enum CSV {
    public struct Item: Sendable {
        public let id: String
        public let attributes: JSONObject

        public init(id: String, attributes: JSONObject) {
            self.id = id
            self.attributes = attributes
        }

        public init(_ resource: Resource) { self.init(id: resource.id, attributes: resource.attributes) }
    }

    /// The CSV text: an `id` column, then `columns` in order (an allowlist: a key Apple sends that isn't listed
    /// never leaves). The policy's denylist still drops a listed column that must not leave (the second defence),
    /// with or without `includeNotByDefault`, which only lets `ExportPolicy.notByDefault` through. A column is
    /// written once, compared by code point as `union` compares Apple's keys.
    /// The allowlist names top-level keys only: a listed column whose value is an object, or a list of objects, is written
    /// as JSON with every key inside it. The denylist is read inside the cell too (`ExportPolicy.withholdingNested`): a member
    /// under a sensitive key, at any depth, is written as `ExportPolicy.withheld`, as is an id cell that is a container's text. Any other
    /// key inside a cell is written.
    public static func text(_ items: [Item], columns: ExportPolicy.Columns, includeNotByDefault: Bool = false) -> String {
        var kept: [String] = [], seen: Set<[UInt8]> = []
        for key in columns.names where ExportPolicy.permits(key, includeNotByDefault: includeNotByDefault) {
            if seen.insert(Array(key.utf8)).inserted { kept.append(key) }
        }
        // The denylist one level down: a listed column's value may be an object or a list of objects, which `cell` writes
        // whole as JSON, its keys with it. A member under a sensitive key is withheld there too.
        let shown = items.map { item in
            var attributes = JSONObject()
            for key in kept { if let value = item.attributes[key] { attributes[key] = ExportPolicy.withholdingNested(value) } }
            return Item(id: ExportPolicy.idHoldsAContainer(item.id) ? ExportPolicy.withheld : item.id, attributes: attributes)
        }
        return write(shown, columns: kept)
    }

    /// abapit's columns, the union of the items' keys in first-seen order, compared by code point as Python
    /// does. Only the parity golden uses it: no export may (invariant 11).
    static func union(_ items: [Item]) -> [String] {
        var columns: [String] = [], seen: Set<[UInt8]> = []
        for item in items {
            for key in item.attributes.keys where seen.insert(Array(key.utf8)).inserted { columns.append(key) }
        }
        return columns
    }

    static func write(_ items: [Item], columns: [String]) -> String {
        var out = row((["id"] + columns).map(safe))
        for item in items {
            out += row(([item.id] + columns.map { cell(item.attributes[$0]) }).map(safe))
        }
        return out
    }

    /// abapit's `_cell`: nothing for null, Python's `str` for a scalar, `"; "`-joined items for a list.
    static func cell(_ value: JSONValue?) -> String {
        switch value {
        case nil, .null?: ""
        case .string(let text)?: text
        case .bool(let flag)?: flag ? "True" : "False"
        case .number(let text)?: text
        case .array(let items)?:
            items.map { item in
                switch item {
                case .array, .object: json(item)
                case .null: "None"
                default: cell(item)
                }
            }.joined(separator: "; ")
        case .object?: json(value!)
        }
    }

    /// `json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"))`.
    static func json(_ value: JSONValue) -> String {
        switch value {
        case .array(let items): "[" + items.map(json).joined(separator: ",") + "]"
        case .object(let members):
            "{" + members.members.sorted { $0.key.unicodeScalars.lexicographicallyPrecedes($1.key.unicodeScalars) }
                .map { JSONValue.dumps(.string($0.key)) + ":" + json($0.value) }.joined(separator: ",") + "}"
        default: JSONValue.dumps(value)
        }
    }

    /// abapit's triggers, `=+-@`, and U+2212 MINUS SIGN (some locales' numbers use it for `-`), or a scalar whose
    /// compatibility form starts with one: the full-width U+FF1D, U+FF0B, U+FF0D, U+FF20; the small forms U+FE62,
    /// U+FE63, U+FE66, U+FE6B; the super- and subscript signs; U+2A75 and U+2A76 (`==`, `===`); U+FB29. The golden
    /// lists them, and a test holds this to it scalar by scalar (verifier round 1).
    static func isTrigger(_ scalar: Unicode.Scalar) -> Bool {
        guard let form = String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars.first else { return false }
        return form == "=" || form == "+" || form == "-" || form == "@" || form == "\u{2212}"
    }

    /// What can stand before a trigger unseen, as `scripts/check_text.py` defines invisible: every control (Cc:
    /// tab, CR, LF, VT, FF, U+001C to U+001F, NEL), format character (Cf: U+200B, U+FEFF, bidi marks), space
    /// (Zs), line and paragraph separator (Zl, Zp), default-ignorable code point (the Hangul fillers, variation
    /// selectors, U+034F) and U+2800 BRAILLE PATTERN BLANK. That covers every common trimmer's whitespace
    /// (Python's, .NET's, Java's). A combining mark is not blank: it shows, and nothing trims it. The golden
    /// lists the set, and a test holds this to it scalar by scalar (verifier round 1).
    static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator: true
        default: scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}"
        }
    }

    /// abapit's `_csv_safe`: a cell a spreadsheet would run as a formula gets a leading `'`. abapit's rule is a
    /// tab, a CR or a trigger first; the listed deviation guards a cell whose first visible scalar is a trigger
    /// or reads as one (Phase 1b review, LOW: `" =1"`, `"\u{200B}=1"`, `"\u{FF1D}1"`; verifier round 1:
    /// `"\u{0B}=1"`, `"\u{2028}=1"`, `"\u{FE66}1"`, `"\u{2212}1"`). By scalar: a CR LF or a trigger with a
    /// combining mark is one `Character`, and Python sees its first code point. So is a blank Prepend scalar and
    /// the trigger after it (`"\u{600}=1"`, U+0600 ARABIC NUMBER SIGN, is one `Character`): the lead is the first
    /// non-blank scalar, never the first non-blank `Character` (verifier round 2).
    static func safe(_ text: String) -> String {
        let scalars = text.unicodeScalars
        if let first = scalars.first, first == "\t" || first == "\r" { return "'" + text }
        guard let lead = scalars.first(where: { !isBlank($0) }), isTrigger(lead) else { return text }
        return "'" + text
    }

    /// One row as CPython's `csv.writer` writes it (excel dialect): a field holding `,`, `"`, CR or LF is quoted
    /// with its quotes doubled; a row of one empty field is `""`; CRLF ends it.
    static func row(_ fields: [String]) -> String {
        if fields.count == 1, fields[0].isEmpty { return "\"\"\r\n" }
        return fields.map(quoted).joined(separator: ",") + "\r\n"
    }

    /// Decided and escaped by scalar, as Python's csv does (Phase 1b review H1). `replacingOccurrences` and
    /// `contains` on a `String` match whole `Character`s: a quote followed by U+0301 wasn't doubled, the field
    /// closed early and the rest of it became a new, unguarded cell; a CR LF (one `Character`) went unquoted.
    static func quoted(_ field: String) -> String {
        guard field.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" }) else { return field }
        var out = String.UnicodeScalarView()
        out.append("\"")
        for scalar in field.unicodeScalars {
            if scalar == "\"" { out.append("\"") }
            out.append(scalar)
        }
        out.append("\"")
        return String(out)
    }
}

/// What never leaves the app in a CSV, whatever the screen (invariant 11). Each view's export is a fixed list of
/// columns (the allowlist); the denylist below drops a listed column that must not leave anyway (the second
/// defence). Mosyle's bypass codes join in Phase 7; the adapter drops them first.
public enum ExportPolicy {
    /// An export's columns. Only this module makes one, so a screen can export a list named here and nothing
    /// else: `CSV.text(items, columns: Array(item.attributes.keys))`, the every-key export the Phase 1b review
    /// removed (M2), doesn't compile outside Reports (verifier round 1).
    public struct Columns: Sendable {
        public let names: [String]
        init(_ names: [String]) { self.names = names }
    }

    /// The Devices view's export (Phase 1b review M2): the table's columns (serial, model, family, status,
    /// added), then the rest of Apple's documented `OrgDevice` attributes in `OrgDevice.fields` order. Nothing
    /// here is secret; a top-level key Apple adds later is not exported until it is listed here. The table's Service
    /// column isn't an attribute.
    public static let devices = Columns([
        "serialNumber", "deviceModel", "productFamily", "status", "addedToOrgDateTime",
        "releasedFromOrgDateTime", "updatedDateTime", "productType", "deviceCapacity", "partNumber", "orderNumber",
        "color", "orderDateTime", "imei", "meid", "eid", "purchaseSourceId", "purchaseSourceType", "wifiMacAddress",
        "bluetoothMacAddress", "ethernetMacAddress", "isMdmMigrationCapable", "mdmMigrationStatus",
        "mdmMigrationDeadlineDateTime",
    ])

    /// Shown in the app, not exported by default (plan §3.9).
    public static let notByDefault: Set = ["lastConnectedIp"]

    /// Stems of a key that must never be exported: Activation Lock bypass codes, tokens, passwords, keys,
    /// assertions and the like. Matched against the key folded by `fold`.
    static let sensitiveStems = ["bypass", "token", "password", "passwd", "passcode", "pwd", "secret", "assertion",
                                 "credential", "privatekey", "apikey", "recoverykey", "escrow", "jwt", "bearer", "unlockpin",
                                 "passphrase", "authorization", "signingkey"]

    /// A key as the denylist reads it: compatibility-decomposed (a full-width `TOKEN`, U+FF34 U+FF2F ..., a
    /// modifier-letter or mathematical-bold `TOKEN` all read `TOKEN`), then lowercased, then letters and numbers
    /// only by general category (`tok\u{200B}en`, `tok\u{301}en`, `tok\u{345}en`, `api_key` and `api-key` read as
    /// `token` and `apikey`). Phase 1b review M2: each of those spellings got past the old denylist. Decomposed,
    /// not composed: NFKC made `k` + U+0301 one letter, U+1E31, so `tok\u{301}en` missed `token`; and decomposed
    /// before lowercasing, because a modifier capital has no lowercase of its own (verifier round 1).
    ///
    /// Not a modifier letter that is still one once decomposed: those left are mostly apostrophes, primes,
    /// length marks and the tatweel (U+02BC, U+02B9, U+02D0, U+0640). The fold drops `'`, so it drops U+02BC,
    /// which looks the same, and `to\u{2BC}ken` reads `token` (verifier round 3: the fold kept them).
    static func fold(_ key: String) -> String {
        let scalars = key.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
        return String(String.UnicodeScalarView(scalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber: true
            default: false
            }
        }))
    }

    /// Keys that must never be exported, listed or not. A stem is found by code point (UTF-8 bytes): `String`'s
    /// `contains` matches `Character`s, and a prepended letter such as U+0D4E joins the `t` of `\u{D4E}token`
    /// into one (verifier round 1).
    public static func isSensitive(_ key: String) -> Bool {
        let folded = Array(fold(key).utf8)
        return sensitiveStems.contains { folded.firstRange(of: Array($0.utf8)) != nil }
    }

    /// Whether a column is one of `notByDefault`, read folded as the denylist reads a key, by code point:
    /// `last_connected_ip` and `LastConnectedIP` are `lastConnectedIp` too (verifier round 2: an exact match
    /// would have let either spelling out unasked, while the denylist beside it folded).
    static func isNotByDefault(_ key: String) -> Bool {
        let folded = Array(fold(key).utf8)
        return notByDefault.contains { Array(fold($0).utf8) == folded }
    }

    /// What stands where a member inside a cell is withheld: the words the payload mask already writes (`AuditEvent.withheld`),
    /// so a value it withheld first is not worded twice.
    static let withheld = AuditEvent.withheld

    /// `value` with every member of an object inside it, at any depth, whose key `isSensitive` replaced by `withheld`:
    /// `permits` reads a column's name, and a listed column's value can be an object or a list of them, or a string that
    /// holds JSON text of one (read, walked and written back as the audit payload mask does, `AuditEvent.masked(_:depth:)`,
    /// which this module can't call). A walk is `AuditEvent.maskDepth` levels deep; past it a value is withheld whole.
    ///
    /// `shownJSON`'s `masking` is the other walk, for a value shown on a screen or written by a report. They differ on purpose:
    /// `masking` withholds a sensitive member whatever it holds, `null` too, and never reads a string; this one is the CSV's
    /// last check over a cell that is written whole, so it leaves a `null` member as `null` (nothing to withhold, and the
    /// column's own shape stays) and reads JSON text. A cell that went through `masking` first is not worded twice: both
    /// write `AuditEvent.withheld`.
    static func withholdingNested(_ value: JSONValue, depth: Int = 0) -> JSONValue {
        switch value {
        case .array(let items):
            return depth >= AuditEvent.maskDepth ? .string(withheld) : .array(items.map { withholdingNested($0, depth: depth + 1) })
        case .object(let object):
            guard depth < AuditEvent.maskDepth else { return .string(withheld) }
            var out = JSONObject()
            for (key, inner) in object { out[key] = isSensitive(key) && inner != .null ? .string(withheld) : withholdingNested(inner, depth: depth + 1) }
            return .object(out)
        case .string(let text):
            guard let first = text.utf8.first(where: { !jsonBlanks.contains($0) }), first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
            else { return value }
            // Not JSON, as Python's `str()` of an object or a list is not (single quotes: Mosyle's id and serial are taken so, held to
            // abapit's goldens): withheld whole if it holds a sensitive stem, else written byte for byte (`[draft] note`, `{x}`).
            guard let parsed = JSONValue.parse(text), parsed.object != nil || parsed.array != nil else {
                return isSensitive(text) ? .string(withheld) : value
            }
            let walked = withholdingNested(parsed, depth: depth + 1)
            return walked == parsed ? value : .string(walked.jsonText)
        case .null, .bool, .number:
            return value
        }
    }

    private static let jsonBlanks: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]

    /// Whether an id cell is a container's text (`str()` of an object or a list, as `MosyleAdapter` takes an id from what Mosyle
    /// sent, held to abapit's goldens): it may hold a secret, and is withheld whole, whatever it says. The stem rule in
    /// `withholdingNested` covers every other cell; an id keeps this stronger one, whose false positive is an id that starts with
    /// a bracket, as `[Contractor] Pat` does.
    static func idHoldsAContainer(_ id: String) -> Bool {
        guard let first = id.utf8.first(where: { !jsonBlanks.contains($0) }) else { return false }
        return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
    }

    /// Whether a listed column may be written.
    static func permits(_ key: String, includeNotByDefault: Bool) -> Bool {
        !isSensitive(key) && (includeNotByDefault || !isNotByDefault(key))
    }
}
