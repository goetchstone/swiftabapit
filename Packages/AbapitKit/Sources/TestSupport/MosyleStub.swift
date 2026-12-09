#if DEBUG
import Foundation
import HTTPCore
import JSONAPI
import MosyleModels
import Synchronization
import Vault
import Wire

/// A strict stand-in for Mosyle Business and its login (plan §3.5, invariant 5). An unhandled request throws
/// `StubFailure.unhandled`. Each answer follows its read's row in `Contracts/mosyle/operations.json`, or, for the login and
/// the HTTP errors (no row holds them), the source named below; where none shows it, it is the stub's own choice,
/// marked "assumed (check live)" here and listed in docs/domains/mosyle.md, and
/// `MosyleStubTests.everyAnswerIsTheContractsOrAPinnedAssumption` holds it so it can't drift silently. Info texts are the
/// stub's own ("none found"), never Mosyle's: the client matches status codes, not words.
///
/// - Every request is a POST with a JSON body. Anything else is 405 `{"status": 405, "message": "INVALID_METHOD"}`, the
///   shape recorded without credentials on 2026-10-16 from a GET on the Logs Stream host (the business host's is
///   assumed the same, check live).
/// - `/v1/login` takes the `accessToken` header and `{email, password}`; the JWT comes back in the response's
///   `Authorization` header, with PHP's fixed `Expires: Thu, 19 Nov 1981 08:52:00 GMT` beside it. The Logs Stream
///   host logs in the same way with its own token, and each host takes only its own JWTs. The login's body is
///   `{UserID, email}`, the keys Mosyle's Postman collection and its in-console doc show (the doc for the Logs Stream's
///   login): an invented id, and the email the request sent.
/// - Every other request needs both `accessToken` and `Authorization: Bearer <jwt>` of a live login on its host, else
///   401: `{"error": …}` on the business host (plan §3.5), and on the Logs Stream host its own shape,
///   `{"status": "Unauthorized", "response": {"error": …}}`, recorded without credentials on 2026-10-16. A Logs Stream
///   read that has both is unhandled: the read itself arrives with LogsDrain (7b).
/// - These three bodies have sources but no contract row: `Contracts/mosyle/operations.json` holds reads only, and a
///   section for the login and the HTTP errors would need a schema that is the operator's call.
/// - Lists page at **50 rows whatever `page_size` asks**, the harder case: whether Mosyle honours a `page_size` of 500
///   is not settled (no response was recorded either way), and the client never stops on a short page (defect 2).
///   `honourPageSize()` makes the stub page at the size asked. `rows` (`rows_count` for device groups, as their row
///   names it) is the overall total (assumed, check live: no source says which count it is); `rowsArePageCounts()`
///   makes it the page's own count. Devices need `os` (else `MISSING_DATA`), refuse a column not in
///   `deviceColumns` or told to `lackColumns` (HTTP 400, `UNKNOWN_COLUMNS`: see `devices`), answer `DEVICES_NOTFOUND`
///   past the end, and return only `specific_columns` when given. Device groups answer with an object, not a list.
/// - `os`: the device list and the custom attributes take only `platforms`, the values their rows list; anything else is
///   unhandled. The device groups' row lists none, so any non-empty `os` is taken there (assumed, check live). A device
///   group list without `os` is HTTP 400 `MISSING_DATA` in an object response, as live Mosyle answered it (its row).
/// - The user-group list answers `USERGROUP_NOTFOUND` where it has nothing to send (its row; past the last page as well
///   is assumed, check live); `endListsWithAnEmptyList` is the switch for an empty list there.
/// - The top-level `"status": "OK"` is sent on errors too, as Mosyle does.
public final class MosyleStub: Transport, Sendable {
    public struct Account: Sendable {
        public let accessToken: String
        public let email: String
        public let password: String
        /// The Logs Stream's own access token (a second service, its own login: abapit's `_logs_login`).
        public let logsToken: String?

        public init(accessToken: String, email: String, password: String, logsToken: String? = nil) {
            self.accessToken = accessToken
            self.email = email
            self.password = password
            self.logsToken = logsToken
        }
    }

    public enum StubFailure: Error, Equatable, Sendable {
        case unhandled(String)
    }

