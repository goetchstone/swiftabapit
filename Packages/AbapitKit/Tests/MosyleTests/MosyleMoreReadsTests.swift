import Foundation
import JSONAPI
@testable import Mosyle
import MosyleModels
import Testing
import TestSupport
import Wire

/// The three reads Phase 7 adds (plan §2.2, Appendix C): custom device attributes, a device group's members with the
/// compliance filter, and the admin log. Each request is the shape its source gives; each answer this app can't read is an
/// error, never an empty list; and a record no source shows is cut to the fields guessed at, the rest named, never shown.
@Suite("Mosyle: attributes, group members, admin logs")
struct MosyleMoreReadsTests {
    typealias Harness = MosyleClientTests.Harness

    static func dumps(_ items: [Resource]) -> String { JSONValue.dumps(.array(items.map { .object($0.attributes) })) }

    @Test func customAttributesAreAskedPerPlatformWithTheirOSBesideTheOperation() async throws {
        let harness = try await Harness()
        harness.stub.add(customAttributes: [["Name": .string("Cost centre"), "UniqueID": .string("CA1"), "Value": .string("Ops"),
                                             "token": .string("CANARY-SECRET")]], os: "ios")
        harness.stub.add(customAttributes: [["name": .string("Floor"), "id": .number("7"), "Source": .string("Manual")]], os: "mac")
        let records = try await harness.client.customAttributes()
        #expect(records.items.map(\.id) == ["ios/CA1", "mac/7"])
        #expect(records.items.map { $0.attributes["name"]?.string } == ["Cost centre", "Floor"])
        #expect(records.items.map { $0.attributes["os"]?.string } == ["ios", "mac"])
        #expect(!Self.dumps(records.items).contains("CANARY"))
        #expect(records.unread == ["token"])
        let asked = harness.stub.bodies.filter { $0["operation"]?.string == "list_custom_device_attributes" }
        #expect(asked.compactMap { $0["os"]?.string } == MosyleRead.platforms)
        #expect(asked.allSatisfy { $0["options"] == nil })
    }

    /// The answer as Mosyle's own doc shapes it (its keys, with values made up here): a status `OK` beside the list
    /// under `info`, each row with the doc's seven fields. Every field is read, so none is named as unread, and a list
    /// under a name the doc doesn't show is an error (failure-log 2026-12-09).
    @Test func theDocsAnswerIsReadWithNothingLeftUnread() async throws {
        let answer = #"{"status":"OK","response":[{"status":"OK","info":[{"Name":"Cost centre","UniqueID":"cost_centre","Value":"Ops","LastUpdate":"1700000000","Source":"API","OS":"mac","IsDeleted":"0"}]}]}"#
        let harness = try await Harness()
        for _ in MosyleRead.platforms { harness.stub.queue(200, for: "/v1/devices", body: answer) }
        let records = try await harness.client.customAttributes()
        #expect(records.items.map(\.id) == MosyleRead.platforms.map { $0 + "/cost_centre" })
        #expect(records.unread == [])
        #expect(records.items.first?.attributes["os"]?.string == "ios", "the platform asked for, not the row's OS")
        for key in ["custom_device_attributes", "attributes"] {
            let guessed = try await Harness()
            guessed.stub.queue(200, for: "/v1/devices", body: #"{"status":"OK","response":[{"status":"OK",""# + key + #"":[{"Name":"x"}]}]}"#)
            await #expect(throws: MosyleAPIError.malformed("it has no info list and no end-of-list status")) {
                try await guessed.client.customAttributes()
            }
        }
    }

