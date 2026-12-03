import AppleBusiness
import AppleModels
import CryptoKit
import Foundation
import HTTPCore
import JSONAPI
import Security
import Synchronization
import Testing
import TestSupport
import Vault
import Wire

/// The failure paths Phase 1a's review found untested (13 of its 14 mutants survived): each test here kills one.
@Suite("Apple client failure paths", .serialized)
struct AppleClientFailureTests {
    /// Review H1: a 22-digit Retry-After trapped in `Duration.seconds` before the 60 s cap.
    @Test func aHugeRetryAfterIsCappedNotACrash() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.queue(429, for: "/v1/orgDevices/TESTD0000000", headers: ["Retry-After": "1000000000000000000000"])
        _ = try await harness.client.device("TESTD0000000")
        #expect(harness.sleeps.all == [.seconds(60)])
    }

    /// Review M1 (mutant M1): the broker refuses to authenticate a request for another host.
    @Test func theBrokerAuthenticatesOnlyItsScopesHost() async throws {
        let harness = try await Harness(devices: 1)
        let broker = TokenBroker(account: .init(org: "acme", scope: .business, clientID: Harness.clientID, keyID: Harness.keyID, teamID: ""),
                                 vault: harness.vault, http: HTTPClient(transport: harness.stub, limiter: RateLimiter(sleep: { _ in })))
        await #expect(throws: AppleAPIError.wrongHost("api-school.apple.com")) { _ = try await broker.headers(for: .appleSchool) }
        await #expect(throws: AppleAPIError.wrongHost("businessapi.mosyle.com")) { _ = try await broker.headers(for: .mosyle) }
        #expect(try await broker.headers(for: .appleBusiness)["Authorization"]?.hasPrefix("Bearer ") == true)
    }

    /// Mutant M2: a token within its last minute is refreshed before use.
    @Test func aTokenIsRefreshedBeforeItEnds() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.tokenLifetime(150)
        _ = try await harness.client.device("TESTD0000000")
        _ = try await harness.client.device("TESTD0000000")
        #expect(harness.stub.mints == 1, "150 s left: no refresh yet")
        let clock = ManualClock()
        let broker = TokenBroker(account: .init(org: "acme", scope: .business, clientID: Harness.clientID, keyID: Harness.keyID, teamID: ""),
                                 vault: harness.vault, http: HTTPClient(transport: harness.stub, limiter: RateLimiter(sleep: { _ in })),
                                 clock: { clock.now })
        _ = try await broker.headers(for: .appleBusiness)
        clock.advance(.seconds(89))
        _ = try await broker.headers(for: .appleBusiness)
        #expect(await broker.mints == 1)
        clock.advance(.seconds(2))
        _ = try await broker.headers(for: .appleBusiness)
        #expect(await broker.mints == 2, "inside the last 60 s of a 150 s token: refreshed")
    }

    /// Mutant M9: a token Apple says lasts seconds is held at least two minutes, not minted per request.
    @Test func aShortExpiresInIsClamped() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.tokenLifetime(5)
        for _ in 0..<3 { _ = try await harness.client.device("TESTD0000000") }
        #expect(harness.stub.mints == 1)
    }

    /// Mutant M3: a revoked account is refused after one fresh token, never in a loop.
    @Test func aRevokedAccountIsUnauthorizedAfterOneRefresh() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.revokeAccount()
        await #expect(throws: AppleAPIError.unauthorized) { _ = try await harness.client.device("TESTD0000000") }
        #expect(harness.stub.mints == 2)
    }

    /// Review M3: a late 401 for the old token must not throw away the new one.
    @Test func aLate401KeepsTheNewToken() async throws {
        let harness = try await Harness(devices: 1)
        let broker = TokenBroker(account: .init(org: "acme", scope: .business, clientID: Harness.clientID, keyID: Harness.keyID, teamID: ""),
                                 vault: harness.vault, http: HTTPClient(transport: harness.stub, limiter: RateLimiter(sleep: { _ in })))
        let old = try await broker.headers(for: .appleBusiness)
        await broker.invalidate(rejected: old)
        let new = try await broker.headers(for: .appleBusiness)
        #expect(new != old)
        await broker.invalidate(rejected: old)
        #expect(try await broker.headers(for: .appleBusiness) == new)
        #expect(await broker.mints == 2)
    }

    /// Mutant M4: a dropped connection is retried, and a dead network gives up after the bound.
    @Test func transportFailuresRetryThenGiveUp() async throws {
        let harness = try await Harness(devices: 1)
        _ = try await harness.client.device("TESTD0000000")
        harness.stub.failTransport(2)
        _ = try await harness.client.device("TESTD0000000")
        harness.stub.failTransport(HTTPClient.attempts)
        await #expect(throws: (any Error).self) { _ = try await harness.client.device("TESTD0000000") }
    }

    /// Mutant M7: a body past the cap is dropped, not read.
    @Test func aBodyPastTheCapIsRefused() async throws {
        let harness = try await Harness(devices: 50, bodyLimit: 2_000)
        await #expect(throws: HTTPFailure.tooLarge(limit: 2_000)) { _ = try await harness.allDevices() }
    }

    /// Mutant M6 and review M5: only a 404 or an explicit null is "unassigned"; other failures and malformed
    /// answers throw (the Guard will re-validate assignments with these reads).
    @Test func onlyA404OrNullIsUnassigned() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.queue(403, for: "/v1/orgDevices/TESTD0000000/relationships/assignedServer")
        await #expect(throws: AppleAPIError.forbidden(code: "QUEUED")) { _ = try await harness.client.assignedServiceID("TESTD0000000") }
        harness.stub.queue(500, for: "/v1/orgDevices/TESTD0000000/assignedServer")
        await #expect(throws: AppleAPIError.server(status: 500)) { _ = try await harness.client.assignedService("TESTD0000000") }
        #expect(try await harness.client.assignedServiceID("TESTD0000000") == nil)
    }

    /// Mutant M13: a probe that fails with anything but 403 says so; it never reads as "ok".
    @Test func aFailingProbeIsNeverOk() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.queue(500, for: "/v1/users")
        harness.stub.queue(404, for: "/v1/apps")
        let results = await harness.client.probeReads()
        #expect(results.first { $0.section == .users }?.status == "error 500")
        #expect(results.first { $0.section == .apps }?.status == "error 404")
    }

    /// Phase 1b verifier round 1: a 2xx list page that wasn't a list (`{}`, one object) was read as an empty page, so as
    /// "none", and a probe answered `{}` read "ok". Both are malformed now, and the next read is whole.
    @Test func aListPageThatIsntAListIsMalformedNotNone() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.queue(200, for: "/v1/orgDevices", body: "{}")
        await #expect(throws: AppleAPIError.malformed("a page of /v1/orgDevices")) { _ = try await harness.allDevices() }
        harness.stub.queue(200, for: "/v1/users", body: #"{"data":{"type":"users","id":"U1"}}"#)
        #expect(await harness.client.probeReads().first { $0.section == .users }?.status == "error malformed")
        #expect(try await harness.allDevices().count == 1)
    }

    /// Review M6: pages past the first are asked at the size the first page asked for. The device list pages by cursor,
    /// so this holds the cursor path; `theClientPassesTheFirstPagesLimitToTheFollow` holds the lists that follow `links.next`.
    @Test func laterPagesKeepTheirSize() async throws {
        let harness = try await Harness(devices: 2_100)
        var sizes: [Int] = []
        for try await page in harness.client.devices() { sizes.append(page.items.count) }
        #expect(sizes == [1000, 1000, 100])
        #expect(harness.stub.requests.filter { $0.contains("cursor=") }.allSatisfy { $0.contains("limit=1000") })
        harness.stub.add(services: (0..<1_001).map { Harness.service("SVC\($0)", name: "S\($0)") })
        var services = 0
        for try await page in harness.client.services() { services += page.items.count }
        #expect(services == 1_001)
    }

    /// Answers as the stub does, but its `links.next` carries only `cursor`: `limit` is cut from it.
    private final class LimitlessNextLinks: Transport, Sendable {
        let inner: any Transport
        let seen = Mutex<[String]>([])
        /// Next links that really lost their `limit`: a stub that spells its link differently would cut nothing.
        let cuts = Mutex<Int>(0)
        init(_ inner: any Transport) { self.inner = inner }
        func send(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
            let (data, response) = try await inner.send(request, limit: limit)
            guard let url = request.url, url.path == "/v1/mdmServers" else { return (data, response) }
            seen.withLock { $0.append(url.absoluteString) }
            guard var body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var links = body["links"] as? [String: Any], let next = links["next"] as? String else { return (data, response) }
            let cut = next.replacingOccurrences(of: "&limit=1000", with: "")
            if cut != next { cuts.withLock { $0 += 1 } }
            links["next"] = cut
            body["links"] = links
            return (try JSONSerialization.data(withJSONObject: body), response)
        }
    }

    /// The client passes the first page's `limit` to the follow. This models a next link without `limit`, which the
    /// runbook marks "check live" (docs/domains/http-core.md), so it is a robustness guard, not a claim about what Apple
    /// sends: the stub's own next link keeps `limit`, which would hide `AppleClient` forgetting to pass it on.
    @Test func theClientPassesTheFirstPagesLimitToTheFollow() async throws {
        let harness = try await Harness(devices: 1)
        harness.stub.add(services: (0..<2_100).map { Harness.service("SVC\($0)", name: "S\($0)") })
        let transport = LimitlessNextLinks(harness.stub)
        let client = AppleClient(account: TokenBroker.Account(org: "acme", scope: .business, clientID: Harness.clientID,
                                                              keyID: Harness.keyID, teamID: ""),
                                 vault: harness.vault, transport: transport, limiter: harness.limiter)
        var sizes: [Int] = []
        for try await page in client.services() { sizes.append(page.items.count) }
        #expect(sizes == [1000, 1000, 100])
        let requests = transport.seen.withLock { $0 }
        #expect(requests.count == 3)
        #expect(transport.cuts.withLock { $0 } == 2)
        #expect(requests.dropFirst().allSatisfy { $0.contains("cursor=") && $0.contains("limit=1000") })
    }

    /// Phase 1b review (mutant "broker: VaultError not mapped"): a Keychain refusal while signing the assertion
    /// reaches the client as `.vault` carrying the Vault's guidance, nothing goes to Apple, and the failure isn't kept.
    @Test(arguments: [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecMissingEntitlement, errSecNotAvailable])
    func aKeychainRefusalWhileSigningIsTheVaultsGuidance(status: OSStatus) async throws {
        let harness = try await Harness(devices: 1)
        harness.store.failNext(.sign, with: status)
        await #expect(throws: AppleAPIError.vault(VaultError.keychain(status).guidance)) { _ = try await harness.client.device("TESTD0000000") }
        #expect(harness.stub.requests.isEmpty, "no assertion, so no token request and no read")
        _ = try await harness.client.device("TESTD0000000")
        #expect(harness.stub.mints == 1)
        if status == errSecUserCanceled {
            #expect(AppleAPIError.vault(VaultError.keychain(status).guidance).message.contains("Touch ID"))
        }
    }

    /// No key stored for the org: the Vault's "add it in Settings", not an opaque failure.
    @Test func aMissingKeyIsTheVaultsGuidance() async throws {
        let harness = try await Harness(devices: 1)
        let broker = TokenBroker(account: .init(org: "acme", scope: .business, clientID: Harness.clientID, keyID: Harness.keyID, teamID: ""),
                                 vault: Vault(store: MemoryStore()), http: HTTPClient(transport: harness.stub, limiter: RateLimiter(sleep: { _ in })))
        let item = try #require(VaultItem(org: "acme", kind: .appleKey))
        await #expect(throws: AppleAPIError.vault(VaultError.missing(item).guidance)) { _ = try await broker.headers(for: .appleBusiness) }
        #expect(AppleAPIError.vault(VaultError.missing(item).guidance).message.contains("Settings"))
        #expect(harness.stub.requests.isEmpty)
    }
}