    /// The page size the stub answers with unless `honourPageSize()` is on; whether Mosyle honours `page_size` is open.
    public static let serverPageSize = 50
    /// The `os` values the contract rows list for the device list and the custom attributes; anything else is unhandled
    /// there, so a misspelt platform fails the test. Written out here, not taken from the client.
    public static let platforms: Set<String> = ["ios", "mac", "tvos", "visionos"]
    /// The stub's own info text beside an end-of-list status (not Mosyle's words: the client matches the status only).
    public static let noneFound = "none found"
    /// The device columns this Mosyle has, written out here and not taken from the adapter, so that a column the
    /// client asks for and Mosyle lacks is refused rather than agreed with (Phase 7a review H3: the stub's columns
    /// were the adapter's, so `UNKNOWN_COLUMNS` could never fire). The names: the device-list fields abapit's
    /// `mosyle.py` read at the parity pin (`_FIELD_MAP`, `_DATE_MAP`, `os` and `device_type` for the family), the
    /// Activation Lock bypass codes (plan §2.3 defect 1), and the lost-mode location (plan §2.2). abapit read these
    /// from responses and never sent `specific_columns`. Mosyle's in-console doc lists all but `undocumentedColumns` as
    /// `specific_columns` names; whether Mosyle takes those is a named live check
    /// (docs/domains/mosyle.md). This Mosyle takes every one unless a test says otherwise (`lackColumns`): assumed.
    public static let deviceColumns: Set<String> = [
        "serial_number", "deviceudid", "device_name", "device_model", "device_model_name", "model_name", "osversion", "status",
        "enrollment_type", "ManagementStatus", "userid", "useremail", "username", "CurrentConsoleManagedUser",
        "currentconsolemanageduser", "battery", "total_disk", "available_disk", "is_supervised", "lostmode_status", "asset_tag",
        "imei", "meid", "wifi_mac_address", "bluetooth_mac_address", "ethernet_mac_address",
        "date_last_beat", "date_last_push", "date_enroll", "date_checkin", "date_app_info",
        "os", "device_type",
        "activation_bypass", "activation_bypass_mdm",
        "latitude", "longitude",
    ]
    /// The columns above that Mosyle's in-console doc doesn't list as `specific_columns` names (six came from third-party
    /// research, and the doc lists `activation_bypass` but not `activation_bypass_mdm`). Written out
    /// here, not taken from the client. Which of them the real Mosyle takes is unknown: a test makes this one refuse any
    /// of them with `lackColumns`.
    public static let undocumentedColumns: Set<String> = [
        "enrollment_type", "currentconsolemanageduser", "imei", "meid", "date_enroll", "date_checkin", "activation_bypass_mdm",
    ]

    /// The one column the real Mosyle refused live (2026-11-19), whichever list asks for it: refused with the status and HTTP code as
    /// seen (the body shape is assumed: Mosyle's doc example), naming none, as `lackColumns(_:named: false)` does. Written out here, not taken from the client.
    public static let refusedLive = "currentconsolemanageduser"

    private struct Queued {
        let path: String
        let host: APIHost?
        let page: Int?
        let status: Int
        let headers: [String: String]
        let body: String?
        /// Requests it lets by first, each answered as usual.
        var skipping: Int
    }

    private struct State {
        var account: Account?
        var jwts: [String: (expires: Date, host: APIHost)] = [:]
        var devices: [String: [JSONObject]] = [:]
        var users: [JSONObject] = []
        var userGroups: [JSONObject] = []
        var deviceGroups: [String: [JSONObject]] = [:]
        var groupMembers: [String: [(udid: String, compliant: Bool)]] = [:]
        var customAttributes: [String: [JSONObject]] = [:]
        var adminLogs: [JSONObject] = []
        var queued: [Queued] = []
        var envelopeFailures: [(path: String, status: String)] = []
        var endOfList: [String: String] = ["/v1/usergroups": "USERGROUP_NOTFOUND"]
        var rowsArePageCounts = false
        var lacking: Set<String> = []
        var namesLacking = true
        var columnRefusals = 0
        var requests: [String] = []
        var bodies: [JSONObject] = []
        var logins = 0
        var jwtLifetime: TimeInterval = 24 * 3600
        var jwtExpClaim: JSONValue?
        var revoked = false
        var expireOnce = false
        var transportFailures = 0
        var ignoresPage = false
        var honoursPageSize = false
        var wrapsPages = false
        var ignoresColumns = false
        var hold: (path: String, fromPage: Int, skipping: Int)?
        var holdLimit: Int?
        var released = false
        var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
        var waiters = 0
        var woken: Set<Int> = []
    }

    private let state = Mutex(State())
    private let now: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    // MARK: arranging

