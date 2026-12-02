import Foundation
import XCTest

@testable import Agent44Core

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A transport that answers from a handler and records every request.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Int) throws -> HTTPResponse

    init(_ handler: @escaping Handler) { self.handler = handler }

    private let lock = NSLock()
    private let handler: Handler
    private var _requests: [URLRequest] = []
    /// NDJSON chunks for `stream`, by request path.
    var streams: [String: (Int, [String])] = [:]

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let n = lock.withLock { () -> Int in
            _requests.append(request)
            return _requests.count
        }
        return try handler(request, n)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPResponse, AsyncThrowingStream<Data, Error>) {
        let entry = lock.withLock { () -> (Int, [String])? in
            _requests.append(request)
            return streams[request.url!.path]
        }
        guard let (status, chunks) = entry else { throw URLError(.notConnectedToInternet) }
        let stream = AsyncThrowingStream<Data, Error> { c in
            for chunk in chunks { c.yield(Data(chunk.utf8)) }
            c.finish()
        }
        return (HTTPResponse(statusCode: status), stream)
    }

    func paths() -> [String] { requests.map { "\($0.httpMethod ?? "GET") \($0.url!.path)" } }

    func body(_ i: Int) -> JSONObject { JSONCoding.decode(requests[i].httpBody ?? Data())?.object ?? [:] }
}

func json(_ status: Int, _ value: JSONValue, headers: [String: String] = [:]) -> HTTPResponse {
    HTTPResponse(statusCode: status, headers: headers, body: JSONCoding.encode(value))
}

let testKey = "a44_pub_test_0123456789abcdef"

func makeHTTP(_ transport: FakeTransport, identity: [String: String] = ["X-A44-Anonymous-Id": "anon1234"]) -> Agent44HTTP {
    Agent44HTTP(
        baseURL: URL(string: "https://api.test/")!, publicKey: testKey, identityHeaders: { identity }, transport: transport, backoff: { _ in 0 })
}

@MainActor
func makeClient(_ transport: FakeTransport, storage: MemoryStorage = MemoryStorage()) async throws -> Agent44Client {
    try await Agent44Client.create(
        publicKey: testKey, baseURL: URL(string: "https://api.test")!, storage: storage, transport: transport,
        device: DeviceContext(platform: "ios", appVersion: "2.0.0", build: "42", osVersion: "17.4", deviceModel: "iPhone15,2", locale: "en-GB", bundleId: "com.example.app"))
}

func fixture(_ name: String) throws -> Data {
    let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
    return try Data(contentsOf: url)
}

func message(_ id: String, _ author: String = "teammate", at time: String, clientId: String? = nil, body: String = "hi") -> JSONValue {
    var o: JSONObject = ["id": .string(id), "author": .string(author), "body": .string(body), "created_at": .string(time)]
    if let clientId { o["client_id"] = .string(clientId) }
    return .object(o)
}

func conversation(_ id: String, status: String = "open", unread: Bool = false, typing: JSONValue? = nil) -> JSONValue {
    var o: JSONObject = [
        "id": .string(id), "status": .string(status), "channel": "sdk", "created_at": "2026-11-25T10:00:00.000000+00:00",
        "last_message_at": "2026-11-25T10:00:00.000000+00:00", "unread": .bool(unread),
    ]
    if let typing { o["typing"] = typing }
    return .object(o)
}

/// Waits until `condition` holds, for up to `timeout` seconds.
@MainActor
func eventually(_ timeout: TimeInterval = 3, _ condition: @MainActor () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await condition() { return }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("condition not met in \(timeout) s", file: file, line: line)
}