/// The token endpoint's negative paths (mutant M10): the stub refuses every malformed assertion Apple would.
@Suite("AppleStub token endpoint")
struct AppleStubTokenTests {
    static let key = P256.Signing.PrivateKey()

    static func stub() -> AppleStub {
        let stub = AppleStub()
        stub.register(.init(clientID: "BUSINESSAPI.1", keyID: "K1", publicKey: key.publicKey))
        return stub
    }

    static func assertion(header: JSONObject = ["alg": .string("ES256"), "kid": .string("K1"), "typ": .string("JWT")],
                          claims: [String: JSONValue] = [:], der: Bool = false) throws -> String {
        let now = Int(Date().timeIntervalSince1970)
        var payload: JSONObject = ["iss": .string("BUSINESSAPI.1"), "sub": .string("BUSINESSAPI.1"),
                                   "aud": .string("https://account.apple.com/auth/oauth2/v2/token"), "iat": .number(String(now)),
                                   "exp": .number(String(now + 600)), "jti": .string(UUID().uuidString)]
        for (key, value) in claims { payload[key] = value }
        let input = Base64URL.encode(Data(JSONValue.dumps(.object(header)).utf8)) + "." + Base64URL.encode(Data(JSONValue.dumps(.object(payload)).utf8))
        let signature = try key.signature(for: Data(input.utf8))
        return input + "." + Base64URL.encode(der ? signature.derRepresentation : signature.rawRepresentation)
    }