    public func register(_ account: Account) { state.withLock { $0.account = account } }
    /// Raw device records for one platform, as Mosyle keeps them (every column).
    public func add(devices: [JSONObject], os: String) { state.withLock { $0.devices[os, default: []] += devices } }
    public func add(users: [JSONObject]) { state.withLock { $0.users += users } }
    public func add(userGroups: [JSONObject]) { state.withLock { $0.userGroups += userGroups } }
    public func add(deviceGroups: [JSONObject], os: String) { state.withLock { $0.deviceGroups[os, default: []] += deviceGroups } }
    /// A device group's members (`get_info`), by the group's id as Mosyle lists it, each compliant or not.
    public func add(members: [(udid: String, compliant: Bool)], toGroup id: String) { state.withLock { $0.groupMembers[id, default: []] += members } }
    /// Custom device attributes for one platform, as Mosyle keeps them, answered under `info` beside a status `OK`
    /// (Mosyle's own doc: Contracts/mosyle/operations.json).
    public func add(customAttributes: [JSONObject], os: String) { state.withLock { $0.customAttributes[os, default: []] += customAttributes } }
    /// Admin-log entries as Mosyle's doc shows one (`action`, `details`, `username`, `action_date`, `ip`): the day in its
    /// `action_date` (`YYYY-MM-DD`) is compared with the UTC days of the filter's two timestamps (assumed, check live).
    public func add(adminLogs: [JSONObject]) { state.withLock { $0.adminLogs += adminLogs } }
    /// The next request to `path` (on `host`, for page `page`, when given) answers `status`, with `body` (by default
    /// what Mosyle sends for that status: `INVALID_METHOD` for 405, `{"error": …}` otherwise) and `headers`. It
    /// answers before any credential check, the login included: a 429 with `Retry-After`, a 500, a 403, a login
    /// without a token, or a malformed 200 (`{}`, a string `response`, HTML). With `skipping`, that many such requests
    /// are answered as usual first (one answer for the third of three requests to one page).
    public func queue(_ status: Int, for path: String, host: APIHost? = nil, page: Int? = nil, headers: [String: String] = [:],
                      body: String? = nil, skipping: Int = 0) {
        state.withLock {
            $0.queued.append(Queued(path: path, host: host, page: page, status: status, headers: headers, body: body, skipping: skipping))
        }
    }
    /// The next request to `path` answers HTTP 200 with this status in its entry (`UNKNOWN_COLUMNS`, a new code).
    public func failEnvelope(_ status: String, for path: String) { state.withLock { $0.envelopeFailures.append((path, status)) } }
    /// Past its last row, the list at `path` answers this status instead of an empty list (`USERGROUP_NOTFOUND`, …).
    /// Which one each list sends is unconfirmed (docs/domains/mosyle.md); the device list always answers
    /// `DEVICES_NOTFOUND` (abapit's recorded envelope).
    public func endLists(with status: String, for path: String) { state.withLock { $0.endOfList[path] = status } }
    /// Past its last row, the list at `path` answers an empty list (the user-group list's default is its row's
    /// `USERGROUP_NOTFOUND`; no source shows an empty list there).
    public func endListsWithAnEmptyList(for path: String) { state.withLock { $0.endOfList[path] = nil } }
    /// A tenant whose `rows` (and `rows_count`) is the count of the rows on the page, not the overall total: the other
    /// reading no source rules out.
    public func rowsArePageCounts() { state.withLock { $0.rowsArePageCounts = true } }
    /// This Mosyle lacks these device columns: asking for one is refused (`devices`), its `unknown_columns` naming every
    /// unknown column asked for, or (`named: false`) empty, as in the example of Mosyle's doc.
    public func lackColumns(_ names: Set<String>, named: Bool = true) {
        state.withLock {
            $0.lacking = names
            $0.namesLacking = named
        }
    }
    /// Every request but the login answers 401, as a token restricted to other IP addresses: logging in again doesn't help.
    public func revoke() { state.withLock { $0.revoked = true } }
    /// Every JWT issued so far is refused once: a login that expired early.
    public func expireLoginsOnce() { state.withLock { $0.expireOnce = true } }
    /// The next `count` requests fail before reaching "Mosyle".
    public func failTransport(_ count: Int) { state.withLock { $0.transportFailures = count } }
    /// JWTs from now on live this long, and carry this `exp` claim (nil: none; the default is the real expiry).
    public func jwtLifetime(_ seconds: TimeInterval, exp: JSONValue? = nil) {
        state.withLock {
            $0.jwtLifetime = seconds
            $0.jwtExpClaim = exp
        }
    }
    /// A tenant that answers every page with the first page's rows.
    public func ignorePaging() { state.withLock { $0.ignoresPage = true } }
    /// A tenant that honours `page_size` on the lists that take it: pages are the size asked, not 50 (default off).
    public func honourPageSize() { state.withLock { $0.honoursPageSize = true } }
    /// A tenant that serves its pages again past its end: with 60 rows, page 3 is page 1 (Phase 7a review L2).
    public func wrapPages() { state.withLock { $0.wrapsPages = true } }
    /// A tenant that sends every column, `specific_columns` or not.
    public func ignoreColumns() { state.withLock { $0.ignoresColumns = true } }
    /// A slow tenant: requests to `path` for page `fromPage` on wait until `release()` (or 5 s, so a walk that never
    /// lets the test release fails the test instead of hanging the suite). A test can stop a walk with a page still
    /// out and see that no other page is asked for. With `skipping`, that many such requests go through first.
    public func holdRequests(to path: String, fromPage: Int, skipping: Int = 0) { state.withLock { ($0.hold, $0.holdLimit) = ((path, fromPage, skipping), nil) } }
    /// As `holdRequests`, for the next `count` requests to `path` only: a request after them is answered at once. A test
    /// holds one read, lets the read that superseded it finish, then releases the first, so the superseded read answers
    /// last. It also clears an earlier `release()`, so a test can hold again after releasing.
    public func holdNext(_ count: Int, to path: String) {
        state.withLock { ($0.hold, $0.holdLimit, $0.released) = ((path, 1, 0), $0.waiters + count, false) }
    }
    public func release() {
        let waiting = state.withLock { state in
            state.released = true
            defer { state.waiting = [:] }
            return state.waiting
        }
        for continuation in waiting.values { continuation.resume() }
    }

