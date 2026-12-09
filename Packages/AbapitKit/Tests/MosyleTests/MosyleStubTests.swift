import Foundation
import JSONAPI
import Synchronization
import Testing
import TestSupport

/// The stub's own strictness (invariant 5): a stub that stops checking turns a live break into a green test, and
/// Phase 7a's review deleted its `accessToken` and JWT-expiry checks with every test still green.
@Suite("Mosyle stub")
struct MosyleStubTests {
    final class Now: Sendable {
        private let date = Mutex(Date())
        var value: Date { date.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
    }

    static func post(_ stub: MosyleStub, host: String = "businessapi.mosyle.com", path: String, headers: [String: String],
                     body: String) async throws -> (Int, String?) {
        var request = URLRequest(url: URL(string: "https://\(host)\(path)")!)
        request.httpMethod = "POST"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = Data(body.utf8)
        let (_, response) = try await stub.send(request, limit: 1 << 20)
        return (response.statusCode, response.value(forHTTPHeaderField: "Authorization"))
    }

    static func login(_ stub: MosyleStub, host: String = "businessapi.mosyle.com", token: String = "access-token",
                      password: String = "pw") async throws -> (Int, String?) {
        try await post(stub, host: host, path: "/v1/login", headers: ["accessToken": token],
                       body: #"{"email": "admin@example.com", "password": "\#(password)"}"#)
    }

    static func list(_ stub: MosyleStub, _ headers: [String: String]) async throws -> Int {
        try await post(stub, path: "/v1/devices", headers: headers, body: #"{"operation": "list", "options": {"os": "mac"}}"#).0
    }

    /// The entry's status of an HTTP 200 from the stub.
    static func status(_ stub: MosyleStub, path: String, headers: [String: String], body: String) async throws -> String? {
        var request = URLRequest(url: URL(string: "https://businessapi.mosyle.com\(path)")!)
        request.httpMethod = "POST"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = Data(body.utf8)
        let (data, response) = try await stub.send(request, limit: 1 << 20)
        #expect(response.statusCode == 200)
        let root = JSONValue.parse(String(decoding: data, as: UTF8.self))
        return root?["response"]?.array?.first?["status"]?.string ?? root?["response"]?["status"]?.string
    }

    /// The stub's answer, its HTTP status and its body as JSON.
    static func answer(_ stub: MosyleStub, host: String = "businessapi.mosyle.com", method: String = "POST", path: String,
                       headers: [String: String], body: String) async throws -> (Int, JSONValue?) {
        var request = URLRequest(url: URL(string: "https://\(host)\(path)")!)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = Data(body.utf8)
        let (data, response) = try await stub.send(request, limit: 1 << 20)
        return (response.statusCode, JSONValue.parse(String(decoding: data, as: UTF8.self)))
    }

    /// The entry of the stub's answer to a device list asking for `columns` (a JSON array), which must be a column refusal:
    /// HTTP 400, as the live list asking 33 columns was answered on 2026-11-19 (its body unseen; the code is assumed).
    static func refusal(_ stub: MosyleStub, _ jwt: String, _ columns: String) async throws -> JSONValue? {
        var request = URLRequest(url: URL(string: "https://businessapi.mosyle.com/v1/devices")!)
        request.httpMethod = "POST"
        request.setValue("access-token", forHTTPHeaderField: "accessToken")
        request.setValue(jwt, forHTTPHeaderField: "Authorization")
        request.httpBody = Data(#"{"operation": "list", "options": {"os": "mac", "specific_columns": \#(columns)}}"#.utf8)
        let (data, response) = try await stub.send(request, limit: 1 << 20)
        #expect(response.statusCode == 400)
        let root = JSONValue.parse(String(decoding: data, as: UTF8.self))
        #expect(root?["status"] == .string("OK"), "OK at the top on errors too")
        return root?["response"]?.array?.first
    }

    /// A refused column is answered as Mosyle's doc shows it, with HTTP 400 (both assumed: the doc gives no code, and the
    /// live 400's body was unseen): the names under `unknown_columns` (empty when the stub is told not to name them, as in
    /// the doc's own example), `status` `UNKNOWN_COLUMNS` and an `info` that names none. Any of the columns the doc doesn't
    /// list can be refused, and only when a test says so.
    @Test func aRefusedColumnIsAnsweredAsMosylesDocShows() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        let jwt = try #require(try await Self.login(stub).1)
        let named = try #require(try await Self.refusal(stub, jwt, #"["serial_number", "no_such_column", "imei"]"#))
        #expect(named == .object(["unknown_columns": .array([.string("no_such_column")]), "status": .string("UNKNOWN_COLUMNS"),
                                  "info": .string("Unknown columns")]))
        stub.lackColumns(["imei", "date_enroll"], named: false)
        let unnamed = try #require(try await Self.refusal(stub, jwt, #"["serial_number", "imei"]"#))
        #expect(unnamed == .object(["unknown_columns": .array([]), "status": .string("UNKNOWN_COLUMNS"), "info": .string("Unknown columns")]))
        stub.lackColumns(["imei", "date_enroll"])
        let listed = try #require(try await Self.refusal(stub, jwt, #"["date_enroll", "serial_number", "imei"]"#))
        #expect(listed["unknown_columns"] == .array([.string("date_enroll"), .string("imei")]), "every unknown column asked for, as asked")
        #expect(stub.columnRefusals == 3)
        #expect(MosyleStub.undocumentedColumns.isSubset(of: MosyleStub.deviceColumns) && MosyleStub.undocumentedColumns.count == 7)
        #expect(try await Self.status(stub, path: "/v1/devices", headers: ["accessToken": "access-token", "Authorization": jwt],
                                      body: #"{"operation": "list", "options": {"os": "mac", "specific_columns": ["date_checkin"]}}"#) == "DEVICES_NOTFOUND",
                "the control: one the test didn't name is taken")
    }

    /// The stub refuses `currentconsolemanageduser` by default as live Mosyle did on 2026-11-19 (read from the app's own log:
    /// HTTP 400, status `UNKNOWN_COLUMNS`, naming no column this app asked for; the body's `info` and `unknown_columns` were
    /// never seen, so the stub sends the doc's shape with an empty `unknown_columns`), however it is asked and whatever
    /// `lackColumns` names; the documented spelling, beside it, is taken.
    @Test func theColumnLiveMosyleRefusedIsRefusedByDefaultNamingNone() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        let jwt = try #require(try await Self.login(stub).1)
        let alone = try #require(try await Self.refusal(stub, jwt, #"["serial_number", "currentconsolemanageduser"]"#))
        #expect(alone == .object(["unknown_columns": .array([]), "status": .string("UNKNOWN_COLUMNS"), "info": .string("Unknown columns")]))
        stub.lackColumns(["imei"], named: true)
        let beside = try #require(try await Self.refusal(stub, jwt, #"["imei", "currentconsolemanageduser"]"#))
        #expect(beside["unknown_columns"] == .array([.string("imei")]), "it is never one of the names")
        #expect(stub.columnRefusals == 2)
        #expect(try await Self.status(stub, path: "/v1/devices", headers: ["accessToken": "access-token", "Authorization": jwt],
                                      body: #"{"operation": "list", "options": {"os": "mac", "specific_columns": ["CurrentConsoleManagedUser"]}}"#) == "DEVICES_NOTFOUND",
                "the documented spelling is taken")
        #expect(MosyleStub.refusedLive == "currentconsolemanageduser")
    }

    @Test func aReadNeedsTheAccessTokenAndALiveJWTOfThisHost() async throws {
        let now = Now()
        let stub = MosyleStub(now: { now.value })
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw", logsToken: "logs-token"))
        stub.jwtLifetime(3600)
        let (status, bearer) = try await Self.login(stub)
        let jwt = try #require(bearer)
        #expect(status == 200 && jwt.hasPrefix("Bearer "))
        #expect(try await Self.list(stub, ["accessToken": "access-token", "Authorization": jwt]) == 200, "the control")
        #expect(try await Self.list(stub, ["Authorization": jwt]) == 401, "no accessToken")
        #expect(try await Self.list(stub, ["accessToken": "logs-token", "Authorization": jwt]) == 401, "another accessToken")
        #expect(try await Self.list(stub, ["accessToken": "access-token", "Authorization": jwt + "x"]) == 401, "a JWT it never issued")
        #expect(try await Self.list(stub, ["accessToken": "access-token"]) == 401, "no JWT")
        let logs = try #require(try await Self.login(stub, host: "businessapilogs.mosyle.com", token: "logs-token").1)
        #expect(try await Self.list(stub, ["accessToken": "access-token", "Authorization": logs]) == 401, "the Logs Stream's JWT")
        now.advance(3601)
        #expect(try await Self.list(stub, ["accessToken": "access-token", "Authorization": jwt]) == 401, "an expired JWT")
    }

    @Test func aLoginNeedsItsHostsTokenAndTheAdminsPassword() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw", logsToken: "logs-token"))
        #expect(try await Self.login(stub).0 == 200)
        #expect(try await Self.login(stub, password: "other").0 == 401)
        #expect(try await Self.login(stub, token: "logs-token").0 == 401, "the Logs Stream's token on the business host")
        #expect(try await Self.login(stub, host: "businessapilogs.mosyle.com").0 == 401, "the business token on the Logs host")
        #expect(try await Self.login(stub, host: "businessapilogs.mosyle.com", token: "logs-token").0 == 200)
        #expect(stub.logins == 2)
        let noLogs = MosyleStub()
        noLogs.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        #expect(try await Self.login(noLogs, host: "businessapilogs.mosyle.com", token: "").0 == 401, "no Logs Stream token, no login")
    }

    /// The stub's other refusals (Phase 7a's verification: deleting each survived): a login with another admin's
    /// email, a query string (Mosyle reads take a body), a device or device-group list without `os` or with an empty
    /// one (plan §6.3: `MISSING_DATA`; round 3: the empty one was never sent), and a column name that isn't a string.
    @Test func theStubRefusesWhatMosyleRefuses() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        let other = try await Self.post(stub, path: "/v1/login", headers: ["accessToken": "access-token"],
                                        body: #"{"email": "other@example.com", "password": "pw"}"#)
        #expect(other.0 == 401 && other.1 == nil, "another admin's email")
        let jwt = try #require(try await Self.login(stub).1)
        let auth = ["accessToken": "access-token", "Authorization": jwt]
        var query = URLRequest(url: URL(string: "https://businessapi.mosyle.com/v1/devices?operation=list")!)
        query.httpMethod = "POST"
        for (name, value) in auth { query.setValue(value, forHTTPHeaderField: name) }
        query.httpBody = Data(#"{"operation": "list", "options": {"os": "mac"}}"#.utf8)
        await #expect(throws: MosyleStub.StubFailure.self, "a query string") { _ = try await stub.send(query, limit: 1 << 20) }
        #expect(try await Self.status(stub, path: "/v1/devices", headers: auth, body: #"{"operation": "list", "options": {}}"#) == "MISSING_DATA")
        #expect(try await Self.status(stub, path: "/v1/devices", headers: auth, body: #"{"operation": "list", "options": {"os": ""}}"#) == "MISSING_DATA")
        // A device group list without `os`: HTTP 400, `MISSING_DATA` in an object response, as live Mosyle answered it.
        let missing = JSONValue.parse(#"{"status": "OK", "response": {"status": "MISSING_DATA", "info": "Missing os"}}"#)
        for options in [#"{"page": 1}"#, #"{"os": "", "page": 1}"#] {
            let answer = try await Self.answer(stub, path: "/v1/devicegroups", headers: auth,
                                               body: #"{"operation": "list_devicegroup", "options": \#(options)}"#)
            #expect(answer.0 == 400 && answer.1 == missing, "device groups, options \(options)")
        }
        #expect(try await Self.refusal(stub, jwt, #"[1]"#)?["status"] == .string("UNKNOWN_COLUMNS"), "a column name that isn't a string")
        #expect(stub.columnRefusals == 1)
        #expect(try await Self.status(stub, path: "/v1/devices", headers: auth,
                                      body: #"{"operation": "list", "options": {"os": "mac", "specific_columns": ["serial_number"]}}"#) == "DEVICES_NOTFOUND",
                "the control")
    }

    /// Step 3's reads, as their sources shape them (the review of step 3, mutant M44: a stub that also took `os` inside
    /// `options` survived): the attributes' `os` beside the operation, never in `options`; a group's id; the compliance
    /// filter's two values only; the admin log's dates.
    @Test func theStubRefusesStep3sReadsAsMosyleWould() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        let jwt = try #require(try await Self.login(stub).1)
        let auth = ["accessToken": "access-token", "Authorization": jwt]
        #expect(try await Self.status(stub, path: "/v1/devices", headers: auth,
                                      body: #"{"operation": "list_custom_device_attributes", "options": {"os": "mac"}}"#) == "MISSING_DATA")
        #expect(try await Self.status(stub, path: "/v1/devices", headers: auth,
                                      body: #"{"operation": "list_custom_device_attributes", "os": "mac"}"#) == "OK", "the control: the doc's answer carries a status OK")
        #expect(try await Self.status(stub, path: "/v1/devicegroups", headers: auth, body: #"{"operation": "get_info", "options": {}}"#) == "MISSING_DATA")
        await #expect(throws: MosyleStub.StubFailure.self, "an unknown compliance value") {
            _ = try await Self.post(stub, path: "/v1/devicegroups", headers: auth,
                                    body: #"{"operation": "get_info", "options": {"iddevicegroup": "1", "security_compliance_status": "partial"}}"#)
        }
        await #expect(throws: MosyleStub.StubFailure.self, "no dates") {
            _ = try await Self.post(stub, path: "/v1/adminlogs", headers: auth, body: #"{}"#)
        }
        await #expect(throws: MosyleStub.StubFailure.self, "a date that isn't a timestamp") {
            _ = try await Self.post(stub, path: "/v1/adminlogs", headers: auth,
                                    body: #"{"filter_options": {"start_date": "2025-12-01", "end_date": "2025-12-07"}}"#)
        }
        await #expect(throws: MosyleStub.StubFailure.self, "timestamps as numbers: the contract row sends strings") {
            _ = try await Self.post(stub, path: "/v1/adminlogs", headers: auth,
                                    body: #"{"filter_options": {"start_date": 1765000000, "end_date": 1765090000}}"#)
        }
        await #expect(throws: MosyleStub.StubFailure.self, "a page that is no number") {
            _ = try await Self.post(stub, path: "/v1/adminlogs", headers: auth,
                                    body: #"{"page": "two", "filter_options": {"start_date": "1765000000", "end_date": "1765090000"}}"#)
        }
        // The control, the request the contract row shapes; its answer carries the row's keys, `rows` as a string.
        stub.add(adminLogs: (0..<60).map { ["action_date": .string("2025-12-06"), "action": .string("Action \($0)")] })
        func logs(_ body: String) async throws -> JSONValue? {
            var request = URLRequest(url: URL(string: "https://businessapi.mosyle.com/v1/adminlogs")!)
            request.httpMethod = "POST"
            for (name, value) in auth { request.setValue(value, forHTTPHeaderField: name) }
            request.httpBody = Data(body.utf8)
            return JSONValue.parse(String(decoding: try await stub.send(request, limit: 1 << 20).0, as: UTF8.self))?["response"]?.array?.first
        }
        let first = try #require(try await logs(#"{"page": "1", "filter_options": {"start_date": "1765000000", "end_date": "1765090000"}}"#))
        #expect(first["logs"]?.array?.count == 50 && first["rows"] == .string("60") && first["page_size"] == .number("50") && first["page"] == .number("1"))
        let second = try #require(try await logs(#"{"page": 2, "filter_options": {"start_date": "1765000000", "end_date": "1765090000"}}"#))
        #expect(second["logs"]?.array?.count == 10 && second["page"] == .number("2"))
        let none = try #require(try await logs(#"{"filter_options": {"start_date": "1764892800", "end_date": "1764979199"}}"#))
        #expect(none["logs"] == .array([]) && none["rows"] == .string("0"), "the day before, to its last second: 2025-12-05")
    }

    /// A device list with `specific_columns` answers those columns only, and one without answers every column: the
    /// client's own trimming is held elsewhere (`theDeviceColumnsAreTheAdapters`), the stub's here (round 3: a stub
    /// that answered every column whatever was asked survived).
    @Test func aDeviceListAnswersTheColumnsAsked() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        stub.add(devices: [["serial_number": .string("S1"), "device_name": .string("Mac"), "osversion": .string("27.0"),
                            "activation_bypass": .string("CODE")]], os: "mac")
        let jwt = try #require(try await Self.login(stub).1)
        func rows(_ options: String) async throws -> [JSONObject] {
            var request = URLRequest(url: URL(string: "https://businessapi.mosyle.com/v1/devices")!)
            request.httpMethod = "POST"
            request.setValue("access-token", forHTTPHeaderField: "accessToken")
            request.setValue(jwt, forHTTPHeaderField: "Authorization")
            request.httpBody = Data(#"{"operation": "list", "options": \#(options)}"#.utf8)
            let (data, _) = try await stub.send(request, limit: 1 << 20)
            return JSONValue.parse(String(decoding: data, as: UTF8.self))?["response"]?.array?.first?["devices"]?.array?.compactMap(\.object) ?? []
        }
        let asked = try await rows(#"{"os": "mac", "specific_columns": ["serial_number", "device_name"]}"#)
        #expect(asked.map { Set($0.keys) } == [["serial_number", "device_name"]])
        let every = try await rows(#"{"os": "mac"}"#)
        #expect(every.map { Set($0.keys) } == [["serial_number", "device_name", "osversion", "activation_bypass"]])
    }

    /// The Logs Stream's host takes only its own login, as the business host does, before it leaves the read itself
    /// to Phase 7b: a request it reaches carried the Logs token and a live Logs JWT.
    @Test func theLogsHostTakesOnlyItsOwnLogin() async throws {
        let now = Now()
        let stub = MosyleStub(now: { now.value })
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw", logsToken: "logs-token"))
        stub.jwtLifetime(3600)
        let logs = try #require(try await Self.login(stub, host: "businessapilogs.mosyle.com", token: "logs-token").1)
        let business = try #require(try await Self.login(stub).1)
        func read(_ headers: [String: String]) async throws -> Int {
            try await Self.post(stub, host: "businessapilogs.mosyle.com", path: "/v1/logsstream", headers: headers,
                                body: #"{"LogType": ["dns"], "page": 1}"#).0
        }
        await #expect(throws: MosyleStub.StubFailure.self, "the control: reached, and left to Phase 7b") {
            _ = try await read(["accessToken": "logs-token", "Authorization": logs])
        }
        #expect(try await read(["accessToken": "access-token", "Authorization": logs]) == 401, "the business token")
        #expect(try await read(["accessToken": "logs-token", "Authorization": business]) == 401, "the business JWT")
        #expect(try await read(["accessToken": "logs-token"]) == 401, "no JWT")
        #expect(try await read(["Authorization": logs]) == 401, "no token")
        now.advance(3601)
        #expect(try await read(["accessToken": "logs-token", "Authorization": logs]) == 401, "an expired JWT")
    }

    /// Every answer the stub gives follows its read's row in `Contracts/mosyle/operations.json`, or is the stub's own
    /// choice where no row shows it (assumed, check live: docs/domains/mosyle.md), pinned here so it can't drift silently.
    /// Info texts beside an end status are the stub's own, never Mosyle's words.
    @Test func everyAnswerIsTheContractsOrAPinnedAssumption() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw", logsToken: "logs-token"))
        let logsHost = "businessapilogs.mosyle.com"

        // Recorded or documented, though no contract row holds them: the login's keys (Postman, the doc), a non-POST's
        // 405 and the Logs Stream host's 401 (recorded 2026-10-16); the business host's 401 (plan §3.5).
        let login = try await Self.answer(stub, path: "/v1/login", headers: ["accessToken": "access-token"],
                                          body: #"{"email": "admin@example.com", "password": "pw"}"#)
        #expect(login.0 == 200 && login.1 == JSONValue.parse(#"{"UserID": "7301", "email": "admin@example.com"}"#), "the login's body")
        let get = try await Self.answer(stub, method: "GET", path: "/v1/devices", headers: [:], body: "{}")
        #expect(get.0 == 405 && get.1 == JSONValue.parse(#"{"status": 405, "message": "INVALID_METHOD"}"#), "the 405's body")
        let refused = try await Self.answer(stub, path: "/v1/devices", headers: [:], body: #"{"operation": "list", "options": {"os": "mac"}}"#)
        #expect(refused.0 == 401 && refused.1 == JSONValue.parse(#"{"error": "Unauthorized"}"#), "the business host's 401")
        let businessLogin = try await Self.answer(stub, path: "/v1/login", headers: [:], body: "{}")
        #expect(businessLogin.0 == 401 && businessLogin.1 == JSONValue.parse(#"{"error": "Invalid credentials"}"#), "a refused login, business host")
        let logsRead = try await Self.answer(stub, host: logsHost, path: "/v1/logsstream", headers: [:], body: #"{"LogType": ["dns"], "page": 1}"#)
        #expect(logsRead.0 == 401 && logsRead.1 == JSONValue.parse(#"{"status": "Unauthorized", "response": {"error": "Unauthorized"}}"#),
                "the Logs Stream host's 401")
        let logsLogin = try await Self.answer(stub, host: logsHost, path: "/v1/login", headers: [:], body: "{}")
        #expect(logsLogin.0 == 401 && logsLogin.1 == JSONValue.parse(#"{"status": "Unauthorized", "response": {"error": "Invalid credentials"}}"#),
                "a refused login, Logs Stream host")

        let jwt = try #require(try await Self.login(stub).1)
        let auth = ["accessToken": "access-token", "Authorization": jwt]
        func entry(_ path: String, _ body: String) async throws -> JSONValue? {
            let answer = try await Self.answer(stub, path: path, headers: auth, body: body)
            #expect(answer.0 == 200, "\(path) \(body)")
            return answer.1?["response"]?.array?.first ?? answer.1?["response"]
        }

        // The user groups' row: USERGROUP_NOTFOUND when none is found; past the last page as well (assumed); the switch.
        let groups = #"{"operation": "list_usergroup", "options": {"page": 1}}"#
        let notFound = JSONValue.parse(#"{"status": "USERGROUP_NOTFOUND", "info": "\#(MosyleStub.noneFound)"}"#)
        #expect(try await entry("/v1/usergroups", groups) == notFound, "no user groups")
        stub.add(userGroups: [["idusergroup": .string("UG-1"), "name": .string("Pinecone")]])
        let one = try #require(try await entry("/v1/usergroups", groups))
        #expect(one == JSONValue.parse(#"{"usergroups": [{"idusergroup": "UG-1", "name": "Pinecone"}], "rows": 1, "page": 1, "page_size": 50}"#),
                "the row's keys: rows, page, page_size")
        #expect(try await entry("/v1/usergroups", #"{"operation": "list_usergroup", "options": {"page": 2}}"#) == notFound, "past the last page")
        stub.endListsWithAnEmptyList(for: "/v1/usergroups")
        #expect(try await entry("/v1/usergroups", #"{"operation": "list_usergroup", "options": {"page": 2}}"#)?["usergroups"] == .array([]))

        // Users: the row's keys; past the end an empty list (assumed).
        stub.add(users: [["iduser": .string("U-1")]])
        #expect(try await entry("/v1/users", #"{"operation": "list_users", "options": {"page": 1}}"#)
                == JSONValue.parse(#"{"users": [{"iduser": "U-1"}], "rows": 1, "page": 1, "page_size": 50}"#))
        #expect(try await entry("/v1/users", #"{"operation": "list_users", "options": {"page": 2}}"#)?["users"] == .array([]), "past the end")

        // Device groups: an object response with the row's keys; any non-empty os (assumed: the row lists none).
        stub.add(deviceGroups: [["id": .string("7"), "name": .string("Hazel")]], os: "watchos")
        #expect(try await entry("/v1/devicegroups", #"{"operation": "list_devicegroup", "options": {"os": "watchos", "page": 1}}"#)
                == JSONValue.parse(#"{"devicegroups": [{"id": "7", "name": "Hazel"}], "rows_count": 1, "page_size": 50, "page": 1}"#))
        // Past their end an empty list (assumed, as for users), or the status a test sets, with the stub's own text.
        let past = #"{"operation": "list_devicegroup", "options": {"os": "watchos", "page": 2}}"#
        #expect(try await entry("/v1/devicegroups", past)?["devicegroups"] == .array([]))
        stub.endLists(with: "DEVICEGROUPS_NOTFOUND", for: "/v1/devicegroups")
        #expect(try await entry("/v1/devicegroups", past) == JSONValue.parse(#"{"status": "DEVICEGROUPS_NOTFOUND", "info": "\#(MosyleStub.noneFound)"}"#))
        // get_info without its id: MISSING_DATA as an object (its row), HTTP 200 (assumed).
        let info = try await Self.answer(stub, path: "/v1/devicegroups", headers: auth, body: #"{"operation": "get_info", "options": {}}"#)
        #expect(info.0 == 200 && info.1 == JSONValue.parse(#"{"status": "OK", "response": {"status": "MISSING_DATA", "info": "Missing iddevicegroup"}}"#))

        // The device list past its end: DEVICES_NOTFOUND with the stub's own text.
        #expect(try await entry("/v1/devices", #"{"operation": "list", "options": {"os": "mac"}}"#)
                == JSONValue.parse(#"{"status": "DEVICES_NOTFOUND", "info": "\#(MosyleStub.noneFound)"}"#))
        // Custom attributes on a platform with none: an empty `info` (assumed).
        #expect(try await entry("/v1/devices", #"{"operation": "list_custom_device_attributes", "os": "tvos"}"#)
                == JSONValue.parse(#"{"status": "OK", "info": []}"#))

        // `os`: the device list and the custom attributes take only their rows' four values.
        #expect(MosyleStub.platforms == ["ios", "mac", "tvos", "visionos"])
        for os in ["macos", "watchos", "MAC"] {
            await #expect(throws: MosyleStub.StubFailure.self, "devices \(os)") {
                _ = try await Self.answer(stub, path: "/v1/devices", headers: auth, body: #"{"operation": "list", "options": {"os": "\#(os)"}}"#)
            }
            await #expect(throws: MosyleStub.StubFailure.self, "custom attributes \(os)") {
                _ = try await Self.answer(stub, path: "/v1/devices", headers: auth, body: #"{"operation": "list_custom_device_attributes", "os": "\#(os)"}"#)
            }
        }
        for os in MosyleStub.platforms.sorted() {
            #expect(try await entry("/v1/devices", #"{"operation": "list", "options": {"os": "\#(os)"}}"#)?["status"] == .string("DEVICES_NOTFOUND"), "the control: \(os)")
            #expect(try await entry("/v1/devices", #"{"operation": "list_custom_device_attributes", "os": "\#(os)"}"#)?["status"] == .string("OK"), "the control: \(os)")
        }
    }

    /// `rows` beside a page: the overall total by default (assumed: no source says which count it is), the page's own
    /// count after `rowsArePageCounts()`, whatever the page size (`honourPageSize()` composes with it).
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func rowsIsTheTotalOrThePagesCount(pageCounts: Bool, honoured: Bool) async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        stub.add(users: (0..<100).map { ["iduser": .string("U\($0)")] })
        stub.add(deviceGroups: (0..<100).map { ["id": .string("DG\($0)")] }, os: "mac")
        if pageCounts { stub.rowsArePageCounts() }
        if honoured { stub.honourPageSize() }
        let jwt = try #require(try await Self.login(stub).1)
        let auth = ["accessToken": "access-token", "Authorization": jwt]
        var users: [JSONValue?] = [], groups: [JSONValue?] = []
        for page in 1...4 {
            let options = #""page": \#(page), "page_size": 40"#
            users.append(try await Self.answer(stub, path: "/v1/users", headers: auth,
                                               body: #"{"operation": "list_users", "options": {\#(options)}}"#).1?["response"]?.array?.first?["rows"])
            groups.append(try await Self.answer(stub, path: "/v1/devicegroups", headers: auth,
                                                body: #"{"operation": "list_devicegroup", "options": {"os": "mac", \#(options)}}"#).1?["response"]?["rows_count"])
        }
        let counts = pageCounts ? (honoured ? ["40", "40", "20", "0"] : ["50", "50", "0", "0"]) : ["100", "100", "100", "100"]
        #expect(users == counts.map { .number($0) } && groups == counts.map { .number($0) }, "pageCounts \(pageCounts), honoured \(honoured)")
    }

    /// A column the stub's Mosyle lacks is refused, whoever asks.
    @Test func aColumnMosyleLacksIsRefused() async throws {
        let stub = MosyleStub()
        stub.register(.init(accessToken: "access-token", email: "admin@example.com", password: "pw"))
        let jwt = try #require(try await Self.login(stub).1)
        let (status, _) = try await Self.post(stub, path: "/v1/devices", headers: ["accessToken": "access-token", "Authorization": jwt],
                                              body: #"{"operation": "list", "options": {"os": "mac", "specific_columns": ["no_such_column"]}}"#)
        #expect(status == 400 && stub.columnRefusals == 1)
    }
}