    @Test func customAttributesOfAnotherShapeOrStatusAreAnError() async throws {
        let shaped = try await Harness()
        shaped.stub.queue(200, for: "/v1/devices", body: #"{"status":"OK","response":[{"definitions":[]}]}"#)
        await #expect(throws: MosyleAPIError.malformed("it has no info list and no end-of-list status")) {
            try await shaped.client.customAttributes()
        }
        let ended = try await Harness()
        ended.stub.failEnvelope("ATTRIBUTES_NOTFOUND", for: "/v1/devices")
        await #expect(throws: MosyleAPIError.status(.unknown("ATTRIBUTES_NOTFOUND"), info: "stubbed")) {
            try await ended.client.customAttributes()
        }
        // An empty list is the platform's answer: none.
        let empty = try await Harness()
        #expect(try await empty.client.customAttributes().items.isEmpty)
    }

    @Test func aGroupsMembersAreAskedByItsIDAsAStringAndFilteredByCompliance() async throws {
        let harness = try await Harness()
        harness.stub.add(deviceGroups: [["iddevicegroup": .number("154"), "name": .string("Lab iPads"), "device_numbers": .number("3")]], os: "ios")
        harness.stub.add(members: [("UDID-1", true), ("UDID-2", false), ("UDID-3", true)], toGroup: "154")
        let id = try #require(try await harness.client.deviceGroups().items.first?.id)
        #expect(id == "154")
        #expect(try await harness.client.deviceGroupMembers(id) == MosyleGroupMembers(name: "Lab iPads", udids: ["UDID-1", "UDID-2", "UDID-3"]))
        #expect(try await harness.client.deviceGroupMembers(id, compliance: .compliant).udids == ["UDID-1", "UDID-3"])
        #expect(try await harness.client.deviceGroupMembers(id, compliance: .noncompliant).udids == ["UDID-2"])
        let asked = harness.stub.bodies.filter { $0["operation"]?.string == "get_info" }.compactMap { $0["options"]?.object }
        #expect(asked.map { $0["iddevicegroup"] } == Array(repeating: .string("154"), count: 3))
        #expect(asked.map { $0["security_compliance_status"]?.string } == [nil, "compliant", "noncompliant"])
    }

    @Test func aGroupMosyleDoesntHaveIsItsStatus() async throws {
        let harness = try await Harness()
        await #expect(throws: MosyleAPIError.status(.unknown("DEVICEGROUP_NOTFOUND"), info: "Device group not found")) {
            try await harness.client.deviceGroupMembers("999")
        }
    }

    /// Every shape the Postman collection's answer isn't: no group, a group without a list of UDIDs, a UDID that isn't a
    /// string, a status a write sends. Each is an error; none reads as a group with no members.
    @Test func aGroupAnswerOfAnotherShapeIsAnError() async throws {
        let cases: [(String, MosyleAPIError)] = [
            (#"{"status":"OK","response":{}}"#, .malformed("it has no devicegroup object")),
            (#"{"status":"OK","response":{"devicegroup":[]}}"#, .malformed("it has no devicegroup object")),
            (#"{"status":"OK","response":{"devicegroup":{"name":"G"}}}"#, .malformed("its devicegroup has no udids list")),
            (#"{"status":"OK","response":{"devicegroup":{"udids":null}}}"#, .malformed("its devicegroup has no udids list")),
            (#"{"status":"OK","response":{"devicegroup":{"udids":["U1",2]}}}"#, .malformed("a udid in its devicegroup isn't a string")),
            (#"{"status":"OK","response":{"status":"COMMAND_SENT","devicegroup":{"udids":[]}}}"#, .status(.known(.commandSent), info: nil)),
            (#"{"status":"OK"}"#, .malformed("it has no response (status OK)")),
        ]
        for (body, error) in cases {
            let harness = try await Harness()
            harness.stub.queue(200, for: "/v1/devicegroups", body: body)
            await #expect(throws: error, "\(body)") { try await harness.client.deviceGroupMembers("1") }
        }
        // An empty group is an answer: no members.
        let harness = try await Harness()
        harness.stub.queue(200, for: "/v1/devicegroups", body: #"{"status":"OK","response":{"devicegroup":{"name":"G","udids":[]}}}"#)
        #expect(try await harness.client.deviceGroupMembers("1") == MosyleGroupMembers(name: "G", udids: []))
    }

    static func entry(_ day: String, _ action: String, by admin: String = "admin@example.com") -> JSONObject {
        ["action_date": .string(day), "username": .string(admin), "action": .string(action)]
    }

    /// Epoch seconds of an ISO date, as the string the admin-log filter sends.
    static func epoch(_ iso: String) throws -> String {
        String(Int(try #require(ISODate.parse(iso)?.date).timeIntervalSince1970))
    }

    @Test func adminLogsAskTheLastDaysAsTimestampsAndKeepOnlyTheFieldsRead() async throws {
        let harness = try await Harness()
        var withSecret = Self.entry("2026-11-10", "Updated profile")
        withSecret["password"] = .string("CANARY-SECRET")
        harness.stub.add(adminLogs: [
            withSecret,
            Self.entry("2026-11-04", "Too old", by: "it@example.com"),
            ["action_date": .string("2026-11-05"), "email": .string("it@example.com"), "description": .string("Signed in"), "ip": .string("192.0.2.1")],
        ])
        // 02:00 UTC: on a Mac west of Greenwich still the 10th, and the days are UTC's (the review's M12).
        let now = try #require(ISODate.parse("2026-11-11T02:00:00Z")?.date)
        let records = try await harness.client.adminLogs(days: 7, now: now)
        // The request Mosyle's doc shows: a top-level page and two timestamps, all three strings; no operation, no options.
        let asked = harness.stub.bodies.filter { $0["filter_options"] != nil }
        #expect(asked.map { $0["page"] } == [.string("1"), .string("2")], "the page after the last is asked for: it is empty")
        for body in asked {
            #expect(body["filter_options"] == .object(["start_date": .string(try Self.epoch("2026-11-05T00:00:00Z")),
                                                       "end_date": .string(try Self.epoch("2026-11-11T02:00:00Z"))]))
            #expect(body["operation"] == nil && body["options"] == nil && Set(body.keys) == ["page", "filter_options"])
        }
        #expect(records.items.map { $0.attributes["action"]?.string } == ["Updated profile", "Signed in"])
        #expect(records.items.map { $0.attributes["admin"]?.string } == ["admin@example.com", "it@example.com"])
        #expect(records.items.map { $0.attributes["when"]?.string } == ["2026-11-10", "2026-11-05"])
        #expect(records.items.last?.attributes["ip"] == .string("192.0.2.1"))
        #expect(!Self.dumps(records.items).contains("CANARY"))
        #expect(records.unread == ["password"])
        #expect(records.total == 2 && !records.truncated)
    }

    @Test func adminLogsAreBoundedToAYear() async throws {
        let harness = try await Harness()
        let now = try #require(ISODate.parse("2026-11-11T08:00:00Z")?.date)
        _ = try await harness.client.adminLogs(days: 0, now: now)
        _ = try await harness.client.adminLogs(days: 10_000, now: now)
        let asked = harness.stub.bodies.compactMap { $0["filter_options"]?["start_date"]?.string }
        #expect(asked == [try Self.epoch("2026-11-11T00:00:00Z"), try Self.epoch("2025-11-12T00:00:00Z")])
    }

    /// An answer in the shape Mosyle's own doc shows (its keys and types, with values made up here; the entry's date was
    /// once never read): the entry's day is its `when`, `details` (an object) is named and never kept,
    /// and `rows` is read though it is a string.
    @Test func theAnswerMosylesDocShowsIsRead() async throws {
        let harness = try await Harness()
        let entry = #"{"action":"Renamed a group","details":{"Note":"CANARY-DETAIL","Count":3},"username":"admin@example.com","action_date":"2026-03-01","ip":"192.0.2.7"}"#
        harness.stub.queue(200, for: "/v1/adminlogs", page: 1,
                           body: #"{"status":"OK","response":[{"logs":[\#(entry)],"rows":"1","page_size":50,"page":1}]}"#)
        let records = try await harness.client.adminLogs(days: 7, now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(records.items.count == 1 && records.total == 1 && !records.truncated)
        let read = try #require(records.items.first?.attributes)
        #expect(read["when"] == .string("2026-03-01") && read["admin"] == .string("admin@example.com") && read["action"] == .string("Renamed a group"))
        #expect(read["ip"] == .string("192.0.2.7"))
        #expect(records.unread == ["details"])
        #expect(!Self.dumps(records.items).contains("CANARY"), "an object's values are never kept")
    }

    /// Mosyle's doc: the log isn't sent in one request. Every page is read (once it was one request: 50 of 120), two
    /// equal entries on a day stay two, and the cap marks the result.
    @Test func adminLogsAreReadToTheirLastPage() async throws {
        let now = try #require(ISODate.parse("2026-11-11T08:00:00Z")?.date)
        let entries = (0..<120).map { Self.entry("2026-11-1\($0 % 2)", "Signed in", by: "admin\($0 % 40)@example.com") }
        let harness = try await Harness()
        harness.stub.add(adminLogs: entries)
        let records = try await harness.client.adminLogs(days: 7, now: now)
        #expect(records.items.count == 120 && records.total == 120 && !records.truncated)
        #expect(harness.stub.bodies.compactMap { $0["page"]?.string } == ["1", "2", "3", "4"])
        let capped = try await Harness(pageCap: 2)
        capped.stub.add(adminLogs: entries)
        let cut = try await capped.client.adminLogs(days: 7, now: now)
        #expect(cut.items.count == 100 && cut.total == 120 && cut.truncated)
        // A cap page that is the last page with rows is marked too: it may be the end, and that isn't known.
        let exact = try await Harness(pageCap: 3)
        exact.stub.add(adminLogs: entries)
        #expect(try await exact.client.adminLogs(days: 7, now: now).truncated)
    }

    /// A tenant that ignores `page` sends the first page again: the walk ends there, and Mosyle's count says the rest.
    @Test func anAdminLogThatIgnoresThePageEndsAtTheRepeat() async throws {
        let harness = try await Harness()
        harness.stub.add(adminLogs: (0..<120).map { Self.entry("2026-11-10", "Action \($0)") })
        harness.stub.ignorePaging()
        let records = try await harness.client.adminLogs(days: 7, now: try #require(ISODate.parse("2026-11-11T08:00:00Z")?.date))
        #expect(records.items.count == 50 && records.total == 120 && records.truncated, "a full page repeated may hide more")
        #expect(harness.stub.bodies.compactMap { $0["page"]?.string } == ["1", "2"])
    }

    /// A full page sent again with no `rows` beside it: nothing else would say the log may be cut, so `truncated` does.
    @Test func aFullRepeatedPageWithNoRowsIsSaidToBeCut() async throws {
        let harness = try await Harness()
        let page = JSONValue.dumps(.object(["status": .string("OK"), "response": .array([.object([
            "logs": .array((0..<50).map { _ in .object(Self.entry("2026-11-10", "Signed in")) })])])]))
        harness.stub.queue(200, for: "/v1/adminlogs", page: 1, body: page)
        harness.stub.queue(200, for: "/v1/adminlogs", page: 2, body: page)
        let records = try await harness.client.adminLogs(days: 7, now: try #require(ISODate.parse("2026-11-11T08:00:00Z")?.date))
        #expect(records.items.count == 50 && records.total == nil && records.truncated)
    }

    /// A short page sent again holds the whole log: the walk ends there and says nothing is cut.
    @Test func aShortRepeatedPageEndsTheLogQuietly() async throws {
        let harness = try await Harness()
        harness.stub.add(adminLogs: (0..<30).map { Self.entry("2026-11-10", "Action \($0)") })
        harness.stub.ignorePaging()
        let records = try await harness.client.adminLogs(days: 7, now: try #require(ISODate.parse("2026-11-11T08:00:00Z")?.date))
        #expect(records.items.count == 30 && records.total == 30 && !records.truncated)
        #expect(harness.stub.bodies.compactMap { $0["page"]?.string } == ["1", "2"])
    }

    /// No source shows what the log answers past its last page: a status there is an error, never the end (a guessed end
    /// status that Mosyle sends for an error would read as an empty log).
    @Test func aStatusPastTheLastPageOfTheAdminLogIsAnError() async throws {
        let harness = try await Harness()
        harness.stub.add(adminLogs: [Self.entry("2026-11-10", "Signed in")])
        harness.stub.endLists(with: "LOGS_NOTFOUND", for: "/v1/adminlogs")
        await #expect(throws: MosyleAPIError.status(.unknown("LOGS_NOTFOUND"), info: MosyleStub.noneFound)) {
            try await harness.client.adminLogs(days: 7, now: try #require(ISODate.parse("2026-11-11T08:00:00Z")?.date))
        }
    }

    @Test func adminLogsOfAnotherShapeOrStatusAreAnError() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let shaped = try await Harness()
        shaped.stub.queue(200, for: "/v1/adminlogs", body: #"{"status":"OK","response":[{"entries":[]}]}"#)
        await #expect(throws: MosyleAPIError.malformed("it has no logs list and no end-of-list status")) {
            try await shaped.client.adminLogs(days: 1, now: now)
        }
        let ended = try await Harness()
        ended.stub.failEnvelope("LOGS_NOTFOUND", for: "/v1/adminlogs")
        await #expect(throws: MosyleAPIError.status(.unknown("LOGS_NOTFOUND"), info: "stubbed")) {
            try await ended.client.adminLogs(days: 1, now: now)
        }
    }

    /// The guessed adapters (the review's M13–M15): the first truthy value, not the first present; no id from nothing; an
    /// admin log's epoch date as ISO.
    @Test func theGuessedAdaptersReadTheFirstTruthyScalar() {
        let (item, unread) = MosyleAdapter.customAttribute(["name": .string(""), "Name": .string("Floor"), "Value": .number("0"), "value": .string("7")], os: "ios")
        #expect(item.attributes["name"] == .string("Floor") && item.attributes["value"] == .string("7") && unread.isEmpty)
        #expect(item.id == "ios/Floor")
        #expect(MosyleAdapter.customAttribute([:], os: "mac").0.id == "")
        #expect(MosyleAdapter.adminLog(["date": .string("1700000000")]).0.attributes["when"] == .string("2023-11-14T22:13:20Z"))
        #expect(MosyleAdapter.adminLog(["date": .string("2026-11-10 09:00:00")]).0.attributes["when"] == .string("2026-11-10 09:00:00"))
        #expect(MosyleAdapter.adminLog(["date": .string("2026-11-10 09:00:00"), "action_date": .string("2026-11-09")]).0.attributes["when"]
                == .string("2026-11-09"), "the documented field first")
        #expect(Python.title("a\u{10D70}B") == "A\u{10D70}B", "a character Python doesn't know isn't cased")
        #expect(Python.strip("\u{1C} a\u{3000}") == "a")
    }

    /// Each builder makes a request the session lets through as a read, as it will be sent.
    @Test func theNewBuildersAreReadsAsSent() {
        for request in [MosyleRead.customAttributes(os: "ios"), MosyleRead.deviceGroupInfo(id: "1"),
                        MosyleRead.deviceGroupInfo(id: "1", compliance: .noncompliant), MosyleRead.adminLogs(start: 1_764_979_200, end: 1_765_065_600, page: 3)] {
            #expect(MosyleRead.isAllowed(request), "\(request.template)")
        }
        // The body in the shape of the example in Mosyle's doc: a page and two timestamps, all three strings.
        let body = MosyleRead.adminLogs(start: 1_764_979_200, end: 1_765_065_600, page: 1).body.flatMap { JSONValue.parse(String(decoding: $0, as: UTF8.self)) }
        #expect(body == .object(["page": .string("1"), "filter_options": .object(["start_date": .string("1764979200"), "end_date": .string("1765065600")])]))
    }
}

/// `Contracts/mosyle/operations.json` (plan §3.10, the add-api-operation skill): a row for every read on the allowlist, and
/// none for anything else, each part with a source that is one of the file's own.
@Suite("Mosyle contract")
struct MosyleContractTests {
    @Test func everyReadHasARowWithItsSources() throws {
        let data = try Data(contentsOf: Fixtures.contracts.appending(path: "mosyle/operations.json"))
        let contract = try #require(JSONValue.parse(String(decoding: data, as: UTF8.self)))
        let known = Set(try #require(contract["sources"]?.object).keys)
        let rows = try #require(contract["operations"]?.array)
        #expect(Set(rows.compactMap { $0["read"]?.string }) == MosyleRead.allowed)
        #expect(rows.count == MosyleRead.allowed.count)
        for row in rows {
            for part in ["request_sources", "answer_sources"] {
                let sources = (row[part]?.array ?? []).compactMap(\.string).map { String($0.prefix { $0 != " " }) }
                #expect(!sources.isEmpty, "\(row["read"]?.string ?? "?") \(part)")
                #expect(sources.allSatisfy { known.contains($0) || $0 == "G" }, "\(row["read"]?.string ?? "?") \(part): \(sources)")
            }
        }
    }
}