    private func wake(_ waiter: Int) {
        let continuation = state.withLock { state in
            state.woken.insert(waiter)
            return state.waiting.removeValue(forKey: waiter)
        }
        continuation?.resume()
    }

    /// Every request, as `METHOD host/path operation`.
    public var requests: [String] { state.withLock { $0.requests } }
    /// Every list request's body, for asserting on `specific_columns` and paging.
    public var bodies: [JSONObject] { state.withLock { $0.bodies } }
    public var logins: Int { state.withLock { $0.logins } }
    /// How many device lists were refused `UNKNOWN_COLUMNS` (by `lackColumns` or a column not in `deviceColumns`).
    public var columnRefusals: Int { state.withLock { $0.columnRefusals } }

    // MARK: Transport

    public func send(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let host = APIHost(of: url), host == .mosyle || host == .mosyleLogs else {
            throw StubFailure.unhandled(request.url?.absoluteString ?? "?")
        }
        let offline = state.withLock { state -> Bool in
            guard state.transportFailures > 0 else { return false }
            state.transportFailures -= 1
            return true
        }
        if offline { throw URLError(.networkConnectionLost) }
        let method = request.httpMethod ?? "GET"
        let path = url.path(percentEncoded: false)
        let object = request.httpBody.flatMap { JSONValue.parse(String(decoding: $0, as: UTF8.self))?.object }
        let operation = object?["operation"]?.string ?? ""
        let waiter = state.withLock { state -> Int? in
            state.requests.append("\(method) \(host.rawValue)\(path) \(operation)".trimmingCharacters(in: .whitespaces))
            guard let hold = state.hold, hold.path == path, !state.released, state.waiters < state.holdLimit ?? .max, Self.pageAsked(object) >= hold.fromPage else {
                return nil
            }
            if hold.skipping > 0 {
                state.hold?.skipping -= 1
                return nil
            }
            defer { state.waiters += 1 }
            return state.waiters
        }
        if let waiter {
            let deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                self?.wake(waiter)
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let go = state.withLock { state -> Bool in
                    if state.released || state.woken.contains(waiter) { return true }
                    state.waiting[waiter] = continuation
                    return false
                }
                if go { continuation.resume() }
            }
            deadline.cancel()
        }
        guard url.query == nil else { throw StubFailure.unhandled("a query string on \(path): Mosyle reads take a body") }

