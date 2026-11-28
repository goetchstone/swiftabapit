import Foundation
import JSONAPI
import MosyleModels
import Testing
@testable import Reports

/// The Mosyle exports (invariant 11): each a list of the adapter's own names, none the denylist refuses, and the devices'
/// list exactly what the adapter keeps, so an attribute it starts keeping is decided here, not exported unseen.
@Suite("Mosyle exports")
struct ExportMosyleTests {
    static let lists: [(String, ExportPolicy.Columns)] = [
        ("devices", ExportPolicy.mosyleDevices), ("users", ExportPolicy.mosyleUsers), ("groups", ExportPolicy.mosyleGroups), ("attributes", ExportPolicy.mosyleAttributes),
        ("admin logs", ExportPolicy.mosyleAdminLogs), ("reconciliation", ExportPolicy.reconciliation), ("OS versions", ExportPolicy.osBreakdown), ("stale", ExportPolicy.staleDevices),
    ]

    @Test func everyColumnIsWritten() {
        for (name, columns) in Self.lists {
            #expect(columns.names.allSatisfy { ExportPolicy.permits($0, includeNotByDefault: false) }, "\(name)")
            #expect(Set(columns.names).count == columns.names.count, "\(name)")
        }
    }

    @Test func theDevicesExportIsWhatTheAdapterKeeps() {
        #expect(Set(ExportPolicy.mosyleDevices.names) == MosyleAdapter.deviceAttributes)
        #expect(Set(ExportPolicy.mosyleAttributes.names).isSubset(of: Set(MosyleAdapter.attributeFields.map(\.name) + ["os"])))
        #expect(!ExportPolicy.mosyleAttributes.names.contains("value"))
        #expect(Set(ExportPolicy.mosyleAdminLogs.names) == Set(MosyleAdapter.adminLogFields.map(\.name)))
    }

    /// A device's bypass codes, sent or not, never reach its CSV: the adapter drops them, and no list names them.
    @Test func aDevicesBypassCodesNeverReachItsCSV() {
        let raw: JSONObject = ["serial_number": .string("C02TEST"), "activation_bypass": .string("CANARY-1"), "activation_bypass_mdm": .string("CANARY-2")]
        let device = MosyleAdapter.device(raw)
        let text = CSV.text([CSV.Item(device)], columns: ExportPolicy.mosyleDevices)
        #expect(text.hasPrefix("id,serialNumber,deviceName,") && text.contains("C02TEST") && !text.contains("CANARY"))
    }

    /// A device, a user and a group keep a listed raw field as Mosyle sent it, an object or a list included, and the CSV
    /// writes one as JSON: a member under a sensitive key inside it is withheld by the CSV (`ExportPolicy.withholdingNested`).
    @Test func aSensitiveKeyNestedUnderAListedFieldIsWithheld() {
        let device = MosyleAdapter.device(["serial_number": .string("C02TEST"), "asset_tag": .object(["activation_bypass_code": .string("CANARY-1")]),
                                           "username": .array([.object(["password": .string("CANARY-2")])])])
        let user = MosyleAdapter.user(["iduser": .string("U1"), "name": .object(["password": .string("CANARY-3")])])
        let group = MosyleAdapter.group(["idusergroup": .string("G1"), "name": .object(["token": .string("CANARY-4")])], kind: "userGroups")
        for (item, columns) in [(device, ExportPolicy.mosyleDevices), (user, ExportPolicy.mosyleUsers), (group, ExportPolicy.mosyleGroups)] {
            let text = CSV.text([CSV.Item(item)], columns: columns)
            #expect(!text.contains("CANARY") && text.contains(ExportPolicy.withheld), "\(text)")
        }
    }

    /// An id Mosyle sent as an object is Python's `str()` of it in the adapter (held to abapit's goldens), secret keys and all:
    /// the CSV withholds an id cell that is a container's text, and the rest of the row is as it was.
    @Test func anIdThatIsAContainerIsWithheld() {
        let device = MosyleAdapter.device(["serial_number": .object(["token": .string("CANARY-ID1")]), "asset_tag": .string("TAG-1")])
        let user = MosyleAdapter.user(["iduser": .array([.object(["password": .string("CANARY-ID2")])]), "name": .string("Pat")])
        let group = MosyleAdapter.group(["idusergroup": .object(["secret": .string("CANARY-ID3")]), "name": .string("G")], kind: "userGroups")
        for (item, columns, kept) in [(device, ExportPolicy.mosyleDevices, "TAG-1"), (user, ExportPolicy.mosyleUsers, "Pat"),
                                      (group, ExportPolicy.mosyleGroups, "G")] {
            let text = CSV.text([CSV.Item(item)], columns: columns)
            #expect(!text.contains("CANARY") && text.contains(ExportPolicy.withheld) && text.contains(kept), "\(text)")
        }
        // An id that is only text stays.
        #expect(CSV.text([CSV.Item(MosyleAdapter.device(["serial_number": .string("C02TEST")]))], columns: ExportPolicy.mosyleDevices).contains("C02TEST"))
    }

    /// A Python `str()` of an object is not JSON (single quotes), so the JSON-text walk skips it: a stem inside withholds the cell,
    /// whatever its column (the reconciliation's `serial` is a Mosyle id); a bracketed or braced note with none is written as it was.
    @Test func aContainerReprInAnyColumnIsWithheldByItsStems() {
        let row = Reconciliation(apple: [], mosyle: [MosyleAdapter.device(["serial_number": .object(["token": .string("CANARY-ID")])])]).rows
        let text = Reconciliation.csv(row)
        #expect(!text.contains("CANARY") && text.contains(ExportPolicy.withheld), "\(text)")
        let other = [CSV.Item(id: "i1", attributes: ["a": .string("{'password': 'CANARY-X'}"), "b": .string("[{'Api_Key': 'CANARY-Y'}]"),
                                                     "c": .string("[draft] note"), "d": .string("{x}"), "e": .string("[Contractor] Pat")])]
        let kept = CSV.text(other, columns: ExportPolicy.Columns(["a", "b", "c", "d", "e"]))
        #expect(!kept.contains("CANARY") && kept.contains("[draft] note") && kept.contains("{x}") && kept.contains("[Contractor] Pat"), "\(kept)")
    }

    @Test func theReconciliationCSVIsAbapitsRows() {
        let report = Reconciliation(apple: [Resource(type: "orgDevices", id: "C02A", attributes: ["status": .string("ASSIGNED")])],
                                    mosyle: [Resource(type: "orgDevices", id: "c02a", attributes: ["osVersion": .string("27.0")]),
                                             Resource(type: "orgDevices", id: "C02B", attributes: [:])])
        let lines = Reconciliation.csv(report.rows).split(separator: "\r\n")
        #expect(lines.first == "id,serial,presence,abm_status,mosyle_status,productFamily,deviceModel,osVersion,lastCheckIn,addedToOrgDateTime,currentUser")
        #expect(lines.dropFirst().map { String($0.prefix { $0 != "," }) } == ["C02A", "C02B"])
        #expect(lines.dropFirst().first?.contains(",both,ASSIGNED,,") == true)
    }
}
