import Foundation
import XCTest

@testable import Agent44Core

final class IdentityTests: XCTestCase {
    func testMakesAndKeepsAnAnonymousId() async throws {
        let storage = MemoryStorage()
        let a = IdentityStore(storage: storage)
        try await a.load()
        let id = await a.anonymousId
        XCTAssertEqual(id.count, 32)
        let b = IdentityStore(storage: storage)
        try await b.load()
        let again = await b.anonymousId
        XCTAssertEqual(again, id)
    }

    func testReplacesAMalformedAnonymousId() async throws {
        let store = IdentityStore(storage: MemoryStorage(["anonymous_id": "bad id!"]))
        try await store.load()
        let id = await store.anonymousId
        XCTAssertNotEqual(id, "bad id!")
    }

    func testUserHeadersAndReset() async throws {
        let store = IdentityStore(storage: MemoryStorage())
        try await store.load()
        try await store.setUser("  u1  ", signature: " ABCDEF ")
        let headers = await store.headers()
        XCTAssertEqual(headers["X-A44-User-Id"], "u1")
        XCTAssertEqual(headers["X-A44-User-Hash"], "abcdef")
        let before = await store.anonymousId
        try await store.reset()
        let after = await store.headers()
        XCTAssertNil(after["X-A44-User-Id"])
        XCTAssertNil(after["X-A44-User-Hash"])
        XCTAssertNotEqual(after["X-A44-Anonymous-Id"], before)
    }

    func testRecordsThePreviousVersion() async throws {
        let storage = MemoryStorage(["last_app_version": "1.9.0"])
        let store = IdentityStore(storage: storage)
        try await store.recordLaunch(appVersion: "2.0.0")
        let previous = await store.previousVersion
        XCTAssertEqual(previous, "1.9.0")
        let stored = try await storage.read("last_app_version")
        XCTAssertEqual(stored, "2.0.0")
    }

    func testSetsKeepTheNewest() async throws {
        let store = IdentityStore(storage: MemoryStorage())
        for i in 0..<5 { await store.addToSet("seen", "m\(i)", limit: 3) }
        await store.addToSet("seen", "m2", limit: 3)
        let set = await store.readSet("seen")
        XCTAssertEqual(set, ["m3", "m4", "m2"])
    }
}

final class SecureStorageTests: XCTestCase {
    func testKeepsTheUserInTheSecureStore() async throws {
        let plain = MemoryStorage(), secure = MemoryStorage()
        let storage = SecureIdentityStorage(secure: secure, storage: plain)
        try await storage.write("user_id", "u1")
        try await storage.write("anonymous_id", "anon12345")
        let securedUser = try await secure.read("user_id")
        let plainUser = try await plain.read("user_id")
        let plainAnon = try await plain.read("anonymous_id")
        XCTAssertEqual(securedUser, "u1")
        XCTAssertNil(plainUser)
        XCTAssertEqual(plainAnon, "anon12345")
        let read = try await storage.read("user_id")
        XCTAssertEqual(read, "u1")
    }

    func testIgnoresWhatAReinstallLeftInTheSecureStore() async throws {
        // Keychain items outlive the app: without this install's marker they don't count.
        let storage = SecureIdentityStorage(secure: MemoryStorage(["user_id": "old"]), storage: MemoryStorage())
        let read = try await storage.read("user_id")
        XCTAssertNil(read)
    }

    func testMovesAnEarlierPlainUser() async throws {
        let plain = MemoryStorage(["user_id": "u1", "user_hash": "h"]), secure = MemoryStorage(["user_hash": "stale"])
        let storage = SecureIdentityStorage(secure: secure, storage: plain)
        let read = try await storage.read("user_id")
        XCTAssertEqual(read, "u1")
        let moved = try await secure.read("user_id")
        let hash = try await secure.read("user_hash")
        let left = try await plain.read("user_id")
        XCTAssertEqual(moved, "u1")
        XCTAssertEqual(hash, "h")
        XCTAssertNil(left)
    }
}