        let (status, headers, body): (Int, [String: String], Data)
        if let queued = dequeue(path: path, host: host, page: Self.pageAsked(object)) {
            (status, headers, body) = queued
        } else if method != "POST" {
            (status, headers, body) = (405, [:], Self.invalidMethod)
        } else if let object {
            if path == "/v1/login" {
                (status, headers, body) = login(request, object, host: host)
            } else if host == .mosyle {
                (status, headers, body) = try business(request, path: path, object)
            } else if state.withLock({ refuses(request, on: host, $0) }) {
                (status, headers, body) = (401, [:], Self.unauthorized("Unauthorized", on: host))
            } else {
                throw StubFailure.unhandled("\(host.rawValue)\(path): the Logs Stream arrives with LogsDrain")
            }
        } else {
            throw StubFailure.unhandled("\(path): a body that isn't a JSON object")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"].merging(headers) { $1 })!
        if body.count > limit { throw HTTPFailure.tooLarge(limit: limit) }
        return (body, response)
    }

    private func dequeue(path: String, host: APIHost, page: Int) -> (Int, [String: String], Data)? {
        state.withLock { state in
            guard let index = state.queued.firstIndex(where: { $0.path == path && ($0.host ?? host) == host && ($0.page ?? page) == page }) else {
                return nil
            }
            if state.queued[index].skipping > 0 {
                state.queued[index].skipping -= 1
                return nil
            }
            let queued = state.queued.remove(at: index)
            let body = queued.body.map { Data($0.utf8) }
                ?? (queued.status == 405 ? Self.invalidMethod : Self.json(["error": .string("queued \(queued.status)")]))
            return (queued.status, queued.headers, body)
        }
    }

    /// A non-POST's 405 body, as recorded on 2026-10-16 (the Logs Stream host; the business host's assumed the same).
    static let invalidMethod = json(["status": .number("405"), "message": .string("INVALID_METHOD")])

    /// A 401's body: `{"error": …}` on the business host, and the Logs Stream host's own shape (recorded 2026-10-16).
    static func unauthorized(_ error: String, on host: APIHost) -> Data {
        host == .mosyleLogs ? json(["status": .string("Unauthorized"), "response": .object(["error": .string(error)])])
            : json(["error": .string(error)])
    }

    // MARK: login

    private func login(_ request: URLRequest, _ object: JSONObject, host: APIHost) -> (Int, [String: String], Data) {
        state.withLock { state in
            let token = host == .mosyle ? state.account?.accessToken : state.account?.logsToken
            guard let account = state.account, let token, request.value(forHTTPHeaderField: "accessToken") == token,
                  object["email"]?.string == account.email, object["password"]?.string == account.password else {
                return (401, [:], Self.unauthorized("Invalid credentials", on: host))
            }
            state.logins += 1
            let expires = now().addingTimeInterval(state.jwtLifetime)
            let exp = state.jwtExpClaim ?? .number(String(Int(expires.timeIntervalSince1970)))
            let payload = Self.json(["exp": exp, "jti": .string(UUID().uuidString)])
            let jwt = "eyJhbGciOiJIUzI1NiJ9." + Base64URL.encode(payload) + ".c2ln"
            state.jwts[jwt] = (expires, host)
            return (200, ["Authorization": "Bearer \(jwt)", "Expires": "Thu, 19 Nov 1981 08:52:00 GMT",
                          "Set-Cookie": "PHPSESSID=stub; path=/"],
                    // The keys Mosyle's Postman collection and doc show; the id is invented, the email the one sent.
                    Self.json(["UserID": .string("7301"), "email": object["email"] ?? .null]))
        }
    }

    // MARK: Mosyle Business

    /// Whether `request` lacks `host`'s access token or a live JWT this stub issued for `host` (or the token is revoked).
    private func refuses(_ request: URLRequest, on host: APIHost, _ state: State) -> Bool {
        let bearer = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let jwt = bearer.hasPrefix("Bearer ") ? String(bearer.dropFirst(7)) : ""
        let token = host == .mosyle ? state.account?.accessToken : state.account?.logsToken
        guard !state.revoked, let token, request.value(forHTTPHeaderField: "accessToken") == token,
              let issued = state.jwts[jwt], issued.host == host, issued.expires > now() else { return true }
        return false
    }