    static func mint(_ stub: AppleStub, _ assertion: String) async throws -> Int {
        var request = URLRequest(url: URL(string: "https://account.apple.com/auth/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = "grant_type=client_credentials&client_id=BUSINESSAPI.1&client_assertion_type=urn%3Aietf%3Aparams%3Aoauth%3Aclient-assertion-type%3Ajwt-bearer&client_assertion=\(assertion)&scope=business.api"
        request.httpBody = Data(form.utf8)
        return try await stub.send(request, limit: 1 << 20).1.statusCode
    }

    @Test func aGoodAssertionMints() async throws {
        #expect(try await Self.mint(Self.stub(), Self.assertion()) == 200)
    }

    @Test(arguments: ["der", "v1aud", "kid", "alg", "iss", "exp180", "expired", "future", "nojti"])
    func aMalformedAssertionIsInvalidClient(flaw: String) async throws {
        let now = Int(Date().timeIntervalSince1970)
        let assertion: String = switch flaw {
        case "der": try Self.assertion(der: true)
        case "v1aud": try Self.assertion(claims: ["aud": .string("https://account.apple.com/auth/oauth2/token")])
        case "kid": try Self.assertion(header: ["alg": .string("ES256"), "kid": .string("K2"), "typ": .string("JWT")])
        case "alg": try Self.assertion(header: ["alg": .string("HS256"), "kid": .string("K1"), "typ": .string("JWT")])
        case "iss": try Self.assertion(claims: ["iss": .string("SOMEONE.ELSE")])
        case "exp180": try Self.assertion(claims: ["exp": .number(String(now + 180 * 86_400))])
        case "expired": try Self.assertion(claims: ["exp": .number(String(now - 1))])
        case "future": try Self.assertion(claims: ["iat": .number(String(now + 3600))])
        default: try Self.assertion(claims: ["jti": .string("")])
        }
        #expect(try await Self.mint(Self.stub(), assertion) == 400, "\(flaw)")
    }
}

/// A clock the test moves by hand.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now
    var now: ContinuousClock.Instant { lock.withLock { instant } }
    func advance(_ by: Duration) { lock.withLock { instant = instant.advanced(by: by) } }
}
