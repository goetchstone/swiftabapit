// Coverage-guided fuzzing (libFuzzer) of the pure modules (plan §6.6). Everything they read comes from an
// operator's paste or from Apple's and Mosyle's responses, so none of it is trusted.
//
// Built by `scripts/fuzz.sh` on Linux (Apple's toolchain ships no libFuzzer runtime) with the pure modules'
// sources compiled in as one module. CI's `fuzz` job runs it. The first byte picks a target; the rest is its
// input. A failed property traps, which libFuzzer reports as a crash and saves the input. The targets, by
// first byte modulo their count: 0 pasted serials, 1 JSON text, 2 a JSON:API document and an error body,
// 3 a Mosyle envelope and its adapters, 4 dates and timestamps, 5 the CSV writer, 6 the masks of a webhook
// address and the scans that bound a profile. A new parser of pasted or API text is added at the END of
// `targets`, with a seed in Fuzz/corpus whose first byte is its index: an index never changes, or the seeds
// would feed another target.

import Foundation

@_cdecl("LLVMFuzzerTestOneInput")
public func fuzz(_ data: UnsafePointer<UInt8>, _ size: Int) -> Int32 {
    let bytes = Array(UnsafeBufferPointer(start: data, count: size))
    guard let selector = bytes.first else { return 0 }
    let text = String(decoding: bytes.dropFirst(), as: UTF8.self)
    let targets: [(String) -> Void] = [serials, fuzzJSON, fuzzDocument, fuzzMosyle, fuzzDates, fuzzCSV, fuzzMasks]
    targets[Int(selector) % targets.count](text)
    return 0
}

func require(_ condition: Bool, _ what: @autoclosure () -> String) {
    if !condition { fatalError("property failed: \(what())") }
}

/// Pasted serials: never a crash; every token non-empty, free of separators and ASCII lowercase, unique by
/// code points; parsing its own output, joined, gives it back; and the tokens are exactly what a plain
/// reference reading of the spec gives (Phase 0's review: without that, a parser returning nothing passed).
func serials(_ raw: String) {
    let tokens = SerialParser.parse(raw)
    var seen: Set<[UInt32]> = []
    for token in tokens {
        let scalars = Array(token.unicodeScalars)
        require(!scalars.isEmpty, "an empty token from \(raw.debugDescription)")
        require(!scalars.contains(where: SerialParser.isSeparator), "a separator in \(token.debugDescription)")
        require(!scalars.contains { ("a"..."z").contains($0) }, "lowercase ASCII in \(token.debugDescription)")
        require(seen.insert(scalars.map(\.value)).inserted, "a duplicate \(token.debugDescription)")
    }
    let again = SerialParser.parse(tokens.joined(separator: "\n"))
    require(again.map { Array($0.utf8) } == tokens.map { Array($0.utf8) }, "not idempotent on \(raw.debugDescription)")
    require(referenceSerials(raw) == tokens.map { $0.unicodeScalars.map(\.value) }, "differs from the reference on \(raw.debugDescription)")
}

/// The spec, read plainly: runs of non-separators, ASCII a-z uppercased, first of each kept.
func referenceSerials(_ raw: String) -> [[UInt32]] {
    var out: [[UInt32]] = [], current: [UInt32] = []
    func flush() {
        if !current.isEmpty, !out.contains(current) { out.append(current) }
        current = []
    }
    for scalar in raw.unicodeScalars {
        if scalar == "," || scalar == ";" || SerialParser.pythonWhitespace.contains(scalar.value) {
            flush()
        } else {
            current.append((0x61...0x7A).contains(scalar.value) ? scalar.value - 0x20 : scalar.value)
        }
    }
    flush()
    return out
}

/// JSON text, which every response body is: never a crash; what parses is written back as text that parses to
/// the same value, and writing that again gives the same bytes.
func fuzzJSON(_ raw: String) {
    fatalError("seen to fail")
    guard let value = JSONValue.parse(raw) else { return }
    let text = JSONValue.dumps(value)
    let again = JSONValue.parse(text)
    require(again == value, "JSON: another value after a round trip")
    require(again.map { Array(JSONValue.dumps($0).utf8) } == Array(text.utf8), "JSON: another text after a round trip")
}

/// An Apple response body: never a crash, as a document or as an error body; the single resource, when there
/// is one, is the only resource.
func fuzzDocument(_ raw: String) {
    let body = Data(raw.utf8)
    if let document = try? Document.parse(body) {
        let resources = document.resources
        require(document.resource == nil || resources.count == 1, "document: a single resource that isn't the only one")
        _ = (document.next, document.nextCursor, document.total)
        for resource in resources + document.included {
            for key in resource.relationships.keys { _ = resource.linkage(key) }
        }
    }
    _ = ErrorBody(body)
}

/// A Mosyle response body: never a crash in the envelope, a list read or an adapter; a malformed envelope
/// never reads as a page, and a page's rows are the list's.
func fuzzMosyle(_ raw: String) {
    guard let envelope = MosyleEnvelope(Data(raw.utf8)) else { return }
    _ = (envelope.failure, envelope.total)
    let rows = envelope.list("devices", "users")
    if let page = try? envelope.read(["devices", "users"], endOfList: ["DEVICES_NOTFOUND"]) {
        require(envelope.malformed == nil, "Mosyle: a malformed envelope read as a page")
        if case .rows(let read) = page { require(!read.isEmpty && read.count == rows.count, "Mosyle: a page's rows aren't the list's") }
    }
    for row in rows {
        _ = (MosyleAdapter.deviceKey(row), MosyleAdapter.device(row), MosyleAdapter.user(row), MosyleAdapter.group(row, kind: "device"))
        _ = (MosyleAdapter.customAttribute(row, os: "mac"), MosyleAdapter.adminLog(row))
        for (_, value) in row { _ = (MosyleTime.iso(value), MosyleTime.compliance(value), Python.str(value), Python.truthy(value)) }
    }
    _ = MosyleLogs.normalize(.object(envelope.entry))
}

