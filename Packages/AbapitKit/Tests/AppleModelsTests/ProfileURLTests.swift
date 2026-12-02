@testable import AppleModels
import Foundation
import Testing

/// Credentials inside a profile's URLs, masked under any key (the operator, 2026-12-02: "Hide URL credentials too"): the
/// user information and the credential parameters go, the scheme, host, port, path and other parameters stay. Every
/// profile here is invented.
@Suite("Configuration profile URL credentials")
struct ProfileURLTests {
    static func plist(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(body)</dict></plist>
        """
    }

    static func shown(_ body: String) throws -> (text: String, masked: Int) {
        guard case .plist(let text, let masked, _) = ProfileText(plist(body)) else {
            Issue.record("not shown as a plist")
            throw CancellationError()
        }
        return (text, masked)
    }

    /// An invented proxy, backup and MDM profile: each URL's credential masked, under keys no stem names, and the note
    /// counts each value once (`ServerURL` holds two credentials, one value).
    @Test func aProxyBackupAndServerURLsCredentialsAreMasked() throws {
        let body = """
        <key>PayloadContent</key><array>
            <dict>
                <key>PayloadType</key><string>com.apple.proxy.http.global</string>
                <key>ProxyPACURL</key><string>http://pac-user:pac-pass-1@proxy.example.com:8080/proxy.pac</string>
            </dict>
            <dict>
                <key>PayloadType</key><string>com.example.backup</string>
                <key>BackupDestURL</key><string>smb://backup-user:backup-pass-2@nas.example.com/Backups/Macs</string>
            </dict>
            <dict>
                <key>PayloadType</key><string>com.apple.mdm</string>
                <key>ServerURL</key><string>https://mdm-user:mdm-pass-3@mdm.example.com/checkin?org=7&amp;auth=server-auth-4&amp;lang=en</string>
                <key>CheckInURL</key><string>https://mdm.example.com:8443/mdm/checkin?org=7&amp;lang=en#top</string>
                <key>Contact</key><string>it@example.com</string>
            </dict>
        </array>
        """
        let (text, masked) = try Self.shown(body)
        for secret in ["pac-user", "pac-pass-1", "backup-user", "backup-pass-2", "mdm-user", "mdm-pass-3", "server-auth-4"] {
            #expect(!text.contains(secret), "\(secret) was shown")
        }
        for kept in ["<string>http://********@proxy.example.com:8080/proxy.pac</string>",
                     "<string>smb://********@nas.example.com/Backups/Macs</string>",
                     "<string>https://********@mdm.example.com/checkin?org=7&amp;auth=********&amp;lang=en</string>",
                     "<string>https://mdm.example.com:8443/mdm/checkin?org=7&amp;lang=en#top</string>",
                     "<string>it@example.com</string>"] {
            #expect(text.contains(kept), "\(kept) was not shown as it should be")
        }
        #expect(masked == 3)
        #expect(ProfileText(Self.plist(body)).note == "3 values masked")
    }

    /// Strings in arrays inside arrays inside dictionaries: each URL credential masked at its depth, each value counted once.
    @Test func aURLCredentialIsMaskedInNestedArrays() throws {
        let body = """
        <key>Mirrors</key><array>
            <array><string>ftp://mirror:mirror-pass-5@ftp.example.com/pub</string><string>https://ftp.example.com/pub</string></array>
            <array><dict><key>Endpoints</key><array><array>
                <string>ldap://cn=reader:ldap-pass-6@ldap.example.com/dc=example,dc=com</string>
                <string>vnc://:vnc-pass-7@screens.example.com:5900</string>
            </array></array></dict></array>
        </array>
        """
        let (text, masked) = try Self.shown(body)
        for secret in ["mirror-pass-5", "ldap-pass-6", "vnc-pass-7", "cn=reader"] { #expect(!text.contains(secret), "\(secret) was shown") }
        for kept in ["ftp://********@ftp.example.com/pub", "<string>https://ftp.example.com/pub</string>",
                     "ldap://********@ldap.example.com/dc=example,dc=com", "vnc://********@screens.example.com:5900"] {
            #expect(text.contains(kept), "\(kept) was lost")
        }
        #expect(masked == 3)
    }

    /// A value that holds no URL credential comes back byte for byte: a URL without one, an email address, a path, a time,
    /// a drive, a regular expression.
    @Test(arguments: [
        "https://mdm.example.com:8443/mdm/checkin?org=7&lang=en&code=US#top",
        "ldap://ldap.example.com/dc=example,dc=com?uid?sub?(objectClass=person)",
        "http://[2001:db8::1]:8080/proxy.pac",
        "it@example.com", "mailto:it@example.com", "Contact: it@example.com", "first.last+tag@example.co.uk",
        "/Library/Application Support/Example/it@example.com", "10:30", "C:\\Users\\it@example\\file", "D:\\it@example.com\\Backups", "^https?://[^@]+@",
        "mailto:it@example.com?subject=Help/Wi-Fi", "https://files.example.com\\Share\\it@example.com",
        "file:///Users/Shared/it@example.com", "see https://example.com/a@b for help", "https://example.com/?next=it@example.com",
        "a//b@c", "// a comment by it@example.com", "",
    ])
    func aStringWithNoURLCredentialIsUnchanged(_ value: String) {
        #expect(ProfileURLs.masking(value).utf8.elementsEqual(value.utf8))
    }

    /// Each shape of a URL credential, alone, in text, or inside another URL.
    @Test(arguments: [
        // User and password, encoded, with an IPv6 host or a port, with an `@` in the password.
        ("https://us%40er:p%3Ass@proxy.example.com/", "https://********@proxy.example.com/"),
        ("http://user:secret@[2001:db8::1]:8080/proxy.pac", "http://********@[2001:db8::1]:8080/proxy.pac"),
        ("https://user:p@ss@host.example.com/", "https://********@host.example.com/"),
        // A user with no password: a token sent as the user.
        ("https://ghp-token-8@git.example.com/org/repo.git", "https://********@git.example.com/org/repo.git"),
        ("ftp://anonymous@ftp.example.com/", "ftp://********@ftp.example.com/"),
        // Other schemes, one slash or a backslash, and a scheme-relative URL.
        ("afp://u:pw-9@files.example.com/Share", "afp://********@files.example.com/Share"),
        ("https:/u:pw-9@host.example.com/", "https:/********@host.example.com/"),
        ("https:\\\\u:pw-9@host.example.com/", "https:\\\\********@host.example.com/"),
        ("url=//u:pw-9@host.example.com/", "url=//********@host.example.com/"),
        // In text, glued to a label, and inside another URL's path or query.
        ("Use http://u:pw-9@proxy.example.com:3128 then", "Use http://********@proxy.example.com:3128 then"),
        ("(proxy=\"http://u:pw-9@proxy.example.com\")", "(proxy=\"http://********@proxy.example.com\")"),
        ("https://relay.example.com/fetch/https://u:pw-9@origin.example.com/a.pkg",
         "https://relay.example.com/fetch/https://********@origin.example.com/a.pkg"),
        ("https://relay.example.com/?next=https://origin.example.com/?token=tok-10&x=1",
         "https://relay.example.com/?next=https://origin.example.com/?token=********&x=1"),
        // A blank inside a URL that is the whole string.
        ("https://deploy:my pw@host.example.com/", "https://********@host.example.com/"),
        // Credential parameters by name, in a query or a fragment, any case, encoded.
        ("https://api.example.com/v1?key=AIza-11&format=json", "https://api.example.com/v1?key=********&format=json"),
        ("https://blob.example.com/c/b?sv=2024&sp=r&sig=sas-12", "https://blob.example.com/c/b?sv=2024&sp=r&sig=********"),
        ("https://s3.example.com/b/o?X-Amz-Credential=cred-13&X-Amz-Signature=sig-14&X-Amz-Expires=60",
         "https://s3.example.com/b/o?X-Amz-Credential=********&X-Amz-Signature=********&X-Amz-Expires=60"),
        ("https://app.example.com/cb#access_token=tok-15&expires_in=3600", "https://app.example.com/cb#access_token=********&expires_in=3600"),
        ("https://h.example.com/?PASSWORD=pw-16;user=it", "https://h.example.com/?PASSWORD=********;user=it"),
        ("https://h.example.com/?api%5Fkey=k-17&client_secret=s-18", "https://h.example.com/?api%5Fkey=********&client_secret=********"),
        ("https://h.example.com/?pass%77ord=pw-26&v=2", "https://h.example.com/?pass%77ord=********&v=2"),
        ("https://h.example.com/?enrolment_key=e-19&licence_key=l-20", "https://h.example.com/?enrolment_key=********&licence_key=********"),
        ("https://h.example.com/;x?jsessionid=j-21&sid=s-22&pass=p-23&session=s-24",
         "https://h.example.com/;x?jsessionid=********&sid=********&pass=********&session=********"),
        // A credential's value holding a `?` or an address is masked whole; an empty one stays empty.
        ("https://h.example.com/?token=a?b=//c&x=1", "https://h.example.com/?token=********&x=1"),
        ("https://h.example.com/?token=https://x.example.com/?a=1&v=2", "https://h.example.com/?token=********&v=2"),
        ("https://h.example.com/?token=&x=1", "https://h.example.com/?token=&x=1"),
    ])
    func aURLCredentialIsMasked(_ value: String, _ shown: String) {
        #expect(ProfileURLs.masking(value) == shown)
    }

    /// A string under a secret key is masked whole and counted once, not again for its URL; a private key is too.
    @Test func aSecretKeysURLIsMaskedOnceAsAValue() throws {
        let (text, masked) = try Self.shown("<key>ProxyPassword</key><string>http://u:pw-25@proxy.example.com/</string>")
        #expect(masked == 1 && !text.contains("proxy.example.com") && text.contains(ProfileText.mask))
    }

    /// A generated grammar of 4,000 seeded URLs, each with a planted canary in its user information or a credential
    /// parameter, alone, in text, glued to a label, quoted or inside another URL: no canary survives, and each host does.
    @Test func aGeneratedURLCredentialNeverSurvives() {
        var seed: UInt64 = 0x2026_1202
        func next(_ bound: Int) -> Int {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var mixed = seed
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((mixed ^ (mixed >> 31)) % UInt64(bound))
        }
        func pick(_ items: [String]) -> String { items[next(items.count)] }
        let schemes = ["http", "https", "HTTPS", "smb", "ftp", "ldap", "ldaps", "vnc", "afp", "ssh", "git+https", "x-vendor.sync"]
        let slashes = ["//", "/", "\\\\", "///"]
        let hosts = ["proxy.example.com", "proxy.example.com:8080", "[2001:db8::1]", "[2001:db8::1]:3128", "10.0.0.7", "nas.example.com"]
        let names = ["auth", "token", "access_token", "api_key", "API-Key", "password", "pwd", "secret", "client_secret", "sig",
                     "signature", "X-Amz-Signature", "key", "subscription-key", "enrolment_key", "jsessionid", "sid", "pass", "Token2"]
        let ordinary = ["org", "lang", "format", "page", "v"]
        for round in 0..<4_000 {
            let canary = "CANARY\(round)"
            let encoded = pick([canary, canary + "%40x", canary + "@x", canary + ":x", "x%3A" + canary])
            var url = pick(schemes) + ":" + pick(slashes)
            let inUser = next(2) == 0
            if inUser { url += pick(["\(encoded):pw@", "u:\(encoded)@", "\(encoded)@", ":\(encoded)@"]) }
            let host = pick(hosts)
            url += host + pick(["", "/", "/a/b.pac", "/fetch;x=1/"])
            var parameters = (0..<next(3)).map { _ in "\(pick(ordinary))=\(next(100))" }
            if !inUser { parameters.insert("\(pick(names))=\(encoded)", at: next(parameters.count + 1)) }
            if !parameters.isEmpty { url += (next(4) == 0 ? "#" : "?") + parameters.joined(separator: pick(["&", ";"])) }
            let text = switch next(6) {
            case 0: url
            case 1: "  " + url
            case 2: "Use " + url + " for the proxy."
            case 3: "url=" + url
            case 4: "proxy=\"" + url + "\""
            default: "https://relay.example.com/fetch/" + url
            }
            let shown = ProfileURLs.masking(text)
            #expect(!shown.contains("CANARY"), "\(text) -> \(shown)")
            #expect(shown.contains(host), "\(text) -> \(shown)")
        }
    }

    /// Masking is linear: nested addresses and parameters, each read once, over most of a megabyte.
    @Test(.timeLimit(.minutes(1))) func manyNestedAddressesAreReadOnce() {
        let text = "https://h.example.com/?a=" + String(repeating: "x=//b?token=", count: 60_000) + "end"
        let shown = ProfileURLs.masking(text)
        #expect(!shown.contains("end") && shown.hasPrefix("https://h.example.com/?a=x=//b?token=********"))
        let users = String(repeating: "=//u:p@h", count: 100_000)
        #expect(ProfileURLs.masking(users) == String(repeating: "=//********@h", count: 100_000))
    }
}