    private func business(_ request: URLRequest, path: String, _ object: JSONObject) throws -> (Int, [String: String], Data) {
        let refusal: (Int, [String: String], Data)? = state.withLock { state in
            if refuses(request, on: .mosyle, state) { return (401, [:], Self.unauthorized("Unauthorized", on: .mosyle)) }
            if state.expireOnce {
                state.expireOnce = false
                state.jwts = [:]
                return (401, [:], Self.json(["error": .string("Unauthorized")]))
            }
            if let index = state.envelopeFailures.firstIndex(where: { $0.path == path }) {
                let failure = state.envelopeFailures.remove(at: index)
                return (200, [:], Self.entry(["status": .string(failure.status), "info": .string("stubbed")]))
            }
            state.bodies.append(object)
            return nil
        }
        if let refusal { return refusal }
        let options = object["options"]?.object ?? [:]
        switch (path, object["operation"]?.string) {
        case ("/v1/devices", "list"): return try devices(options)
        case ("/v1/users", "list_users"): return list(state.withLock { $0.users }, key: "users", path: path, options)
        case ("/v1/usergroups", "list_usergroup"): return list(state.withLock { $0.userGroups }, key: "usergroups", path: path, options)
        case ("/v1/devicegroups", "list_devicegroup"):
            // Without `os`: HTTP 400, `MISSING_DATA` in an object response, as live Mosyle answered (the row's LV source).
            guard let os = options["os"]?.string, !os.isEmpty else { return (400, [:], Self.object(Self.missing("os"))) }
            let (groups, end) = state.withLock { ($0.deviceGroups[os] ?? [], $0.endOfList[path]) }
            let (rows, total) = page(groups, options)
            // Device groups answer with an object, not a one-entry list, and count in `rows_count` (their row).
            let entry: JSONObject = rows.isEmpty && end != nil ? ["status": .string(end!), "info": .string(Self.noneFound)]
                : ["devicegroups": .array(rows.map(JSONValue.object)), "rows_count": .number(String(total)),
                   "page_size": .number(String(pageSize(options))), "page": options["page"] ?? .number("1")]
            return (200, [:], Self.object(entry))
        case ("/v1/devicegroups", "get_info"): return try groupInfo(options)
        case ("/v1/devices", "list_custom_device_attributes"):
            // `os` beside the operation (plan §2.2); in `options` it is no `os` at all.
            guard let os = object["os"]?.string, !os.isEmpty else { return (200, [:], Self.entry(Self.missing("os"))) }
            guard Self.platforms.contains(os) else { throw StubFailure.unhandled("\(path) list_custom_device_attributes os \(os)") }
            // A platform with none answers an empty `info` (assumed, check live: the row leaves it unsettled).
            // A status `OK` and the list under `info`, as Mosyle's own doc shows the answer (Contracts/mosyle/operations.json).
            let rows = state.withLock { $0.customAttributes[os] ?? [] }
            return (200, [:], Self.entry(["status": .string("OK"), "info": .array(rows.map(JSONValue.object))]))
        case ("/v1/adminlogs", nil): return try adminLogs(object)
        default:
            throw StubFailure.unhandled("\(path) \(object["operation"]?.string ?? "")")
        }
    }

    /// `get_info`: the group's name and its members' UDIDs, as an object (`response.devicegroup`, Mosyle's Postman
    /// collection), the compliant or non-compliant ones only when `security_compliance_status` asks. A group this Mosyle
    /// doesn't have answers a status of its own (`DEVICEGROUP_NOTFOUND`, the stub's guess); a filter value other than the
    /// two known is unhandled, so a test that sends one fails.
    private func groupInfo(_ options: JSONObject) throws -> (Int, [String: String], Data) {
        // Without the id: `MISSING_DATA` as an object (its row); HTTP 200 is assumed (check live: the row gives no code).
        guard let id = options["iddevicegroup"]?.string, !id.isEmpty else { return (200, [:], Self.object(Self.missing("iddevicegroup"))) }
        let filter = options["security_compliance_status"]
        guard filter == nil || ["compliant", "noncompliant"].contains(filter?.string ?? "") else {
            throw StubFailure.unhandled("security_compliance_status \(JSONValue.dumps(filter ?? .null))")
        }
        let (groups, members) = state.withLock { ($0.deviceGroups.values.flatMap { $0 }, $0.groupMembers[id] ?? []) }
        // The id as the list gave it, a number included: Python's `str()` of it, by code points.
        guard let group = groups.first(where: { group in
            [group["iddevicegroup"], group["id"]].lazy.compactMap { $0 }.first(where: Python.truthy).map { Array(Python.str($0).utf8) } == Array(id.utf8)
        }) else {
            return (200, [:], Self.object(["status": .string("DEVICEGROUP_NOTFOUND"), "info": .string("Device group not found")]))
        }
        let kept = members.filter { filter == nil || $0.compliant == (filter?.string == "compliant") }
        let entry: JSONObject = ["devicegroup": .object(["name": group["name"] ?? .string(""), "udids": .array(kept.map { .string($0.udid) })])]
        return (200, [:], Self.object(entry))
    }

