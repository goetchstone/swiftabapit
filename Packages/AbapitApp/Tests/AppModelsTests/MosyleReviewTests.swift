import AppModels
import Foundation
import JSONAPI
import Mosyle
import Reports
import Testing
import TestSupport

/// What step 3's adversarial review found, each held by the test that failed on the reviewed code (its R1–R4), and the
/// branches its mutants showed no test drove (M24, M33–M37, M41).
@Suite("Mosyle screens: the review's findings")
@MainActor
struct MosyleReviewTests {
    /// The UTC day `days` days ago, as an admin-log entry carries it (`YYYY-MM-DD`).
    static func daysAgo(_ days: Double) -> String { String(MosyleScreenTests.day(Date().addingTimeInterval(-days * 86_400)).prefix(10)) }
    static let loaded = MosyleScreenTests.loaded

    static func twoEntries(_ world: World) {
        world.mosyleStub.add(adminLogs: [["action_date": .string(daysAgo(20)), "username": .string("old@example.com"), "action": .string("Twenty days ago")],
                                         ["action_date": .string(daysAgo(0)), "username": .string("ada@example.com"), "action": .string("Today")]])
    }

    /// R1: another range reads from nothing: the last range's rows never show under its banner, mid-read or after a failure.
    @Test func anotherRangeNeverShowsTheLastRangesEntries() async throws {
        let world = try await World.make(mosyle: true)
        Self.twoEntries(world)
        world.mosyle.load()
        world.mosyle.tab = .adminLog
        await eventually("admin log") { Self.loaded(world.mosyle.adminLog.state) }
        #expect(world.mosyle.adminLog.rows.count == 2 && world.mosyle.adminLog.total == 2)
        world.mosyleStub.holdRequests(to: "/v1/adminlogs", fromPage: 1)
        let before = world.mosyleStub.requests.count
        world.mosyle.adminDays = 7
        await eventually("held") { world.mosyleStub.requests.count > before }
        #expect(world.mosyle.adminLog.rows.isEmpty && world.mosyle.adminLog.total == nil && world.mosyle.adminLog.state == .loading(count: 0))
        #expect(world.mosyle.exportBlocked(.adminLog) == "The list is still loading.")
        world.mosyleStub.release()
        await eventually("7 days") { Self.loaded(world.mosyle.adminLog.state) }
        #expect(world.mosyle.adminLog.rows.map(\.title) == ["Today"])
        world.mosyleStub.queue(500, for: "/v1/adminlogs")
        world.mosyle.adminDays = 30
        await eventually("failed") { if case .failed = world.mosyle.adminLog.state { true } else { false } }
        #expect(world.mosyle.adminLog.rows.isEmpty && world.mosyle.adminLog.partialCount == nil)
    }

    /// The cancel in `start` and the check in `finish`: a range's read that a newer range superseded answers after the newer
    /// one has landed, and writes nothing. Without the cancel in `start`, or the check in `finish`, its rows replace the
    /// newer range's.
    @Test func aSupersededRangeThatAnswersLastWritesNothing() async throws {
        let world = try await World.make(mosyle: true)
        Self.twoEntries(world)
        world.mosyle.load()
        await eventually("devices") { Self.loaded(world.mosyle.devices.state) }
        world.mosyleStub.holdNext(1, to: "/v1/adminlogs")
        world.mosyle.tab = .adminLog
        await eventually("30 days held") { world.mosyleStub.requests.filter { $0.contains("/v1/adminlogs") }.count == 1 }
        world.mosyle.adminDays = 7
        await eventually("7 days") { Self.loaded(world.mosyle.adminLog.state) }
        #expect(world.mosyle.adminLog.rows.map(\.title) == ["Today"])
        let finished = world.mosyle.readsFinished
        world.mosyleStub.release()
        await eventually("the 30-day read returned") { world.mosyle.readsFinished > finished }
        #expect(world.mosyle.adminLog.rows.map(\.title) == ["Today"], "the superseded 30-day read wrote its rows")
        #expect(world.mosyle.adminLog.total == 1, "the superseded read's count replaced the newer one's")
        #expect(Self.loaded(world.mosyle.adminLog.state))
        #expect(world.mosyle.adminLog.partialCount == nil)
        // Two reads, each from its first page (the log is paged: the 7-day read also asked its empty second page).
        #expect(world.mosyleStub.bodies.filter { $0["filter_options"] != nil && $0["page"] == .string("1") }.count == 2)
    }

