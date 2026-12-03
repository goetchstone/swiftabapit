import CryptoKit
import Foundation
import Security
import Synchronization
import Testing
@testable import Vault

@Suite("Vault")
struct VaultTests {
    static let org = "example-business"
    static let key = VaultItem(org: org, kind: .appleKey)!
    static let token = VaultItem(org: org, kind: .mosyleAccessToken)!

    /// The bounds' own numbers (plan D6, invariant 7; a review).
    @Test func theBoundsAreTheNumbersWritten() {
        #expect(Vault.defaultSessionLifetime == .seconds(600))
        #expect(KeyImport.maximumBytes == 16 * 1024)
    }

    @Test func aSecretNeverPrintsItsBytes() {
        let secret = Secret("hunter2-hunter2")
        #expect(String(describing: secret) == "<secret: 15 bytes>")
        #expect(String(reflecting: secret) == "<secret: 15 bytes>")
        #expect(Mirror(reflecting: secret).children.isEmpty)
        var dumped = ""
        dump(secret, to: &dumped)
        #expect(!dumped.contains("hunter2"))
    }

    @Test func anOrgNameCantSteerTheKeychainAccount() {
        #expect(VaultItem(org: "Example", kind: .appleKey) == nil)
        #expect(VaultItem(org: "a/b", kind: .appleKey) == nil)
        #expect(VaultItem(org: "", kind: .appleKey) == nil)
        #expect(VaultItem(org: String(repeating: "a", count: 65), kind: .appleKey) == nil)
        #expect(VaultItem(org: "acme-2", kind: .appleKey)?.description == "acme-2/apple-key")
    }

    @Test func theStoredKeySignsAndTheSignatureIsRawAndVerifies() async throws {
        let store = MemoryStore(), vault = Vault(store: store)
        let key = P256.Signing.PrivateKey()
        try await vault.storeKey(KeyImport.parseForTests(key), as: Self.key)
        let message = Data("header.payload".utf8)
        let signature = try await vault.sign(message, with: Self.key)
        #expect(signature.count == 64)
        #expect(key.publicKey.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: message))
    }