    /// `/adminlogs`, as the contract row `/v1/adminlogs#` (Mosyle's doc) shapes it: a top-level `page` and `filter_options`
    /// with `start_date` and `end_date` as timestamps (epoch seconds), each a string of digits; the answer is `logs` (50 a
    /// page), `rows` (a string), `page_size` and `page`. A request without both timestamps, with a date in another form
    /// (`YYYY-MM-DD`) or as a number, or with a page that is no number, is unhandled, so the test fails: the contract says
    /// what Mosyle takes, never what it answers to anything else. Assumed (check live; docs/domains/mosyle.md): a page as a
    /// number is taken too; `page_size` and `page` are answered as numbers (the contract gives no types, and nothing reads
    /// them); `rows` counts every entry in the range; an entry is in the range when the UTC day of its
    /// `action_date` lies between the UTC days of the two timestamps; past the last page the list is empty, or answers the
    /// status `endLists(with:for:)` set.
    private func adminLogs(_ object: JSONObject) throws -> (Int, [String: String], Data) {
        guard case .object(let filter)? = object["filter_options"], let start = filter["start_date"]?.string.flatMap(Self.epoch),
              let end = filter["end_date"]?.string.flatMap(Self.epoch), object["page"] == nil || Self.pageAsked(object) >= 1 else {
            throw StubFailure.unhandled("/v1/adminlogs \(JSONValue.dumps(.object(object)))")
        }
        let (first, last) = (Self.day(start), Self.day(end))
        let (all, ending) = state.withLock { ($0.adminLogs, $0.endOfList["/v1/adminlogs"]) }
        let found = all.filter { row in
            let day = row["action_date"]?.string ?? ""
            return day >= first && day <= last
        }
        let asked = JSONValue.number(String(Self.pageAsked(object)))
        let (rows, total) = page(found, ["page": asked])
        if rows.isEmpty, let ending { return (200, [:], Self.entry(["status": .string(ending), "info": .string(Self.noneFound)])) }
        return (200, [:], Self.entry(["logs": .array(rows.map(JSONValue.object)), "rows": .string(String(total)),
                                      "page_size": .number(String(Self.serverPageSize)), "page": asked]))
    }

    /// The page a request asks for: `options.page`, or the top-level `page` of `/adminlogs` (a number, or a string of
    /// digits); 1 without either, and 0 for one that is neither.
    static func pageAsked(_ object: JSONObject?) -> Int {
        if let page = object?["options"]?["page"]?.int { return page }
        switch object?["page"] {
        case nil: return 1
        case .number(let text)?: return Int(text) ?? 0
        case .string(let text)?: return epoch(text) ?? 0
        default: return 0
        }
    }

    /// A string of ASCII digits (1 to 12 of them) as its number: a timestamp in seconds, or a page.
    static func epoch(_ text: String) -> Int? {
        guard (1...12).contains(text.utf8.count), text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Int(text)
    }