final class ValidationTests: XCTestCase {
    func testPublicKeyProblem() {
        XCTAssertNil(publicKeyProblem(testKey))
        XCTAssertNotNil(publicKeyProblem(""))
        XCTAssertTrue(publicKeyProblem("a44_sec_0123456789abcdef")!.contains("secret key"))
        XCTAssertNotNil(publicKeyProblem("a44_pub_short"))
        XCTAssertNotNil(publicKeyProblem("a44_pub_0123456789abcdef!"))
        XCTAssertFalse(publicKeyProblem("a44_sec_0123456789abcdef")!.contains("0123456789"))
    }

    func testUserValidation() {
        XCTAssertThrowsError(try Agent44User(userId: " ").validate())
        XCTAssertThrowsError(try Agent44User(userId: "u", email: "nope").validate())
        XCTAssertThrowsError(try Agent44User(userId: "u", avatarUrl: "ftp://x").validate())
        XCTAssertThrowsError(try Agent44User(userId: "u", signature: "abc").validate())
        XCTAssertThrowsError(try Agent44User(userId: "u", company: Agent44Company(url: "acme")).validate())
        XCTAssertNoThrow(try Agent44User(userId: "u", email: "a@b.co", signature: String(repeating: "a", count: 64)).validate())
    }

    func testProfileJSON() {
        let user = Agent44User(
            userId: "u", email: " a@b.co ", name: "", company: Agent44Company(name: "Acme", employment: Agent44Employment(title: "CTO"), geolocation: Agent44Geolocation(country: "GB")))
        let p = user.profileJSON()
        XCTAssertEqual(p["email"]?.string, "a@b.co")
        XCTAssertNil(p["name"])
        XCTAssertEqual(p["company"]?["employment"]?["title"]?.string, "CTO")
        XCTAssertEqual(p["company"]?["geolocation"]?["country"]?.string, "GB")
    }

