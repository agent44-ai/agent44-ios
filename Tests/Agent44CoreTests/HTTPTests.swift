import Foundation
import XCTest

@testable import Agent44Core

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

final class HTTPTests: XCTestCase {
    func testSendsKeyUserAgentAndIdentityHeaders() async throws {
        let transport = FakeTransport { _, _ in json(200, ["ok": true]) }
        let http = makeHTTP(transport, identity: ["X-A44-Anonymous-Id": "anon1234", "X-A44-User-Id": "u1", "X-A44-User-Hash": "ab"])
        _ = try await http.getJSON("/v1/messenger")
        let r = transport.requests[0]
        XCTAssertEqual(r.url?.absoluteString, "https://api.test/v1/messenger")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer \(testKey)")
        XCTAssertEqual(r.value(forHTTPHeaderField: "User-Agent"), "agent44-ios/\(agent44SDKVersion)")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-SDK"), "ios")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-SDK-Version"), agent44SDKVersion)
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-Platform"), "ios")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-Anonymous-Id"), "anon1234")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-User-Id"), "u1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-A44-User-Hash"), "ab")
    }

    func testQueryLeavesOutEmptyValuesAndEncodesPlus() {
        let http = makeHTTP(FakeTransport { _, _ in json(200, [:]) })
        let url = http.url("/v1/help/search", ["q": "a+b c", "tab": nil, "x": ""])
        XCTAssertEqual(url.absoluteString, "https://api.test/v1/help/search?q=a%2Bb%20c")
    }

    func testETagRevalidatesAndReturnsTheRememberedBody() async throws {
        let transport = FakeTransport { request, n in
            if n == 1 { return json(200, ["name": "Acme"], headers: ["ETag": "\"v1\""]) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"v1\"")
            return HTTPResponse(statusCode: 304)
        }
        let http = makeHTTP(transport)
        let first = try await http.getJSON("/v1/messenger")
        let second = try await http.getJSON("/v1/messenger")
        XCTAssertEqual(first, second)
        XCTAssertEqual(second["name"]?.string, "Acme")
    }

    func testGetsRetryServerErrorsAndNetworkErrors() async throws {
        let transport = FakeTransport { _, n in
            if n == 1 { throw URLError(.timedOut) }
            if n == 2 { return json(503, ["error": "busy"], headers: ["Retry-After": "0"]) }
            return json(200, ["ok": true])
        }
        let http = makeHTTP(transport)
        let body = try await http.getJSON("/v1/conversations")
        XCTAssertEqual(body["ok"]?.bool, true)
        XCTAssertEqual(transport.requests.count, 3)
    }

    func testGetsGiveUpAfterTheRetries() async {
        let transport = FakeTransport { _, _ in json(500, ["error": "Down"]) }
        do {
            _ = try await makeHTTP(transport).getJSON("/v1/x")
            XCTFail()
        } catch let e as Agent44Error {
            XCTAssertEqual(e.statusCode, 500)
            XCTAssertEqual(e.message, "Down")
        } catch { XCTFail("\(error)") }
        XCTAssertEqual(transport.requests.count, 3)
    }

    func testWritesAreNeverRetried() async {
        let transport = FakeTransport { _, _ in json(503, ["error": "busy"]) }
        do {
            try await makeHTTP(transport).postJSON("/v1/conversations", body: ["body": "hi"])
            XCTFail()
        } catch {}
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testNetworkErrorsHaveNoStatus() async {
        let transport = FakeTransport { _, _ in throw URLError(.notConnectedToInternet) }
        do {
            try await makeHTTP(transport).postJSON("/v1/identify", body: [:])
            XCTFail()
        } catch let e as Agent44Error {
            XCTAssertTrue(e.isNetworkError)
        } catch { XCTFail("\(error)") }
    }

    func testNonJSONIsAnUnexpectedResponseWithItsStatus() async {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 200, body: Data("<html>portal</html>".utf8)) }
        do {
            _ = try await makeHTTP(transport).getJSON("/v1/messenger")
            XCTFail()
        } catch let e as Agent44Error {
            XCTAssertEqual(e.message, "Unexpected response")
            XCTAssertEqual(e.statusCode, 200)
            XCTAssertFalse(e.isNetworkError)
        } catch { XCTFail("\(error)") }
    }

    func testIdentityOverrideReplacesTheStoredHeaders() async throws {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 204) }
        let http = makeHTTP(transport)
        let result = try await http.postJSON("/v1/identify", body: [:], identity: ["X-A44-Anonymous-Id": "a", "X-A44-User-Id": "new"])
        XCTAssertNil(result)
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "X-A44-User-Id"), "new")
    }

    func testDeleteSendsTheTokenInTheBody() async throws {
        let transport = FakeTransport { _, _ in HTTPResponse(statusCode: 204) }
        try await DevicesAPI(http: makeHTTP(transport), device: { DeviceContext() }).unregister("abc")
        XCTAssertEqual(transport.requests[0].httpMethod, "DELETE")
        XCTAssertEqual(transport.requests[0].url?.path, "/v1/push/devices")
        XCTAssertEqual(transport.body(0)["token"]?.string, "abc")
    }

    func testUploadIsMultipart() async throws {
        let transport = FakeTransport { _, _ in json(200, ["id": "att1", "name": "a.png", "type": "image/png", "size": 3]) }
        let api = ConversationsAPI(http: makeHTTP(transport))
        let uploaded = try await api.upload(data: Data([1, 2, 3]), filename: "a.png", contentType: "image/png")
        XCTAssertEqual(uploaded.id, "att1")
        let r = transport.requests[0]
        XCTAssertTrue(r.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data; boundary="))
        XCTAssertTrue(String(decoding: r.httpBody!, as: UTF8.self).contains("name=\"file\"; filename=\"a.png\""))
    }

    func testUploadRefusesTypesAndSizesBeforeSending() async {
        let transport = FakeTransport { _, _ in json(200, [:]) }
        let api = ConversationsAPI(http: makeHTTP(transport))
        do {
            _ = try await api.upload(data: Data(), filename: "a.exe", contentType: "application/x-msdownload")
            XCTFail()
        } catch let e as Agent44Error { XCTAssertEqual(e.statusCode, 415) } catch { XCTFail() }
        do {
            _ = try await api.upload(data: Data(count: ConversationsAPI.maxAttachmentBytes + 1), filename: "a.png", contentType: "image/png")
            XCTFail()
        } catch let e as Agent44Error { XCTAssertEqual(e.statusCode, 413) } catch { XCTFail() }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testPollAfterHeaderIsRead() async throws {
        let transport = FakeTransport { _, _ in
            json(200, ["conversation": conversation("c1"), "messages": [], "has_more": true], headers: ["X-A44-Poll-After": "7"])
        }
        let thread = try await ConversationsAPI(http: makeHTTP(transport)).get("c1", since: "2026-11-25T10:00:00.123456+00:00")
        XCTAssertEqual(thread.pollAfter, 7)
        XCTAssertTrue(thread.hasMore)
        XCTAssertEqual(ConversationsAPI.pollAfter("0"), nil)
        XCTAssertEqual(ConversationsAPI.pollAfter("3601"), nil)
        XCTAssertEqual(ConversationsAPI.pollAfter(" 12 "), 12)
        XCTAssertTrue(transport.requests[0].url!.absoluteString.contains("since=2026-11-25T10:00:00.123456%2B00:00"))
    }

    func testGetRefusesBadPagingArguments() async {
        let api = ConversationsAPI(http: makeHTTP(FakeTransport { _, _ in json(200, [:]) }))
        do { _ = try await api.get("c", since: "a", before: "b"); XCTFail() } catch { XCTAssertTrue(error is Agent44ArgumentError) }
        do { _ = try await api.get("c", beforeId: "m"); XCTFail() } catch { XCTAssertTrue(error is Agent44ArgumentError) }
        do { _ = try await api.get("c", limit: 0); XCTFail() } catch { XCTAssertTrue(error is Agent44ArgumentError) }
    }

    func testAnswersGoAsChoiceAndReplyTo() async throws {
        let transport = FakeTransport { _, _ in json(200, ["message": message("m2", "user", at: "2026-11-25T10:00:01Z")]) }
        _ = try await ConversationsAPI(http: makeHTTP(transport)).send(
            "c1", body: "Billing", answer: ContentAnswer(id: "topic", value: "billing", messageId: "m1"), clientId: "cid")
        let body = transport.body(0)
        XCTAssertEqual(body["reply_to"]?.string, "m1")
        XCTAssertEqual(body["choice"]?["id"]?.string, "topic")
        XCTAssertEqual(body["choice"]?["value"]?.string, "billing")
        XCTAssertEqual(body["client_id"]?.string, "cid")
        XCTAssertEqual(transport.requests[0].url?.path, "/v1/conversations/c1/messages")
    }
}

/// The real `URLSessionTransport`, against a `URLProtocol` stub.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, [String: String], Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, headers, data) = Self.handler!(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class URLSessionTransportTests: XCTestCase {
    func testSendsThroughURLSession() async throws {
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(testKey)")
            return (200, ["Content-Type": "application/json", "ETag": "\"x\""], Data(#"{"name":"Acme"}"#.utf8))
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let http = Agent44HTTP(baseURL: URL(string: "https://api.test")!, publicKey: testKey, identityHeaders: { [:] }, transport: URLSessionTransport(configuration: config))
        let (body, headers) = try await http.getJSONWithHeaders("/v1/messenger")
        XCTAssertEqual(body["name"]?.string, "Acme")
        XCTAssertEqual(headers["etag"], "\"x\"")
    }
}
