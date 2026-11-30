@testable import AppleModels
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import JSONAPI
import Testing

/// Business 2.8's webhooks: what a webhook, a delivery and an event show, and what they withhold. A webhook's URL can carry
/// the receiver's token, a delivery's response body is the receiver's own words, and the secret is write-only at Apple, so
/// each public value shows a URL only as `WebhookURL.destination` does (invariant 11); and an event's payload, read from
/// Apple's guide's own examples, never reads as "no payload" with nothing said (invariant 8).
@Suite("Webhooks")
struct WebhookTests {
    /// Every way a URL can hide a token, and what the mask keeps: only the scheme, the host and the port, with `/…` when
    /// anything else was there. Anything that isn't an `http` or `https` URL with a plain host is withheld whole.
    @Test func aURLShowsOnlyItsSchemeHostAndPort() {
        let cases: [(String, String)] = [
            ("https://example.com/webhooks/apple", "https://example.com/…"),
            ("https://example.com", "https://example.com"),
            ("https://example.com/", "https://example.com"),
            ("HTTPS://Hooks.Example.com:8443/x?token=CANARY#CANARY", "https://Hooks.Example.com:8443/…"),
            ("http://10.0.0.5:8080/in", "http://10.0.0.5:8080/…"),
            ("https://CANARY:CANARY@example.com", "https://example.com/…"),
            ("https://:CANARY@example.com", "https://example.com/…"),
            ("https://@example.com", "https://example.com/…"),
            ("https://example.com?token=CANARY", "https://example.com/…"),
            ("https://example.com#CANARY", "https://example.com/…"),
            ("https://example.com/;CANARY", "https://example.com/…"),
            ("https://[::1]:8443/CANARY", "https://[::1]:8443/…"),
            ("https://xn--bcher-kva.example/CANARY", "https://xn--bcher-kva.example/…"),
            // An international host shows in its `xn--` form, so a lookalike shows as what it is.
            ("https://b\u{FC}cher.example/CANARY", "https://xn--bcher-kva.example/…"),
            ("https://ex\u{E4}mple.com/CANARY", "https://xn--exmple-cua.com/…"),
        ]
        for (url, shown) in cases { #expect(WebhookURL.destination(url) == shown, "\(url)") }
        let withheld = ["ftp://example.com/CANARY", "example.com/CANARY", "//example.com/CANARY", "https:/example.com/CANARY", "https:example.com",
                        "https://exa mple.com/CANARY", "https://%43ANARY.example.com", "https://example.com;CANARY",
                        "https://example.com\n/CANARY", "javascript:CANARY", "", "https://", "https:///CANARY", "https://[CANARY]/",
                        "https://" + String(repeating: "a", count: 254)]
        for url in withheld { #expect(WebhookURL.destination(url) == WebhookURL.withheld, "\(url.debugDescription)") }
    }

    /// The host's bytes, never `Character`s: a combining mark or a lookalike can't pass as a plain host.
    @Test func aPlainHostIsASCII() {
        for host in ["example.com", "a-b.example", "[::1]", "[fe80::1]", "10.0.0.1"] { #expect(WebhookURL.isPlainHost(host), "\(host)") }
        for host in ["", "exa%41mple.com", "e\u{301}xample.com", "\u{212A}.example", "a b", "a@b", "[]", "[::1", "a;b", "a_b"] {
            #expect(!WebhookURL.isPlainHost(host), "\(host.debugDescription)")
        }
        for key in ["url", "URL", "webhookUrl", "callbackURL", "curl"] { #expect(WebhookURL.namesAURL(key), "\(key)") }
        for key in ["ur", "urls", "uri", "u\u{301}rl", "name"] { #expect(!WebhookURL.namesAURL(key), "\(key)") }
    }

    static func webhook(_ attributes: JSONObject) -> Webhook { Webhook(resource: Resource(type: "webhooks", id: "W1", attributes: attributes)) }

    /// Every public value of a webhook shows its URL as where it goes and withholds every attribute this version doesn't
    /// read, a `secret` (write-only at Apple) and one under another name alike, keys kept so the pass counts them; what
    /// Apple sent is `asSent`, `package`. Its description, mirror and dump show the withheld copy only.
    @Test func aWebhookWithholdsItsURLAndItsSecret() {
        let webhook = Self.webhook(["name": .string("Device changes"), "enabled": .bool(true), "url": .string("https://hooks.example.com/T0/CANARYURL"),
                                    "secret": .string("CANARYSECRET"), "signingKey": .object(["k": .string("CANARYKEY")]), "retired": .null,
                                    "eventTypes": .array([.string("ORG_DEVICE_ATTRIBUTE_CHANGED")])])
        let tag = WebhookURL.tag("https://hooks.example.com/T0/CANARYURL")
        #expect(webhook.destination == "https://hooks.example.com/… (tag \(tag))" && webhook.name == "Device changes" && webhook.isEnabled == true)
        #expect(webhook.attributes["secret"] == .string(Webhook.withheld) && webhook.attributes["signingKey"] == .string(Webhook.withheld))
        #expect(webhook.attributes["retired"] == .null)
        #expect(webhook.unreadAttributes == ["secret", "signingKey", "retired"])
        var dumped = ""
        dump(webhook, to: &dumped)
        for text in [JSONValue.dumps(.object(webhook.attributes)), "\(webhook)", String(reflecting: webhook), dumped,
                     "\(Mirror(reflecting: webhook).children.map(\.value))"] {
            #expect(!text.contains("CANARY"), "\(text)")
        }
        #expect(webhook.asSent.attributes["secret"] == .string("CANARYSECRET"))
        #expect(webhook.asSent.attributes["url"] == .string("https://hooks.example.com/T0/CANARYURL"))
        // A URL of another shape is withheld whole; an event type this version doesn't know survives raw; a list that
        // isn't one is said.
        #expect(Self.webhook(["url": .object(["href": .string("CANARY")])]).destination == WebhookURL.withheld)
        #expect(Self.webhook(["eventTypes": .array([.string("ORG_DEVICE_FUTURE")])]).eventTypes == [.unknown("ORG_DEVICE_FUTURE")])
        #expect(Self.webhook(["eventTypes": .string("ORG_DEVICE_ATTRIBUTE_CHANGED")]).misreadLists == ["eventTypes"])
        #expect(Self.webhook(["eventTypes": .null]).misreadLists.isEmpty)
    }

    /// A webhook stores its withheld resource and the one Apple sent, and nothing else; a delivery those and its event. A
    /// stored property added beside them is a new holder of the URL, the body or a secret, which no scan of `asSent` sees
    /// (`let original = resource`): it fails here until someone decides what it holds (as `Configuration`'s, Phase 2a
    /// verifier round 2).
    @Test func whatAWebhookAndADeliveryStoreIsTheTwoCopies() {
        #expect(MemoryLayout<Webhook>.size == MemoryLayout<(Resource, Resource)>.size)
        #expect(MemoryLayout<WebhookDelivery>.size == MemoryLayout<(Resource, Resource, WebhookEvent?)>.size)
    }

    /// Neither is `Equatable`: the `==` Swift writes would compare `asSent`, an oracle for a guessed token or body (Phase 2a
    /// verifier round 3, `Configuration`'s). One that is needed compares the withheld copy, and this test changes with it.
    @Test func neitherComparesWhatAppleSent() {
        #expect(!(Webhook.self is any Equatable.Type) && !(WebhookDelivery.self is any Equatable.Type))
        #expect(!(Webhook.self is any Hashable.Type) && !(WebhookDelivery.self is any Hashable.Type))
    }

    static func delivery(_ attributes: JSONObject, event: JSONValue? = nil) -> WebhookDelivery {
        WebhookDelivery(resource: Resource(type: "webhookDeliveries", id: "D1", attributes: attributes,
                                           relationships: event.map { ["event": .object(["data": $0])] } ?? [:]))
    }

    /// A delivery's request URL shows where it went, the receiver's body is withheld (that there was one is said), and
    /// every key of the request or response this version doesn't read is withheld and counted; a request or response
    /// that isn't an object is withheld whole and named, never read as none. Every attribute it doesn't read is withheld
    /// too, key kept (`requestHeaders`, a signature by any name), and every URL in `errorMessage` shows only where it
    /// goes, with its tag (the contract-2.8 review's M1: only `request` and `response` were withheld, so an unknown
    /// attribute and a token quoted in the message went out in every description).
    @Test func aDeliveryWithholdsItsURLAndTheReceiversWords() {
        let delivery = Self.delivery([
            "deliveryState": .string("FAILED"),
            "errorMessage": .string("Couldn't reach https://hooks.example.com/T0/CANARYERR?token=CANARYERR: timed out (url=HTTPS://hooks.example.com/CANARYERR)."),
            "request": .object(["url": .string("https://hooks.example.com/in?token=CANARYURL"), "headers": .object(["x-apple-signature": .string("CANARYSIG")])]),
            "response": .object(["httpStatusCode": .number("500"), "body": .string("CANARYBODY"), "headers": .string("CANARYHEADER")]),
            "requestHeaders": .object(["x-apple-signature": .string("CANARYTOPSIG")]), "signature": .string("CANARYTOPSIG"), "retired": .null,
        ], event: .object(["type": .string("webhookEvents"), "id": .string("E1")]))
        let tags = ["https://hooks.example.com/T0/CANARYERR?token=CANARYERR:", "HTTPS://hooks.example.com/CANARYERR)."].map(WebhookURL.tag)
        #expect(delivery.errorMessage == "Couldn't reach https://hooks.example.com/… (tag \(tags[0])) timed out (url=https://hooks.example.com/… (tag \(tags[1]))",
                "\(delivery.errorMessage ?? "nil")")
        #expect(delivery.state == .known(.failed) && delivery.eventID == "E1")
        #expect(delivery.request?.destination == "https://hooks.example.com/… (tag \(WebhookURL.tag("https://hooks.example.com/in?token=CANARYURL")))")
        #expect(delivery.response?.statusCode == 500 && delivery.response?.hasBody == true)
        #expect(delivery.unreadNested == [NestedKey(attribute: "request", key: "headers"), NestedKey(attribute: "response", key: "headers")])
        #expect(delivery.attributes["requestHeaders"] == .string(WebhookDelivery.withheld) && delivery.attributes["signature"] == .string(WebhookDelivery.withheld))
        #expect(delivery.attributes["retired"] == .null && delivery.unreadAttributes == ["requestHeaders", "signature", "retired"])
        var dumped = ""
        dump(delivery, to: &dumped)
        for text in [JSONValue.dumps(.object(delivery.attributes)), "\(delivery)", String(reflecting: delivery), dumped,
                     "\(Mirror(reflecting: delivery).children.map(\.value))", delivery.errorMessage ?? ""] {
            #expect(!text.contains("CANARY"), "\(text)")
        }
        #expect(delivery.asSent.attributes["response"]?["body"] == .string("CANARYBODY"))
        #expect(delivery.asSent.attributes["requestHeaders"]?["x-apple-signature"] == .string("CANARYTOPSIG"))
        #expect(delivery.asSent.attributes["errorMessage"]?.string?.contains("token=CANARYERR") == true)
        // Apple's words with no URL in them come as they are; a message that isn't a string is withheld whole.
        #expect(Self.delivery(["errorMessage": .string("The host didn't answer.")]).errorMessage == "The host didn't answer.")
        let odd = Self.delivery(["errorMessage": .object(["url": .string("https://hooks.example.com/CANARY")])])
        #expect(odd.attributes["errorMessage"] == .string(WebhookDelivery.withheld) && odd.errorMessage == WebhookDelivery.withheld)
        // A body Apple left out, or sent as null, is no body.
        #expect(Self.delivery(["response": .object(["httpStatusCode": .number("204")])]).response?.hasBody == false)
        #expect(Self.delivery(["response": .object(["body": .null])]).response?.hasBody == false)
        // Another shape: withheld whole and said.
        let misread = Self.delivery(["request": .string("CANARYURL"), "response": .array([.string("CANARYBODY")])])
        #expect(misread.misreadObjects == ["request", "response"] && misread.request == nil && misread.response == nil)
        #expect(!JSONValue.dumps(.object(misread.attributes)).contains("CANARY"))
        #expect(Self.delivery(["request": .null]).misreadObjects.isEmpty)
        // An event named by something that isn't a `webhookEvents` linkage is no event named.
        for event in [.object(["type": .string("orgDevices"), "id": .string("E1")]), .object(["type": .string("webhookEvents"), "id": .string("")]),
                      .null, .string("E1")] as [JSONValue] {
            #expect(Self.delivery([:], event: event).eventID == nil, "\(event)")
        }
    }

    /// Apple's guide's five example events ("Understanding webhook events", read 2026-11-11, placeholder values): the
    /// payload, wrapped in `data` as the guide shows each POST body.
    static let guide: [String] = [
        #"{"data":{"type":"orgDeviceAttributeChanged","id":"813ef0fa-ce41-4c3f-88dc-b97096670b26","version":1,"attributes":{"orgDeviceSerialNumber":"XABC123DEF4"},"relationships":{"instance":{"data":{"type":"orgDevices","id":"XABC123DEF4"},"links":{"self":"https://api-business.apple.com/v1/orgDevices/XABC123DEF4"}}}}}"#,
        #"{"data":{"type":"orgDeviceAttributeMigrationDetailsChanged","id":"e00313e9-d0ee-41d4-b13f-f23a23495941","version":1,"attributes":{"orgDeviceSerialNumber":"XABC123DEF4"},"relationships":{"instance":{"data":{"type":"orgDevices","id":"XABC123DEF4"},"links":{"self":"https://api-business.apple.com/v1/orgDevices/XABC123DEF4"}}}}}"#,
        #"{"data":{"type":"orgDeviceRelationshipAssignedServerChanged","id":"812ada8f-d313-4148-b9db-2f0b50a7b009","version":1,"attributes":{"orgDeviceSerialNumber":"XABC123DEF4","newMdmServerId":"1F97349736CF4614A94F624E705841AD"},"relationships":{"instance":{"data":{"type":"orgDevices","id":"XABC123DEF4"},"links":{"self":"https://api-business.apple.com/v1/orgDevices/XABC123DEF4"}},"newAssignedServer":{"data":{"type":"mdmServers","id":"1F97349736CF4614A94F624E705841AD"},"links":{"self":"https://api-business.apple.com/v1/mdmServers/1F97349736CF4614A94F624E705841AD"}}}}}"#,
        #"{"data":{"type":"orgDeviceRelationshipWarrantyChanged","id":"7de7d1dd-5830-4104-b03e-d861faa1fd1a","version":1,"attributes":{"orgDeviceSerialNumber":"XABC123DEF4","appleCareCoverageId":"H2WN4ZX7QK"},"relationships":{"instance":{"data":{"type":"orgDevices","id":"XABC123DEF4"},"links":{"self":"https://api-business.apple.com/v1/orgDevices/XABC123DEF4"}}}}}"#,
        #"{"data":{"type":"webhookPingCreated","id":"9be761ff-131c-4652-9df8-b779e8adee29","version":1,"attributes":{"createdDateTime":"2026-10-14T17:24:54.096092003Z"}}}"#,
    ]

    static func event(_ payload: JSONValue?, type: String? = nil) -> WebhookEvent {
        var attributes: JSONObject = ["createdDateTime": .string("2026-10-14T17:24:54Z")]
        if let payload { attributes["payload"] = payload }
        if let type { attributes["eventType"] = .string(type) }
        return WebhookEvent(resource: Resource(type: "webhookEvents", id: "E1", attributes: attributes))
    }

    /// A read attribute in another shape than Apple documents (a list or an object where a string, a flag or a date goes; a
    /// list of event types holding anything but strings) is withheld whole, and an event withholds what it doesn't read, as
    /// a webhook and a delivery do: a canary under a key each view reads, as a container (failure-log 2026-11-11, "a
    /// guessed field kept a value of any shape").
    @Test func aReadAttributeOfAnotherShapeIsWithheld() {
        let canary: JSONValue = .object(["secret": .string("CANARY"), "list": .array([.string("https://hooks.example.com/CANARY")])])
        var attributes = JSONObject()
        for field in Webhook.fields { attributes[field] = canary }
        attributes["eventTypes"] = .array([.string("ORG_DEVICE_ATTRIBUTE_CHANGED"), canary])
        let webhook = Self.webhook(attributes)
        for field in Webhook.fields where field != "url" && field != "eventTypes" {
            // A one-item list, not a string: a withheld state is not read as a value.
            #expect(webhook.attributes[field] == .array([.string(Webhook.withheld)]), "\(field)")
        }
        #expect(webhook.attributes["eventTypes"] == .string(Webhook.withheld))
        #expect(webhook.attributes["url"] == .string(WebhookURL.withheld) && webhook.eventTypes == nil && webhook.misreadLists == ["eventTypes"])
        // A list of strings is a list of event types, as it was.
        #expect(Self.webhook(["eventTypes": .array([.string("ORG_DEVICE_FUTURE")])]).eventTypes == [.unknown("ORG_DEVICE_FUTURE")])

        var sent = JSONObject()
        for field in WebhookDelivery.fields { sent[field] = canary }
        sent["request"] = .array([canary])
        sent["response"] = .object(["httpStatusCode": canary, "body": .string("CANARY")])
        let delivery = Self.delivery(sent)
        for field in ["createdDateTime", "deliveryState", "redelivery", "sentDateTime"] {
            #expect(delivery.attributes[field] == .array([.string(WebhookDelivery.withheld)]), "\(field)")
        }
        #expect(delivery.state == nil)
        for field in ["errorMessage", "request"] { #expect(delivery.attributes[field] == .string(WebhookDelivery.withheld), "\(field)") }
        #expect(delivery.attributes["response"] == .object(["httpStatusCode": .string(WebhookDelivery.withheld), "body": .string(WebhookDelivery.withheld)]))
        #expect(delivery.response?.statusCode == nil && delivery.misreadObjects == ["request"])

        let event = WebhookEvent(resource: Resource(type: "webhookEvents", id: "E1", attributes: [
            "payload": canary, "eventType": canary, "isPingEvent": .bool(true), "signature": .string("CANARY"), "requestHeaders": canary, "future": .null,
        ]))
        #expect(event.attributes["signature"] == .string(WebhookEvent.withheld) && event.attributes["requestHeaders"] == .string(WebhookEvent.withheld))
        #expect(event.attributes["payload"] == .array([.string(WebhookEvent.withheld)]) && event.payloadProblem == .notAString)
        #expect(event.eventType == nil && event.isPing == true && event.attributes["future"] == .null)
        #expect(event.unreadAttributes == ["signature", "requestHeaders", "future"])
        for text in [JSONValue.dumps(.object(webhook.attributes)), "\(webhook)", JSONValue.dumps(.object(delivery.attributes)), "\(delivery)",
                     JSONValue.dumps(.object(event.attributes)), "\(event)", String(reflecting: event)] {
            #expect(!text.contains("CANARY"), "\(text)")
        }
    }

    /// A string under an attribute a webhook, a delivery or an event reads that holds JSON text or a container's repr is read for
    /// secrets as an audit event's is: withheld when it holds a stem, as it was when it holds none. A string `payload` stays public.
    @Test func aContainerTextUnderAReadAttributeIsReadForSecrets() {
        let repr: JSONValue = .string("{'password': 'CANARY'}")
        let webhook = Self.webhook(["name": repr, "updatedDateTime": .string("[draft] note")])
        #expect(webhook.attributes["name"] == .string(Webhook.withheld) && webhook.attributes["updatedDateTime"] == .string("[draft] note"))
        let delivery = Self.delivery(["deliveryState": repr, "errorMessage": .string("{\"token\":\"CANARY\"}")])
        #expect(delivery.attributes["deliveryState"] == .string(WebhookDelivery.withheld))
        #expect(!JSONValue.dumps(.object(delivery.attributes)).contains("CANARY"))
        let event = WebhookEvent(resource: Resource(type: "webhookEvents", id: "E1", attributes: ["eventType": repr, "payload": repr]))
        #expect(event.attributes["eventType"] == .string(WebhookEvent.withheld) && event.attributes["payload"] == repr)
    }

    /// A URL in an object's key is masked as one in a value is, in JSON text read from a string and in a delivery's message; the
    /// walk that finds one is the payload mask's, so a payload attribute is held too.
    @Test func aURLInAKeyOfJSONTextIsMasked() {
        let url = "https://hooks.example.com/T0/B0/CANARYKEY"
        let text = "{\"\(url)\":1,\"url\":\"https://other.example.com/x\"}"
        let event = AuditEvent(resource: Resource(type: "auditEvents", id: "e1", attributes: [
            "subjectName": .string(text), "actorName": .string("[\(text)]"), "payloadKey": .string(text), "nested": .object(["\(url)": .number("1")]),
        ]))
        #expect(!JSONValue.dumps(.object(event.attributes)).contains("CANARY"), "\(event.attributes)")
        #expect(JSONValue.dumps(.object(event.attributes)).contains("hooks.example.com"))
        let delivery = Self.delivery(["errorMessage": .string(text)])
        #expect(!JSONValue.dumps(.object(delivery.attributes)).contains("CANARY") && !"\(delivery)".contains("CANARY"))
    }

    /// A response's status code is a number: a string or a container in its place is withheld, and a number is read.
    @Test func aStatusCodeThatIsNotANumberIsWithheld() {
        for sent in [JSONValue.string("{'token': 'CANARY3'}"), .string("200"), .array([.number("200")]), .bool(true)] {
            let delivery = Self.delivery(["response": .object(["httpStatusCode": sent])])
            #expect(delivery.attributes["response"] == .object(["httpStatusCode": .string(WebhookDelivery.withheld)]), "\(sent)")
            #expect(delivery.response?.statusCode == nil)
        }
        let ok = Self.delivery(["response": .object(["httpStatusCode": .number("200")])])
        #expect(ok.response?.statusCode == 200)
    }

    /// Each string in `eventTypes` is read as a string under any attribute is: a container's text or a URL in one is not shown,
    /// and a type this version doesn't know still reads as unknown.
    @Test func theStringsInEventTypesAreRead() {
        let webhook = Self.webhook(["eventTypes": .array([.string("{'token': 'CANARY4'}"), .string("https://hooks.example.com/T0/B0/CANARYET"),
                                                          .string("ORG_DEVICE_FUTURE")])])
        #expect(!JSONValue.dumps(.object(webhook.attributes)).contains("CANARY") && !"\(webhook)".contains("CANARY"))
        #expect(webhook.eventTypes?.last == .unknown("ORG_DEVICE_FUTURE") && webhook.eventTypes?.count == 3)
    }

    /// The guide's examples read typed, wrapped in `data` or not: the device, the service it moved to, the coverage that
    /// changed, a ping's time, each payload type the `WebhookEventType` it matches, and nothing unread.
    @Test func theGuidesEventsReadTyped() throws {
        var payloads: [WebhookPayload] = []
        for text in Self.guide {
            let wrapped = try #require(Self.event(.string(text)).payload, "\(text)")
            let bare = try #require(JSONValue.parse(text)?["data"]).jsonText
            #expect(Self.event(.string(bare)).payload == wrapped)
            #expect(wrapped.unreadKeys.isEmpty && wrapped.version == 1 && wrapped.id?.isEmpty == false, "\(text)")
            payloads.append(wrapped)
        }
        #expect(payloads.map(\.type) == WebhookPayloadType.allCases.map { Optional(OpenEnum($0)) })
        #expect(payloads.map { $0.type?.known?.eventType } == WebhookEventType.allCases.map(Optional.some) + [nil])
        #expect(payloads.dropLast().allSatisfy { $0.serialNumber == "XABC123DEF4" && $0.instance == Linkage(type: "orgDevices", id: "XABC123DEF4") })
        #expect(payloads[2].newServiceID == "1F97349736CF4614A94F624E705841AD"
                && payloads[2].newAssignedServer == Linkage(type: "mdmServers", id: "1F97349736CF4614A94F624E705841AD"))
        #expect(payloads[3].appleCareCoverageID == "H2WN4ZX7QK" && payloads[3].newServiceID == nil)
        #expect(payloads[4].created == ISODate.parse("2026-10-14T17:24:54.096092003Z") && payloads[4].serialNumber == nil && payloads[4].instance == nil)
    }

    /// A field is read only where its type documents it, and the rest is counted under where it was: an attribute, a
    /// relationship, a key beside the event's own. A type this version doesn't know keeps its payload raw, its own
    /// attributes uncounted (the type itself is what's unknown).
    @Test func aPayloadFieldIsReadOnlyWhereItsTypeDocumentsIt() throws {
        let odd = try #require(Self.event(.string(#"""
            {"type":"orgDeviceAttributeChanged","attributes":{"orgDeviceSerialNumber":"X1","newMdmServerId":"S1","color":"red"},
             "relationships":{"instance":{"data":{"type":"orgDevices","id":"X1"}},"newAssignedServer":{"data":{"type":"mdmServers","id":"S1"}}},
             "signature":"abc"}
            """#)).payload)
        #expect(odd.serialNumber == "X1" && odd.newServiceID == nil && odd.newAssignedServer == nil)
        #expect(odd.unreadKeys == [NestedKey(attribute: "payload", key: "signature"), NestedKey(attribute: "attributes", key: "newMdmServerId"),
                                   NestedKey(attribute: "attributes", key: "color"), NestedKey(attribute: "relationships", key: "newAssignedServer")])
        let future = try #require(Self.event(.string(#"{"type":"orgDeviceExploded","attributes":{"orgDeviceSerialNumber":"X1"},"extra":1}"#)).payload)
        #expect(future.type == .unknown("orgDeviceExploded") && future.serialNumber == nil)
        #expect(future.unreadKeys == [NestedKey(attribute: "payload", key: "extra")])
    }

    /// A payload that can't be read is said, never read as none: one that isn't a string, a string that isn't a JSON
    /// object, and a `data` that isn't an object. A payload Apple left out, or sent as null, is no payload and no problem.
    @Test func aPayloadThatCantBeReadIsSaid() {
        for (payload, problem) in [
            (.number("1"), .notAString), (.object(["type": .string("orgDeviceAttributeChanged")]), .notAString), (.array([]), .notAString),
            (.string("not json"), .notAnEvent), (.string("[1]"), .notAnEvent), (.string(#"{"data":5}"#), .notAnEvent), (.string(#"{"data":null}"#), .notAnEvent),
            (.string(""), .notAnEvent),
        ] as [(JSONValue, WebhookEvent.PayloadProblem)] {
            let event = Self.event(payload)
            #expect(event.payload == nil && event.payloadProblem == problem, "\(payload)")
        }
        for event in [Self.event(nil), Self.event(.null)] { #expect(event.payload == nil && event.payloadProblem == nil) }
        let ping = Self.event(.string(Self.guide[4]), type: "WEBHOOK_PING")
        #expect(ping.eventType == .unknown("WEBHOOK_PING") && ping.payload?.type == .known(.webhookPingCreated))
        #expect(Self.event(nil, type: "ORG_DEVICE_ATTRIBUTE_CHANGED").eventType == .known(.orgDeviceAttributeChanged))
    }

    // MARK: the tag (the contract-2.8 review's M4)

    /// The destination alone shows two URLs on one host alike, so a webhook repointed on a shared receiver couldn't be
    /// seen: each masked URL carries a tag of the whole URL. The same URL gives the same tag; two paths on one host give two;
    /// the tag is 8 hex digits, so it never holds the URL or any part of it.
    @Test func aTagTellsTwoURLsApartAndHoldsNothingOfThem() {
        let one = "https://hooks.example.com/T0/CANARYONE", two = "https://hooks.example.com/T0/CANARYTWO"
        #expect(WebhookURL.tag(one) == WebhookURL.tag(one) && WebhookURL.shown(one) == WebhookURL.shown(one))
        #expect(WebhookURL.tag(one) != WebhookURL.tag(two))
        #expect(WebhookURL.destination(one) == WebhookURL.destination(two) && WebhookURL.shown(one) != WebhookURL.shown(two))
        #expect(WebhookURL.shown(one) == "https://hooks.example.com/… (tag \(WebhookURL.tag(one)))")
        let hex = Set("0123456789abcdef".utf8)
        for url in [one, two, "", "https://example.com", "ftp://CANARY", "https://hooks.example.com/T0/CANARYONE "] {
            let tag = WebhookURL.tag(url)
            #expect(tag.utf8.count == 8 && tag.utf8.allSatisfy(hex.contains), "\(tag)")
            #expect(!WebhookURL.shown(url).contains("CANARY"), "\(WebhookURL.shown(url))")
        }
        // A URL withheld whole has a tag too, so two withheld URLs don't look alike either.
        #expect(WebhookURL.shown("ftp://CANARY/a") == "\(WebhookURL.withheld) (tag \(WebhookURL.tag("ftp://CANARY/a")))")
        #expect(WebhookURL.shown("ftp://CANARY/a") != WebhookURL.shown("ftp://CANARY/b"))
        // Two webhooks on one receiver show the same destination and different tags.
        let first = Self.webhook(["url": .string(one)]), second = Self.webhook(["url": .string(two)])
        #expect(first.destination != second.destination && first.destination?.hasPrefix("https://hooks.example.com/… (tag ") == true)
    }

    /// The tag's HMAC-SHA256, written out because this module can't import CryptoKit: FIPS 180-4's and RFC 4231's vectors
    /// (a key longer than a block among them), the padding's edges, and CryptoKit's own answer for messages and keys of
    /// every length to past two blocks.
    @Test func theTagsHashIsHMACSHA256() {
        func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
        let hashes: [(String, String)] = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
            (String(repeating: "a", count: 55), "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318"),
            (String(repeating: "a", count: 56), "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a"),
            (String(repeating: "a", count: 64), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb"),
        ]
        for (message, digest) in hashes { #expect(hex(TagHash.sha256(Array(message.utf8))) == digest, "\(message.count)") }
        let macs: [([UInt8], [UInt8], String)] = [
            (Array(repeating: 0x0b, count: 20), Array("Hi There".utf8), "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
            (Array("Jefe".utf8), Array("what do ya want for nothing?".utf8), "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
            (Array(repeating: 0xaa, count: 20), Array(repeating: 0xdd, count: 50), "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"),
            (Array(repeating: 0xaa, count: 131), Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8),
             "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
        ]
        for (key, message, mac) in macs { #expect(hex(TagHash.hmac(key: key, message)) == mac, "\(key.count)") }
        #if canImport(CryptoKit)
        var generator = SystemRandomNumberGenerator()
        for length in [0, 1, 31, 32, 55, 56, 63, 64, 65, 119, 120, 128, 129, 200] {
            let message = (0..<length).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
            let key = (0..<(length % 70 + 1) * 2).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
            #expect(TagHash.sha256(message) == Array(SHA256.hash(data: message)), "\(length)")
            #expect(TagHash.hmac(key: key, message) == Array(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))),
                    "\(length), key \(key.count)")
        }
        #endif
    }

    /// Every URL in Apple's words shows only where it goes, with its tag; what isn't a URL is left as it came. A URL starts
    /// at a scheme and runs to the next blank: `://`, the `:/` and `:\\` a browser reads as one, an `http` or `https`
    /// scheme with `:` alone, a run that starts `//`; text glued before the scheme stays.
    @Test func everyURLInAppleWordsShowsOnlyWhereItGoes() {
        func shown(_ url: String) -> String { WebhookURL.shown(url) }
        let cases: [(String, String)] = [
            ("The host didn't answer.", "The host didn't answer."),
            ("", ""),
            ("https://hooks.example.com/T0/CANARY", shown("https://hooks.example.com/T0/CANARY")),
            ("Sent to https://hooks.example.com/in?token=CANARY, refused", "Sent to \(shown("https://hooks.example.com/in?token=CANARY,")) refused"),
            ("(url=https://hooks.example.com/CANARY)", "(url=\(shown("https://hooks.example.com/CANARY)"))"),
            ("a\thttps://h.example/CANARY\nb", "a\t\(shown("https://h.example/CANARY"))\nb"),
            ("HTTPS:/hooks.example.com/CANARY", shown("HTTPS:/hooks.example.com/CANARY")),
            ("https:\\\\hooks.example.com\\CANARY", shown("https:\\\\hooks.example.com\\CANARY")),
            ("https:hooks.example.com/CANARY", shown("https:hooks.example.com/CANARY")),
            ("webcal:\\\\hooks.example.com\\CANARY", shown("webcal:\\\\hooks.example.com\\CANARY")),
            ("//hooks.example.com/CANARY", shown("//hooks.example.com/CANARY")),
            ("url=//hooks.example.com/CANARY", "url=\(shown("//hooks.example.com/CANARY"))"),
            ("://hooks.example.com/CANARY", ":\(shown("//hooks.example.com/CANARY"))"),
            ("ftp://CANARY@files.example", shown("ftp://CANARY@files.example")),
            ("note:https://h.example/CANARY", "note:\(shown("https://h.example/CANARY"))"),
            ("two https://a.example/CANARY1 and http://b.example:8080/CANARY2", "two \(shown("https://a.example/CANARY1")) and \(shown("http://b.example:8080/CANARY2"))"),
            // A combining mark after the scheme's slash can't hide the URL: bytes, not characters.
            ("https:/\u{301}/h.example/CANARY", shown("https:/\u{301}/h.example/CANARY")),
            // Not URLs: a time, a ratio, a label, a path with no scheme.
            ("At 10:30, Error: none", "At 10:30, Error: none"), ("16:9", "16:9"), ("Devices/Macs", "Devices/Macs"),
            ("and/or//both", "and/or//both"), ("a///b", "a///b"),
            // No scheme before the colon, no URL.
            ("see :/path and :\\\\share", "see :/path and :\\\\share"),
        ]
        for (text, masked) in cases {
            #expect(Array(WebhookURL.maskingURLs(in: text).utf8) == Array(masked.utf8), "\(text.debugDescription) gave \(WebhookURL.maskingURLs(in: text).debugDescription)")
            if text.contains("CANARY") { #expect(!WebhookURL.maskingURLs(in: text).contains("CANARY"), "\(text.debugDescription)") }
        }
    }

    /// A payload wrapped in `data` with keys beside it: those keys are unread, and counted as `payload.<key>` (the
    /// contract-2.8 review's L3: they were dropped unsaid).
    @Test func aWrappedPayloadsKeysBesideDataAreCounted() throws {
        let wrapped = try #require(Self.event(.string(#"{"meta":{"retry":2},"data":{"type":"webhookPingCreated","attributes":{"createdDateTime":"2026-10-14T17:24:54Z"}},"links":{}}"#)).payload)
        #expect(wrapped.type == .known(.webhookPingCreated) && wrapped.besideData == ["meta", "links"])
        #expect(wrapped.unreadKeys == [NestedKey(attribute: "payload", key: "meta"), NestedKey(attribute: "payload", key: "links")])
        let bare = try #require(Self.event(.string(#"{"type":"webhookPingCreated","meta":1}"#)).payload)
        #expect(bare.besideData.isEmpty && bare.unreadKeys == [NestedKey(attribute: "payload", key: "meta")])
    }

    /// A generated grammar of URLs in Apple's words, as RULE-FEEDBACK 2026-11-03 asks of a parser that masks a secret: text
    /// glued before or none; a scheme in either case, or a scheme-relative `//`; `://`, `:/`, `:\`, `:\\`, `:///`, or `:`
    /// alone after `http` or `https`; a host plain, with a port, IPv6, international or encoded; a canary in the user, the
    /// password, the path, a path parameter, the query or the fragment; punctuation after; words or blanks around. 4,000
    /// seeded draws, each checked: the canary never survives, and the words around do. The grammar's holes are the mask's
    /// Not caught (no scheme and no `//`; another scheme with `:` alone; `//` glued to a word; a token in the host).
    @Test func aGeneratedURLNeverSurvivesTheMask() {
        var seed: UInt64 = 0x2026_1111
        func next(_ count: Int) -> Int {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var mixed = seed
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((mixed ^ (mixed >> 31)) % UInt64(count))
        }
        func pick(_ items: [String]) -> String { items[next(items.count)] }
        let glued = ["", "url=", "(", "note:", "jar:", "\"", "<", "[", "'", "="]
        let schemes = ["https", "http", "HTTPS", "Http", "ftp", "webcal", "x-y.z+1"]
        let separators = ["://", ":/", ":\\", ":\\\\", ":///"]
        let hosts = ["hooks.example.com", "hooks.example.com:8443", "[::1]:443", "b\u{FC}cher.example", "%41.example", "10.0.0.5"]
        let canary = "CANARYQ7"
        let secrets: [(String) -> String] = [
            { "\(canary)@\($0)/in" }, { "user:\(canary)@\($0)" }, { ":\(canary)@\($0)" }, { "\($0)/T0/B0/\(canary)" },
            { "\($0)/a;sid=\(canary)" }, { "\($0)/in?token=\(canary)&x=1" }, { "\($0)#\(canary)" }, { "\($0)/\(canary)?" },
        ]
        let after = ["", ")", ".", ",", "\"", ">", ");", "'", "]", "\u{301}"]
        let around: [(String, String)] = [("", ""), ("Couldn't reach ", " in time."), ("a\t", "\nb"), ("Hook ", " (old)"), ("x\r\n", "\u{0B}y")]
        for draw in 0..<4_000 {
            let scheme = pick(schemes)
            let bare = ["http", "https"].contains(scheme.lowercased())
            let url: String
            switch next(3) {
            case 0 where bare: url = scheme + ":" + secrets[next(secrets.count)](pick(hosts))
            case 1: url = "//" + secrets[next(secrets.count)](pick(hosts))
            default: url = scheme + pick(separators) + secrets[next(secrets.count)](pick(hosts))
            }
            let (head, tail) = around[next(around.count)]
            let before = url.hasPrefix("//") ? pick(glued.filter { !($0.last.map { $0.isLetter || $0.isNumber || $0 == ":" } ?? false) }) : pick(glued)
            let text = head + before + url + pick(after) + tail
            let masked = WebhookURL.maskingURLs(in: text)
            #expect(!masked.contains(canary), "draw \(draw): \(text.debugDescription) gave \(masked.debugDescription)")
            #expect(masked.hasPrefix(head + before) && masked.hasSuffix(tail) && masked.contains(" (tag "), "draw \(draw): \(text.debugDescription)")
        }
    }
}