    func testSegmentsAndEventNames() async throws {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 204) }
        let users = UsersAPI(http: makeHTTP(transport))
        try await users.setSegments([" VIP ", "beta", "vip"])
        XCTAssertEqual(transport.body(0)["segments"], ["vip", "beta"])
        XCTAssertEqual(transport.body(0)["overwrite"], false)
        try await users.setSegments([])
        XCTAssertEqual(transport.requests.count, 1)
        try await users.setSegments([], overwrite: true)
        XCTAssertEqual(transport.requests.count, 2)
        do { try await users.setSegments(["-bad"]); XCTFail() } catch { XCTAssertTrue(error is Agent44ArgumentError) }
        do { try await users.trackEvent("Bad!"); XCTFail() } catch { XCTAssertTrue(error is Agent44ArgumentError) }
        try await users.trackEvent(" Checkout failed ", data: ["items": 3], color: .red)
        let event = transport.body(2)
        XCTAssertEqual(event["name"]?.string, "Checkout failed")
        XCTAssertEqual(event["color"]?.string, "red")
        XCTAssertEqual(event["data"]?["items"]?.int, 3)
        XCTAssertNotNil(event["occurred_at"]?.string.flatMap(ISODate.parse))
    }

    func testMainImagesAndViewsCountedOncePerSession() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url!.path {
            case "/v1/changelog":
                return json(200, ["entries": [["id": "e1", "title": "Dark mode", "image": "https://acme.agent44.ai/changelog/media/abc"], ["id": "e2", "title": "Old", "image": .null]]])
            case "/v1/posts":
                return json(200, ["posts": [["id": "p1", "title": "Big news", "image": "https://acme.agent44.ai/changelog/media/def"]]])
            case "/v1/changelog/e2/events":
                // A server that doesn't count changelog views yet.
                return json(404, ["error": "Not found"])
            default:
                return HTTPResponse(statusCode: 204)
            }
        }
        let device = DeviceContext(platform: "ios", appVersion: "2.0.0", build: "42", osVersion: "17.4", deviceModel: "iPhone15,2", locale: "en-GB", bundleId: "com.example.app")
        let engagement = EngagementAPI(http: makeHTTP(transport), device: { device }, identity: IdentityStore(storage: MemoryStorage()))
        let page = try await engagement.changelog()
        XCTAssertEqual(page.entries[0].image, "https://acme.agent44.ai/changelog/media/abc")
        XCTAssertEqual(page.entries[0].cardImageSrc, "https://acme.agent44.ai/changelog/media/abc")
        XCTAssertNil(page.entries[1].image)
        let posts = try await engagement.posts()
        XCTAssertEqual(posts.0[0].image, "https://acme.agent44.ai/changelog/media/def")

        await engagement.trackChangelog("e1", .shown)
        await engagement.trackChangelog("e1", .shown)
        await engagement.trackChangelog("e1", .clicked)
        await engagement.trackChangelog("e1", .dismissed)
        await engagement.trackChangelog("e2", .shown)
        await engagement.trackPost("p1", .shown)
        await engagement.trackPost("p1", .shown)
        XCTAssertEqual(
            Array(transport.paths().dropFirst(2)),
            ["POST /v1/changelog/e1/events", "POST /v1/changelog/e1/events", "POST /v1/changelog/e2/events", "POST /v1/prompts/p1/events"])
        XCTAssertEqual(transport.body(2)["type"]?.string, "shown")
        XCTAssertEqual(transport.body(2)["app_version"]?.string, "2.0.0")
        XCTAssertEqual(transport.body(3)["type"]?.string, "clicked")
    }

    func testTrackEventSwallowsNetworkErrors() async throws {
        let users = UsersAPI(http: makeHTTP(FakeTransport { _, _ in throw URLError(.timedOut) }))
        try await users.trackEvent("Opened")
    }

    func testLinks() throws {
        let schemes = try Agent44Links.parseDeepLinkSchemes([" MyApp:// ", "other:", ""])
        XCTAssertEqual(schemes, ["myapp", "other"])
        XCTAssertThrowsError(try Agent44Links.parseDeepLinkSchemes(["1bad"]))
        func u(_ s: String) -> URL { URL(string: s)! }
        XCTAssertTrue(Agent44Links.isAllowedContentLink(u("https://a.com/x"), schemes: []))
        XCTAssertTrue(Agent44Links.isAllowedContentLink(u("http://a.com"), schemes: []))
        XCTAssertTrue(Agent44Links.isAllowedContentLink(u("mailto:a@b.co"), schemes: []))
        XCTAssertTrue(Agent44Links.isAllowedContentLink(u("tel:+4420"), schemes: []))
        XCTAssertTrue(Agent44Links.isAllowedContentLink(u("myapp://open"), schemes: schemes))
        XCTAssertFalse(Agent44Links.isAllowedContentLink(u("javascript:alert(1)"), schemes: schemes))
        XCTAssertFalse(Agent44Links.isAllowedContentLink(u("file:///etc/passwd"), schemes: schemes))
        XCTAssertFalse(Agent44Links.isAllowedCampaignLink(u("http://a.com"), schemes: schemes))
        XCTAssertTrue(Agent44Links.isAllowedCampaignLink(u("myapp://x"), schemes: schemes))
        XCTAssertTrue(Agent44Links.isAllowedStoreLink(u("https://apps.apple.com/app/id1")))
        XCTAssertFalse(Agent44Links.isAllowedStoreLink(u("itms-apps://apps.apple.com/app/id1")))
        XCTAssertEqual(Agent44Links.region("en-GB"), "gb")
        XCTAssertEqual(Agent44Links.region("zh-Hant-TW"), "tw")
        XCTAssertNil(Agent44Links.region("en"))
        XCTAssertEqual(Agent44Links.poweredByURL.absoluteString, "https://agent44.ai/?utm_source=ios_sdk&utm_medium=referral&utm_campaign=powered_by")
        XCTAssertTrue(Agent44Links.isAllowedContentLink(Agent44Links.poweredByURL, schemes: []))
    }

    func testCompareVersions() {
        XCTAssertEqual(compareVersions("4.2", "4.2.0"), 0)
        XCTAssertEqual(compareVersions("4.10", "4.9"), 1)
        XCTAssertEqual(compareVersions("1.0.0-beta", "1.0.1"), -1)
        XCTAssertEqual(compareVersions("x", "0"), 0)
    }

    func testDeviceAttributes() {
        let d = DeviceContext(platform: "ios", appVersion: "2.0.0", build: "42", osVersion: "17.4", deviceModel: "iPhone15,2", locale: "en-GB")
        let a = d.attributes()
        XCTAssertEqual(Set(a.keys), ["platform", "app_version", "build", "os_version", "device_model", "locale", "sdk", "sdk_version"])
        XCTAssertEqual(a["sdk"]?.string, "ios")
        XCTAssertEqual(a["platform"]?.string, "ios")
    }

    func testISODates() {
        let micro = ISODate.parse("2026-11-25T10:04:05.123456+00:00")!
        let z = ISODate.parse("2026-11-25T10:04:05.123456Z")!
        XCTAssertEqual(micro.timeIntervalSince1970, z.timeIntervalSince1970, accuracy: 0.000001)
        let offset = ISODate.parse("2026-11-25T12:04:05+02:00")!
        XCTAssertEqual(offset.timeIntervalSince1970, ISODate.parse("2026-11-25T10:04:05Z")!.timeIntervalSince1970)
        XCTAssertNil(ISODate.parse("yesterday"))
        XCTAssertNotNil(ISODate.parse("2026-11-25"))
    }

    func testContrast() {
        XCTAssertEqual(onColor(for: RGBColor.defaultBrand), .white)
        XCTAssertEqual(onColor(for: RGBColor(hex: 0xFFD400)), .black)
        // Pure red: black scores higher by WCAG's ratio, but white is what reads.
        XCTAssertEqual(onColor(for: RGBColor(hex: 0xFF0000)), .white)
        XCTAssertEqual(onColor(for: RGBColor(hex: 0xFF8800)), .black)
        let yellow = RGBColor(hex: 0xFFD400)
        let readable = readableOn(yellow, .white)
        XCTAssertGreaterThanOrEqual(contrastRatio(readable, .white), 4.5)
        XCTAssertEqual(readableOn(RGBColor(hex: 0x14161A), .white), RGBColor(hex: 0x14161A))
        XCTAssertEqual(RGBColor.parse("#2f6bff"), RGBColor.defaultBrand)
        XCTAssertNil(RGBColor.parse("blue"))
    }

    func testStrings() {
        let s = Agent44Strings()
        XCTAssertEqual(s.articleCountLabel(1), "1 article")
        XCTAssertEqual(s.articleCountLabel(3), "3 articles")
        XCTAssertEqual(s.conversationWithLabel(" Acme "), "Acme support")
        XCTAssertEqual(s.conversationWithLabel(""), "Support")
        XCTAssertEqual(s.describe(Agent44Error("x")), s.offline)
        XCTAssertEqual(s.describe(Agent44Error("Too fast", statusCode: 429)), "Too fast")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = ISODate.parse("2026-11-25T12:00:00Z")!
        XCTAssertEqual(s.ago(now.addingTimeInterval(-30), now: now, calendar: calendar), "now")
        XCTAssertEqual(s.ago(now.addingTimeInterval(-300), now: now, calendar: calendar), "5m")
        XCTAssertEqual(s.ago(now.addingTimeInterval(-7200), now: now, calendar: calendar), "2h")
        XCTAssertEqual(s.ago(now.addingTimeInterval(-13 * 3600), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(s.ago(ISODate.parse("2026-03-12T12:00:00Z")!, now: now, calendar: calendar), "12 Mar")
        XCTAssertEqual(s.ago(ISODate.parse("2025-03-12T12:00:00Z")!, now: now, calendar: calendar), "12 Mar 2025")
    }

    func testPollPolicy() {
        let p = PollPolicy()
        XCTAssertEqual(p.next(failures: 0, suggested: nil), 4)
        XCTAssertEqual(p.next(failures: 0, suggested: 1), 2)
        XCTAssertEqual(p.next(failures: 0, suggested: 600), 60)
        XCTAssertEqual(p.next(failures: 1, suggested: 2), 8)
        XCTAssertEqual(p.next(failures: 9, suggested: nil), 60)
        XCTAssertEqual(p.soonAfterSend, 1)
    }
}