    /// The check after the device page loop: a Refresh cancels the first read, whose stream then ends without an error, so
    /// the read goes on to set the columns and `.loaded`. Both reads are held; the Refresh's read is still out when the
    /// first one's tail runs (released here), and without the check it would show the list as loaded with no rows read.
    @Test func aDeviceReadCutShortByARefreshNeverMarksTheListLoaded() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyleStub.add(devices: [MosyleScreenTests.device("MAC1")], os: "mac")
        func asked() -> Int { world.mosyleStub.requests.filter { $0.contains("/v1/devices") }.count }
        world.mosyleStub.holdNext(2, to: "/v1/devices")
        world.mosyle.load()
        await eventually("the first read held") { asked() == 1 }
        world.mosyle.load(force: true)
        await eventually("the Refresh held, the first read ended") { asked() == 2 && world.mosyle.readsFinished >= 1 }
        #expect(world.mosyle.devices.state == .loading(count: 0), "the cut-short read marked the list \(world.mosyle.devices.state)")
        world.mosyleStub.release()
        await eventually("the Refresh returned") { Self.loaded(world.mosyle.devices.state) }
        #expect(world.mosyle.devices.rows.map(\.serial) == ["MAC1"])
    }

    /// Keeps the main actor (no `await`) until `done()` or ten seconds pass: whatever is waiting to run on it keeps waiting.
    static func holdTheMainActor(until done: () -> Bool) {
        let end = ContinuousClock.now + .seconds(10)
        while !done(), ContinuousClock.now < end { Thread.sleep(forTimeInterval: 0.001) }
    }

    /// The check in the device page loop, in the window the test above can't reach: a page that arrived while the main actor was busy and is handled only
    /// after a Refresh began. The main actor is held here on purpose until the first read has asked for everything, so
    /// its page is waiting when the Refresh resets the lists; without the check in the page loop that row lands in the new
    /// read's list, and the device shows twice.
    @Test func aPageThatArrivedBeforeARefreshIsDroppedAfterIt() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyleStub.add(devices: [MosyleScreenTests.device("MAC1")], os: "mac")
        func asked() -> Int { world.mosyleStub.requests.filter { $0.contains("/v1/devices") }.count }
        world.mosyle.load()
        await eventually("a whole read") { Self.loaded(world.mosyle.devices.state) }
        let whole = asked()
        world.mosyleStub.holdNext(1, to: "/v1/devices")
        world.mosyle.load(force: true)
        await eventually("held") { asked() == whole + 1 }
        world.mosyleStub.release()
        Self.holdTheMainActor { asked() == whole * 2 }
        #expect(asked() == whole * 2, "waited 10 s with the main actor held for the held read to ask for all \(whole) pages; it had asked for \(asked())")
        world.mosyle.load(force: true)
        await eventually("all three reads returned") { world.mosyle.readsFinished >= 3 && Self.loaded(world.mosyle.devices.state) }
        #expect(world.mosyle.devices.rows.map(\.serial) == ["MAC1"], "the superseded read's page landed in the new list")
    }

    /// And for a group's members (the check before the panel is set): the group chosen second lands, then the first group's members answer.
    @Test func aGroupNoLongerChosenNeverShowsItsMembers() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyleStub.add(devices: [MosyleScreenTests.device("MAC1"), MosyleScreenTests.device("MAC2")], os: "mac")
        world.mosyleStub.add(deviceGroups: [["iddevicegroup": .string("G1"), "name": .string("Studio")],
                                            ["iddevicegroup": .string("G2"), "name": .string("Lab")]], os: "mac")
        world.mosyleStub.add(members: [("UDID-MAC1", true)], toGroup: "G1")
        world.mosyleStub.add(members: [("UDID-MAC2", true)], toGroup: "G2")
        world.mosyle.load()
        world.mosyle.tab = .deviceGroups
        await eventually("lists") { Self.loaded(world.mosyle.devices.state) && Self.loaded(world.mosyle.deviceGroups.state) }
        let asked = world.mosyleStub.requests.count
        world.mosyleStub.holdNext(1, to: "/v1/devicegroups")
        world.mosyle.selectedGroup = "G1"
        await eventually("G1 held") { world.mosyleStub.requests.count > asked }
        world.mosyle.selectedGroup = "G2"
        await eventually("G2's members") {
            if case .loaded = world.mosyle.members.panel { world.mosyle.members.group == "G2" } else { false }
        }
        #expect(world.mosyle.memberRows.map(\.udid) == ["UDID-MAC2"])
        world.mosyleStub.release()
        await eventually("G1 returned") { world.mosyle.members.readsFinished >= 2 }
        #expect(world.mosyle.memberRows.map(\.udid) == ["UDID-MAC2"], "the group no longer chosen showed its members")
        #expect(world.mosyle.members.group == "G2")
    }

    /// The admin log is read to its last page; cut at the page cap, its banner says so and Mosyle's count is said beside it
    /// (it was read in one request: 50 of 120, with nothing said when `rows` is a page's count).
    @Test func theAdminLogIsReadWholeOrSaysItWasCut() async throws {
        let entries: [JSONObject] = (0..<120).map {
            ["action_date": .string(Self.daysAgo(0)), "username": .string("ada@example.com"), "action": .string("Action \($0)")]
        }
        let whole = try await World.make(mosyle: true)
        whole.mosyleStub.add(adminLogs: entries)
        whole.mosyle.load()
        whole.mosyle.tab = .adminLog
        await eventually("admin log") { Self.loaded(whole.mosyle.adminLog.state) }
        #expect(whole.mosyle.adminLog.rows.count == 120 && whole.mosyle.adminLog.isWhole && whole.mosyle.note(.adminLog) == nil)
        let cut = try await World.make(mosyle: true, mosylePageCap: 1)
        cut.mosyleStub.add(adminLogs: entries)
        cut.mosyle.load()
        cut.mosyle.tab = .adminLog
        await eventually("cut") { Self.loaded(cut.mosyle.adminLog.state) }
        #expect(cut.mosyle.adminLog.rows.count == 50 && cut.mosyle.adminLog.truncated && !cut.mosyle.adminLog.isWhole)
        #expect(cut.mosyle.note(.adminLog) == "Mosyle counts 120 entries; it sent 50.")
    }

    /// M24: a range chosen before the admin log was ever shown reads nothing; showing it reads that range.
    @Test func aRangeChosenBeforeTheLogIsShownReadsNothing() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyle.load()
        await eventually("devices") { Self.loaded(world.mosyle.devices.state) }
        world.mosyle.adminDays = 7
        #expect(world.mosyle.adminLog.state == .idle && !world.mosyleStub.requests.contains { $0.contains("adminlogs") })
        world.mosyle.tab = .adminLog
        await eventually("admin log") { Self.loaded(world.mosyle.adminLog.state) }
        let start = try #require(world.mosyleStub.bodies.last?["filter_options"]?["start_date"]?.string.flatMap(Int.init))
        #expect(start % 86_400 == 0 && MosyleScreenTests.day(Date(timeIntervalSince1970: Double(start))).hasPrefix(Self.daysAgo(6)), "midnight UTC, six days back")
    }

    /// R2: a guessed field holding an object or a list is never kept: not on screen, not in the CSV; its name is said.
    @Test func aContainerInAGuessedFieldIsNamedNeverExported() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyleStub.add(adminLogs: [["action_date": .string(Self.daysAgo(0)), "username": .string("ada@example.com"),
                                          "action": .object(["payload": .object(["wifi_password": .string("CANARY-PSK")])]),
                                          "description": .string("Updated a profile")]])
        world.mosyleStub.add(customAttributes: [["name": .string("Cost centre"), "source": .object(["api_token": .string("CANARY-TOKEN")]),
                                                 "Source": .array([.string("CANARY-LIST")])]], os: "mac")
        world.mosyle.load()
        world.mosyle.tab = .adminLog
        await eventually("admin log") { Self.loaded(world.mosyle.adminLog.state) }
        world.mosyle.tab = .attributes
        await eventually("attributes") { Self.loaded(world.mosyle.attributes.state) }
        #expect(world.mosyle.shown(world.mosyle.adminLog).map(\.title) == ["Updated a profile"], "the next source's scalar")
        #expect(!world.mosyle.csv(.adminLog).contains("CANARY") && !world.mosyle.csv(.attributes).contains("CANARY"))
        #expect(world.mosyle.note(.adminLog) == "Mosyle sent fields this version doesn't read, so they aren't shown or exported: action.")
        #expect(world.mosyle.note(.attributes) == "Mosyle sent fields this version doesn't read, so they aren't shown or exported: Source, source.")
        #expect(world.mosyle.shown(world.mosyle.attributes).map(\.note) == ["—"])
    }

    /// R3: a member with no UDID is never named as a device that has none.
    @Test func aMemberWithNoUDIDIsNoDevice() async throws {
        let world = try await World.make(mosyle: true)
        var noUDID = MosyleScreenTests.device("MAC1")
        noUDID["deviceudid"] = nil
        world.mosyleStub.add(devices: [noUDID], os: "mac")
        world.mosyleStub.add(deviceGroups: [["iddevicegroup": .string("G1"), "name": .string("Studio")]], os: "mac")
        world.mosyleStub.add(members: [("", true)], toGroup: "G1")
        world.mosyle.load()
        world.mosyle.tab = .deviceGroups
        await eventually("lists") { Self.loaded(world.mosyle.devices.state) && Self.loaded(world.mosyle.deviceGroups.state) }
        world.mosyle.selectedGroup = "G1"
        await eventually("members") { world.mosyle.members.readsFinished >= 1 }
        #expect(world.mosyle.memberRows.map(\.name) == ["A member with no UDID"])
        #expect(world.mosyle.memberRows.first?.device == nil && world.mosyle.memberNote == "1 member isn't in Mosyle's device list: shown by UDID.")
    }

    /// R4: a report's Export says why in the devices' words: a partial device read, or a list cut at the page cap.
    @Test func aReportsExportSaysWhyInTheDevicesWords() async throws {
        let failed = try await World.make(mosyle: true)
        failed.mosyleStub.add(devices: (0..<60).map { MosyleScreenTests.device(String(format: "MAC%03d", $0)) }, os: "mac")
        failed.mosyleStub.queue(500, for: "/v1/devices", page: 2)
        failed.mosyle.load()
        await eventually("failed") { if case .failed = failed.mosyle.devices.state { true } else { false } }
        for tab: MosyleModel.Tab in [.osVersions, .stale] {
            #expect(failed.mosyle.exportBlocked(tab) == "The list is partial: 50 devices were read before the error. Refresh, then export.", "\(tab)")
        }
        let cut = try await World.make(mosyle: true, mosylePageCap: 1)
        cut.mosyleStub.add(devices: (0..<60).map { MosyleScreenTests.device(String(format: "MAC%03d", $0)) }, os: "mac")
        cut.mosyle.load()
        await eventually("cut") { Self.loaded(cut.mosyle.devices.state) }
        for tab: MosyleModel.Tab in [.osVersions, .stale] {
            #expect(cut.mosyle.exportBlocked(tab) == cut.mosyle.reportNote && cut.mosyle.reportNote?.hasPrefix("Mosyle's device list stopped") == true)
        }
        let loading = try await World.make(mosyle: true)
        loading.mosyleStub.holdRequests(to: "/v1/devices", fromPage: 1)
        loading.mosyle.load()
        #expect(loading.mosyle.exportBlocked(.osVersions) == "The list is still loading.")
        loading.mosyleStub.release()
    }

    /// M35, M41: Device 360 over a cut list says the device may be past it; over a failed read, why, never a spinner.
    @Test func device360SaysWhyMosyleDoesntHaveTheDevice() async throws {
        let cut = try await World.make(mosyle: true, mosylePageCap: 1)
        cut.mosyleStub.add(devices: (0..<60).map { MosyleScreenTests.device(String(format: "MAC%03d", $0)) }, os: "mac")
        cut.detail.show("ADEV0000002")
        if case .reading = cut.detail.mosyleSide {} else { Issue.record("while read: \(cut.detail.mosyleSide)") }
        await eventually("cut") { Self.loaded(cut.mosyle.devices.state) }
        if case .notFound(let why) = cut.detail.mosyleSide {
            #expect(why == "Not among the 50 devices read before Mosyle's list stopped at the page limit.")
        } else { Issue.record("\(cut.detail.mosyleSide)") }
        let failed = try await World.make(mosyle: true)
        failed.mosyleStub.queue(500, for: "/v1/devices")
        failed.detail.show("ADEV0000002")
        await eventually("failed") { if case .failed = failed.mosyle.devices.state { true } else { false } }
        if case .failed(let why) = failed.detail.mosyleSide { #expect(why == "Mosyle's service failed (HTTP 500). Try again later.") }
        else { Issue.record("\(failed.detail.mosyleSide)") }
        #expect(failed.detail.mosyleReadAt == nil)
    }

    /// M36, M37: the dates from both sources carry the device's own audit events, and only its own.
    @Test func theDatesFromBothCarryOnlyThisDevicesAuditEvents() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyleStub.add(devices: [MosyleScreenTests.device("ADEV0000001"), MosyleScreenTests.device("ADEV0000002")], os: "mac")
        let when = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400))
        world.stubs["a"]!.add([Resource(type: "auditEvents", id: "E1", attributes: [
            "eventDateTime": .string(when), "type": .string("DEVICE_ASSIGNED_TO_SERVER"), "category": .string("DEVICE"),
            "subjectType": .string("DEVICE"), "subjectId": .string("ADEV0000001"), "outcome": .string("SUCCESS"),
            "eventDataPropertyKey": .string("deviceAssignedToServer"), "deviceAssignedToServer": .object([:]),
        ])])
        world.detail.show("ADEV0000001")
        await eventually("both halves") {
            world.detail.timelineReadsFinished >= 1 && { if case .found = world.detail.mosyleSide { true } else { false } }()
        }
        #expect(world.detail.bothTimeline.contains { $0.kind == "audit" && $0.label == "Device Assigned To Server \u{B7} SUCCESS" })
        #expect(world.detail.mosyleReadAt == nil || world.mosyle.devices.isWhole, "no age while the list is still read")
        await eventually("the whole list") { world.mosyle.devices.isWhole }
        #expect(world.detail.mosyleReadAt != nil)
        world.detail.show("ADEV0000002")
        #expect(!world.detail.bothTimeline.contains { $0.kind == "audit" }, "the last device's events")
        await eventually("its timeline") { world.detail.timelineReadsFinished >= 2 }
        #expect(!world.detail.bothTimeline.contains { $0.kind == "audit" })
    }

    /// M33, M34: a Refresh makes the report again from the new reads, Mosyle's and Apple's, even at the same counts; and the
    /// report says how old it is.
    @Test func aRefreshRemakesTheReportFromBothReads() async throws {
        let world = try await World.make(mosyle: true)
        world.mosyleStub.add(devices: [MosyleScreenTests.device("ADEV0000000")], os: "mac")
        world.reconciliation.load()
        await eventually("both") { world.devices.devicesReadWhole && world.mosyle.devices.isWhole }
        let first = try #require(world.reconciliation.readAt)
        #expect(world.reconciliation.report?.both.map(\.mosyleStatus) == [.string("enrolled")])
        // Apple's devices alone read again (Refresh on Devices): Mosyle's read, and every count but Apple's, unchanged.
        world.stubs["a"]!.add(devices: [World.device("ADEV", 9)])
        world.devices.load(force: true)
        await eventually("Apple again") { world.devices.devicesReadWhole && world.reconciliation.report != nil }
        #expect(world.reconciliation.report?.appleOnly.map(\.serial).contains("ADEV0000009") == true, "Apple's new read")
        // Mosyle's alone, at the same count: its device's status changed.
        var changed = MosyleScreenTests.device("ADEV0000000")
        changed["status"] = .string("pending")
        world.mosyleStub.add(devices: [changed], os: "ios")
        world.mosyle.load(force: true)
        await eventually("Mosyle again") { world.mosyle.devices.isWhole && world.reconciliation.report != nil }
        #expect(world.mosyle.devices.rows.count == 1)
        #expect(world.reconciliation.report?.both.first?.mosyleStatus == .string("pending"), "Mosyle's new read, the same count")
        #expect(try #require(world.reconciliation.readAt) >= first)
    }
}