    @Test func noKeyIsMissingButARefusedPromptIsAnError() async throws {
        let store = MemoryStore(), vault = Vault(store: store)
        await #expect(throws: VaultError.missing(Self.key)) { try await vault.sign(Data(), with: Self.key) }
        try await vault.storeKey(KeyImport.parseForTests(P256.Signing.PrivateKey()), as: Self.key)
        for status in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecMissingEntitlement] {
            store.failNext(.sign, with: status)
            await #expect(throws: VaultError.keychain(status)) { try await vault.sign(Data(), with: Self.key) }
        }
        store.failNext(.read, with: errSecUserCanceled)
        await #expect(throws: VaultError.keychain(errSecUserCanceled)) { try await vault.optionalSecret(Self.token) }
        #expect(try await vault.optionalSecret(Self.token) == nil)
    }

    @Test func theSessionEndsAfterItsLifetimeMeasuredOnAClockThatCountsSleep() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        try await vault.store(Secret("t"), as: Self.token)
        _ = try await vault.secret(Self.token)
        clock.withLock { $0 = $0.advanced(by: .seconds(599)) }
        _ = try await vault.secret(Self.token)
        #expect(store.sessionsEnded == 0)
        clock.withLock { $0 = $0.advanced(by: .seconds(2)) }
        _ = try await vault.secret(Self.token)
        #expect(store.sessionsEnded == 1)
    }

    /// A write hands the Keychain the session's context as a read does (updating a stored item prompts), so it starts
    /// the session's clock: a read past the lifetime prompts again.
    @Test func aWriteStartsTheSessionClock() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        try await vault.store(Secret("old"), as: Self.token)
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        _ = try await vault.secret(Self.token)
        #expect(store.sessionsEnded == 1)
    }

    /// A use can fail after its prompt was answered (a status that is not about authentication), so a use that
    /// throws such a status starts the clock too.
    @Test func aUseThatFailsAfterItsPromptStartsTheSessionClock() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        store.failNext(.read, with: errSecDecode)
        await #expect(throws: VaultError.keychain(errSecDecode)) { try await vault.secret(Self.token) }
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        #expect(try await vault.optionalSecret(Self.token) == nil)
        #expect(store.sessionsEnded == 1)
    }

    /// A use that authenticated nothing (a cancelled or failed prompt, a locked Mac) starts no clock.
    @Test func aUseThatAuthenticatedNothingStartsNoClock() async throws {
        for status in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecNotAvailable,
                       errSecMissingEntitlement] {
            let store = MemoryStore()
            let clock = Mutex(ContinuousClock.now)
            let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
            store.failNext(.read, with: status)
            await #expect(throws: VaultError.keychain(status)) { try await vault.secret(Self.token) }
            clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
            #expect(try await vault.optionalSecret(Self.token) == nil)
            #expect(store.sessionsEnded == 0, "\(status)")
        }
    }

    /// A key import never passes the session's context to the Keychain, so it starts no clock.
    @Test func aKeyImportStartsNoClock() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        try await vault.storeKey(KeyImport.parseForTests(P256.Signing.PrivateKey()), as: Self.key)
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        #expect(try await vault.optionalSecret(Self.token) == nil)
        #expect(store.sessionsEnded == 0)
    }

    /// A read or a signature that finds no item authenticated nothing, so it starts no clock: the optional Logs Stream
    /// token is usually absent, and a later prompt nobody has answered must not be cut off 600 s after that read.
    @Test func aReadThatFindsNothingStartsNoClock() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        #expect(try await vault.optionalSecret(VaultItem(org: Self.org, kind: .mosyleLogsToken)!) == nil)
        await #expect(throws: VaultError.missing(Self.key)) { try await vault.sign(Data("m".utf8), with: Self.key) }
        clock.withLock { $0 = $0.advanced(by: .seconds(590)) }
        store.holdNextWrite()
        async let write: Void = vault.store(Secret("t"), as: Self.token)
        for _ in 0..<5000 where store.writesWaiting == 0 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(store.writesWaiting == 1)
        clock.withLock { $0 = $0.advanced(by: .seconds(11)) }
        #expect(try await vault.optionalSecret(VaultItem(org: Self.org, kind: .mosylePassword)!) == nil)
        #expect(store.sessionsEnded == 0)
        store.releaseWriteHold()
        try await write
    }

    /// A cancelled prompt starts no clock, so a prompt left unanswered 590 s later is not cut off 11 s after that by
    /// the next use ending a session nobody authenticated.
    @Test func aCancelledPromptDoesNotCutOffALaterUnansweredOne() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        store.failNext(.read, with: errSecUserCanceled)
        await #expect(throws: VaultError.keychain(errSecUserCanceled)) { try await vault.secret(Self.token) }
        clock.withLock { $0 = $0.advanced(by: .seconds(590)) }
        store.holdNextWrite()
        async let write: Void = vault.store(Secret("t"), as: Self.token)
        for _ in 0..<5000 where store.writesWaiting == 0 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(store.writesWaiting == 1)
        clock.withLock { $0 = $0.advanced(by: .seconds(11)) }
        #expect(try await vault.optionalSecret(VaultItem(org: Self.org, kind: .mosylePassword)!) == nil)
        #expect(store.sessionsEnded == 0)
        store.releaseWriteHold()
        try await write
    }

    /// The clock starts when a use returns, not when it begins: a use still waiting at the Keychain (a prompt nobody
    /// has answered) is never cut off by the next use, which would wait for the store's lock on the actor.
    @Test func aUseStillWaitingIsNotEndedByTheNextUse() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        store.holdNextWrite()
        async let write: Void = vault.store(Secret("t"), as: Self.token)
        for _ in 0..<5000 where store.writesWaiting == 0 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(store.writesWaiting == 1)
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        #expect(try await vault.optionalSecret(VaultItem(org: Self.org, kind: .mosyleEmail)!) == nil)
        #expect(store.sessionsEnded == 0)
        store.releaseWriteHold()
        try await write
    }

    /// A write-back starts the clock too, when it is the session's first use.
    @Test func aWriteBackStartsTheSessionClock() async throws {
        let clock = Mutex(ContinuousClock.now)
        let written = MemoryStore()
        try written.write(Data("t".utf8), as: Self.token)
        let vault = Vault(store: written, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        #expect(try await vault.refresh(Secret("u"), as: Self.token, replacing: Secret("t")))
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        _ = try await vault.secret(Self.token)
        #expect(written.sessionsEnded == 1, "refresh")
    }

    @Test func aSetIsWholeOrAbsent() async throws {
        let store = MemoryStore(), vault = Vault(store: store)
        let set: [VaultItem.Kind: Secret?] = [.mosyleAccessToken: Secret("a"), .mosyleEmail: Secret("b"),
                                              .mosylePassword: Secret("c"), .mosyleLogsToken: nil]
        try await vault.replaceSet(set, for: Self.org)
        #expect(try await vault.inventory()[Self.org] == [.mosyleAccessToken, .mosyleEmail, .mosylePassword])
        // A locked Mac refuses the second write: nothing of the set is left behind, old or new.
        store.failNext(.write, with: errSecInteractionNotAllowed, skipping: 1)
        await #expect(throws: VaultError.keychain(errSecInteractionNotAllowed)) {
            try await vault.replaceSet([.mosyleAccessToken: Secret("x"), .mosyleEmail: Secret("y"), .mosylePassword: Secret("z")],
                                       for: Self.org)
        }
        #expect(try await vault.inventory()[Self.org] == nil)
    }

    /// Review M4: when the clean-up after a failed write is refused too, that refusal is thrown (something is
    /// still stored), and every other kind of the set is still removed.
    @Test func aRefusedCleanUpIsReportedAndTheRestIsStillRemoved() async throws {
        let store = MemoryStore(), vault = Vault(store: store)
        try await vault.replaceSet([.mosyleAccessToken: Secret("a"), .mosyleEmail: Secret("b"), .mosylePassword: Secret("c")], for: Self.org)
        store.failNext(.write, with: errSecInteractionNotAllowed, skipping: 1)
        store.failNext(.delete, with: errSecAuthFailed)
        await #expect(throws: VaultError.keychain(errSecAuthFailed)) {
            try await vault.replaceSet([.mosyleAccessToken: Secret("x"), .mosyleEmail: Secret("y"), .mosylePassword: Secret("z")],
                                       for: Self.org)
        }
        #expect(try await vault.inventory()[Self.org]?.count == 1, "only the one whose removal was refused is left")
    }

    /// A key goes in only through `storeKey`, and a secret never through it.
    @Test func eachKindGoesThroughItsOwnDoor() async throws {
        let vault = Vault(store: MemoryStore())
        await #expect(throws: VaultError.wrongKind(.appleKey)) { try await vault.store(Secret("x"), as: Self.key) }
        await #expect(throws: VaultError.wrongKind(.mosyleAccessToken)) {
            try await vault.storeKey(KeyImport.parseForTests(P256.Signing.PrivateKey()), as: Self.token)
        }
        await #expect(throws: VaultError.wrongKind(.appleKey)) { try await vault.replaceSet([.appleKey: Secret("x")], for: Self.org) }
        #expect(try await vault.inventory()[Self.org] == nil)
    }

    /// Review M2 (mutant M12): signing, storing and refreshing all end an expired session first, not only reads.
    @Test func everyUseEndsAnExpiredSession() async throws {
        let store = MemoryStore()
        let clock = Mutex(ContinuousClock.now)
        let vault = Vault(store: store, sessionLifetime: .seconds(600), now: { clock.withLock { $0 } })
        try await vault.storeKey(KeyImport.parseForTests(P256.Signing.PrivateKey()), as: Self.key)
        _ = try await vault.sign(Data("m".utf8), with: Self.key)
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        _ = try await vault.sign(Data("m".utf8), with: Self.key)
        #expect(store.sessionsEnded == 1, "sign")
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        try await vault.store(Secret("t"), as: Self.token)
        #expect(store.sessionsEnded == 2, "store")
        _ = try await vault.secret(Self.token)
        clock.withLock { $0 = $0.advanced(by: .seconds(601)) }
        try await vault.refresh(Secret("u"), as: Self.token, replacing: Secret("t"))
        #expect(store.sessionsEnded == 3, "refresh")
    }

    @Test func removingStopsAtTheFirstRefusalAndRemovesTheKeyFirst() async throws {
        let store = MemoryStore(), vault = Vault(store: store)
        try await vault.storeKey(KeyImport.parseForTests(P256.Signing.PrivateKey()), as: Self.key)
        try await vault.store(Secret("t"), as: Self.token)
        store.failNext(.delete, with: errSecInteractionNotAllowed, skipping: 1)
        await #expect(throws: VaultError.keychain(errSecInteractionNotAllowed)) { try await vault.remove(org: Self.org) }
        let left = try await vault.inventory()[Self.org]
        #expect(left == [.mosyleAccessToken], "the key went first; the refusal stopped the rest")
        try await vault.remove(org: Self.org)
        #expect(try await vault.inventory()[Self.org] == nil)
    }

    @Test func aWriteBackNeverResurrectsARemovedSecret() async throws {
        let store = MemoryStore(), vault = Vault(store: store)
        try await vault.store(Secret("old"), as: Self.token)
        #expect(try await vault.refresh(Secret("new"), as: Self.token, replacing: Secret("old")))
        try await vault.remove(org: Self.org)
        #expect(try await !vault.refresh(Secret("newer"), as: Self.token, replacing: Secret("new")))
        #expect(try await vault.optionalSecret(Self.token) == nil)
    }

    @Test func theGuidanceSaysWhatToDo() {
        #expect(VaultError.keychain(errSecMissingEntitlement).guidance.contains("Sign it with your team"))
        #expect(VaultError.keychain(errSecInteractionNotAllowed).guidance.contains("Unlock your Mac"))
        #expect(!VaultError.missing(Self.key).guidance.contains("example-business"))
    }
}