/// Dates and timestamps as text: never a crash; a compliance timestamp that reads is 19 bytes long.
func fuzzDates(_ raw: String) {
    if let date = ISODate.parse(raw) { _ = (date.isoformat, date.localComponents) }
    _ = MosyleTime.iso(.string(raw))
    if let stamp = MosyleTime.compliance(.string(raw)) { require(stamp.utf8.count == 19, "dates: a compliance timestamp of another length") }
    _ = (Python.strip(raw), Python.upper(raw), Python.title(raw))
}

/// The CSV writer: never a crash; a row of fields (the input, cut at NUL) reads back, by a plain reader of
/// what CPython's writer writes, as those fields, so no field can close early and start another (Phase 1b
/// review H1); the formula guard only ever adds one leading apostrophe, and always before `=`, `+`, `-`, `@`,
/// a tab or a CR; and every row of a table written from a parsed object has the header's number of fields.
func fuzzCSV(_ raw: String) {
    let fields = raw.unicodeScalars.split(separator: Unicode.Scalar(UInt8(0)), omittingEmptySubsequences: false)
        .map { String(String.UnicodeScalarView($0)) }
    let back = referenceRows(CSV.row(fields))
    require(back.count == 1 && back[0] == fields.map { Array($0.utf8) }, "CSV: a row doesn't read back as its fields")
    let triggers: [Unicode.Scalar] = ["=", "+", "-", "@", Unicode.Scalar(UInt8(9)), Unicode.Scalar(UInt8(13))]
    for field in fields {
        let safe = Array(CSV.safe(field).utf8), plain = Array(field.utf8)
        require(safe == plain || safe == [0x27] + plain, "CSV: the formula guard changed a cell")
        if let first = field.unicodeScalars.first, triggers.contains(first) { require(safe.first == 0x27, "CSV: no guard before a trigger") }
    }
    guard let object = JSONValue.parse(raw)?.object else { return }
    let item = CSV.Item(id: "id", attributes: object)
    let columns = CSV.union([item])
    let table = referenceRows(CSV.write([item, item], columns: columns))
    require(table.count == 3 && table.allSatisfy { $0.count == columns.count + 1 }, "CSV: a table's rows differ in length")
}

/// What CPython's `csv.writer` (excel dialect) writes, read back plainly by scalar: fields end at a comma, rows
/// at CR LF, a field that opens with a quote runs to its closing quote, a doubled quote inside being one.
func referenceRows(_ text: String) -> [[[UInt8]]] {
    let quote = Unicode.Scalar(UInt8(0x22)), comma = Unicode.Scalar(UInt8(0x2C)), cr = Unicode.Scalar(UInt8(0x0D)), lf = Unicode.Scalar(UInt8(0x0A))
    let scalars = Array(text.unicodeScalars)
    var rows: [[[UInt8]]] = [], row: [[UInt8]] = [], field = String.UnicodeScalarView()
    var quoted = false, opened = false, index = 0
    func endField() {
        row.append(Array(String(field).utf8))
        field = String.UnicodeScalarView()
        opened = false
    }
    while index < scalars.count {
        let scalar = scalars[index], next = index + 1 < scalars.count ? scalars[index + 1] : nil
        if quoted {
            if scalar != quote { field.append(scalar) } else if next == quote { field.append(scalar); index += 1 } else { quoted = false }
        } else if scalar == quote, field.isEmpty, !opened {
            quoted = true
            opened = true
        } else if scalar == comma {
            endField()
        } else if scalar == cr, next == lf {
            endField()
            rows.append(row)
            row = []
            index += 1
        } else {
            field.append(scalar)
        }
        index += 1
    }
    if !field.isEmpty || !row.isEmpty || quoted {
        endField()
        rows.append(row)
    }
    return rows
}

/// The masks over text Apple sends that may hold a credential: never a crash in a webhook address's mask, or in
/// the two scans that bound a profile before Foundation's property-list reader sees it (the XML scan from where
/// the XML starts, as `ProfileText` finds it; the binary check over the bytes and over their base64 reading).
/// Not fuzzed here: that reader and the masking walk behind it (`ProfileText.init`), since on Linux the reader is
/// swift-corelibs-foundation's, not the one the app runs. What a mask must hide is held by the package tests'
/// generated canaries, not here.
func fuzzMasks(_ raw: String) {
    _ = (WebhookURL.maskingURLs(in: raw), WebhookURL.shown(raw), WebhookURL.destination(raw), WebhookURL.tag(raw))
    let bytes = Array(raw.utf8), blanks: [UInt8] = [0x20, 0x09, 0x0A, 0x0D]
    var start = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
    while start < bytes.count, blanks.contains(bytes[start]) { start += 1 }
    if start < bytes.count, bytes[start] == 0x3C { require(ProfileText.xmlScan(bytes, from: start).keys >= 0, "masks: a negative key count") }
    let stripped = bytes.filter { !blanks.contains($0) }
    let padded = stripped + Array(repeating: UInt8(0x3D), count: (4 - stripped.count % 4) % 4)
    for candidate in [bytes, Data(base64Encoded: Data(padded)).map { Array($0) } ?? []] {
        if let containers = ProfileText.binaryContainers(candidate) {
            require(containers >= 0 && containers <= candidate.count, "masks: more containers than bytes")
        }
    }
}