    /// `YYYY-MM-DD` of the UTC day that holds `epoch`: written out here, not taken from the client.
    static func day(_ epoch: Int) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    /// The device list. A request asking `refusedLive` is refused as Mosyle refused it live. A request asking for a column this Mosyle lacks is refused with the answer Mosyle's doc shows
    /// (`unknown_columns`, `status` `UNKNOWN_COLUMNS`, `info` "Unknown columns"; the doc's own example names none, which
    /// `lackColumns(_:named: false)` sends) inside the usual envelope, with HTTP 400. Both are assumed: the doc gives no HTTP
    /// code, and on 2026-11-19 the live list asking 33 columns was answered 400 with a body nobody saw. (A 200 with the
    /// status is `failEnvelope`'s.)
    private func devices(_ options: JSONObject) throws -> (Int, [String: String], Data) {
        // Without `os`: `MISSING_DATA` (its row); HTTP 200 is assumed (check live: the row gives no code).
        guard let os = options["os"]?.string, !os.isEmpty else { return (200, [:], Self.entry(Self.missing("os"))) }
        guard Self.platforms.contains(os) else { throw StubFailure.unhandled("/v1/devices list os \(os)") }
        var columns: [String]?
        if case .array(let names)? = options["specific_columns"] {
            let asked = names.compactMap(\.string)
            let (lacking, named) = state.withLock { ($0.lacking, $0.namesLacking) }
            let unknown = asked.filter { !Self.deviceColumns.contains($0) || lacking.contains($0) }
            // Live, 2026-11-19: Mosyle refused `currentconsolemanageduser` with HTTP 400, status `UNKNOWN_COLUMNS`, naming no
            // column this app asked for (the app's own log; the body's `info` and `unknown_columns` were never seen).
            let refusedLive = asked.contains(Self.refusedLive)
            guard unknown.isEmpty, !refusedLive, asked.count == names.count else {
                state.withLock { $0.columnRefusals += 1 }
                return (400, [:], Self.entry(["unknown_columns": .array(named ? unknown.map(JSONValue.string) : []),
                                              "status": .string("UNKNOWN_COLUMNS"), "info": .string("Unknown columns")]))
            }
            columns = asked
        }
        let (all, ignoresColumns) = state.withLock { ($0.devices[os] ?? [], $0.ignoresColumns) }
        let (rows, total) = page(all, options)
        guard !rows.isEmpty else {
            return (200, [:], Self.entry(["status": .string("DEVICES_NOTFOUND"), "info": .string(Self.noneFound)]))
        }
        let shown = rows.map { row in
            guard let columns, !ignoresColumns else { return row }
            var kept = JSONObject()
            for (key, value) in row where columns.contains(key) { kept[key] = value }
            return kept
        }
        return (200, [:], Self.entry(["devices": .array(shown.map(JSONValue.object)), "rows": .number(String(total)),
                                      "page": options["page"] ?? .number("1"), "page_size": .number(String(pageSize(options)))]))
    }

    private func list(_ all: [JSONObject], key: String, path: String, _ options: JSONObject) -> (Int, [String: String], Data) {
        let (rows, total) = page(all, options)
        if rows.isEmpty, let end = state.withLock({ $0.endOfList[path] }) {
            return (200, [:], Self.entry(["status": .string(end), "info": .string(Self.noneFound)]))
        }
        // The rows' keys: `rows`, `page` and `page_size` beside the list (the users' and user groups' rows; their types are
        // assumed, check live). Past the end, users answer an empty list (assumed, check live: their row leaves it open).
        return (200, [:], Self.entry([key: .array(rows.map(JSONValue.object)), "rows": .number(String(total)),
                                      "page": options["page"] ?? .number("1"), "page_size": .number(String(pageSize(options)))]))
    }

    /// The rows a page holds: the size asked once `honourPageSize()` is on, else 50.
    private func pageSize(_ options: JSONObject) -> Int {
        state.withLock { $0.honoursPageSize } ? max(options["page_size"]?.int ?? Self.serverPageSize, 1) : Self.serverPageSize
    }

    /// The page `options` asks for, at the stub's page size; the first page again for a tenant that ignores paging. The
    /// count beside it is the overall total, or the page's own after `rowsArePageCounts()`.
    private func page(_ all: [JSONObject], _ options: JSONObject) -> ([JSONObject], Int) {
        let size = pageSize(options)
        let asked = max(options["page"]?.int ?? 1, 1)
        let (ignores, wraps, pageCounts) = state.withLock { ($0.ignoresPage, $0.wrapsPages, $0.rowsArePageCounts) }
        var number = ignores ? 1 : asked
        if wraps, !all.isEmpty { number = (number - 1) % ((all.count + size - 1) / size) + 1 }
        let start = (number - 1) * size
        guard start < all.count else { return ([], pageCounts ? 0 : all.count) }
        let rows = Array(all[start..<min(start + size, all.count)])
        return (rows, pageCounts ? rows.count : all.count)
    }

    static func missing(_ field: String) -> JSONObject {
        ["status": .string("MISSING_DATA"), "info": .string("Missing \(field)")]
    }

    /// `{"status": "OK", "response": [entry]}`: "OK" at the top on errors too, as Mosyle sends it.
    static func entry(_ entry: JSONObject) -> Data {
        json(["status": .string("OK"), "response": .array([.object(entry)])])
    }

    /// `{"status": "OK", "response": entry}`: the object response device groups answer with.
    static func object(_ entry: JSONObject) -> Data {
        json(["status": .string("OK"), "response": .object(entry)])
    }

    static func json(_ object: JSONObject) -> Data { Data(JSONValue.dumps(.object(object)).utf8) }
}
#endif
