import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A response from the network: status, headers (lowercase names) and body.
public struct HTTPResponse: Sendable {
    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last })
        self.body = body
    }

    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data
}

/// What carries the SDK's requests. `URLSessionTransport` in apps; tests pass their own.
public protocol HTTPTransport: Sendable {
    /// Sends `request` and returns the whole response. Throws for a network error.
    func send(_ request: URLRequest) async throws -> HTTPResponse

    /// Sends `request` and returns the status and headers once they arrive, with the body
    /// as it streams in. Throws for a network error before the headers.
    func stream(_ request: URLRequest) async throws -> (HTTPResponse, AsyncThrowingStream<Data, Error>)
}

/// The one place the SDK talks HTTP to `api.agent44.ai`.
///
/// * `Authorization: Bearer <public key>` and the identity headers on every request.
/// * GETs remember each URL's `ETag` and send `If-None-Match`; a 304 returns the
///   remembered body, so polling an unchanged conversation costs almost nothing.
/// * Errors become `Agent44Error` with the server's `{"error"}` message. A response that
///   isn't the JSON expected is `Agent44Error("Unexpected response")` with its status, so
///   it's never mistaken for a network error.
/// * GETs retry network errors, 429 and 5xx with backoff (or `Retry-After`); writes never
///   retry, so a message can't be sent twice.
/// * A 401 `identity_token_expired` for a request sent as the stored identity asks the
///   token refresher (`setTokenRefresher`) for a fresh token and sends the request again,
///   once, with the new identity headers (and the same body, so a message keeps its `client_id`).
/// * `timeout` bounds each request until its response headers; a streamed body also fails
///   when no bytes arrive for `streamIdleTimeout`.
public actor Agent44HTTP {
    public init(
        baseURL: URL,
        publicKey: String,
        identityHeaders: @escaping @Sendable () async -> [String: String],
        transport: HTTPTransport? = nil,
        maxRetries: Int = 2,
        timeout: TimeInterval = 30,
        streamIdleTimeout: TimeInterval = 30,
        backoff: (@Sendable (Int) -> TimeInterval)? = nil
    ) {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        self.base = base
        self.publicKey = publicKey
        self.identityHeaders = identityHeaders
        self.transport = transport ?? URLSessionTransport()
        self.maxRetries = maxRetries
        self.timeout = timeout
        self.streamIdleTimeout = streamIdleTimeout
        self.backoff = backoff ?? { attempt in 0.4 * Double(1 << attempt) }
    }

    private let base: String
    public nonisolated let publicKey: String
    private let identityHeaders: @Sendable () async -> [String: String]
    private let transport: HTTPTransport
    let maxRetries: Int
    let timeout: TimeInterval
    let streamIdleTimeout: TimeInterval
    private let backoff: @Sendable (Int) -> TimeInterval

    /// Asked when agent44 answers 401 `identity_token_expired`: true once the identity holds a
    /// fresh sign-in token, so the request can go again. The client shares one refresh between
    /// requests refused at the same time.
    private var tokenRefresher: (@Sendable () async -> Bool)?

    public func setTokenRefresher(_ refresher: (@Sendable () async -> Bool)?) {
        tokenRefresher = refresher
    }

    private var etags: [String: (etag: String, body: JSONObject)] = [:]
    private var etagOrder: [String] = []
    private static let maxCached = 100

    public static let userAgent = "agent44-ios/\(agent44SDKVersion)"

    /// Sent on every request so agent44 knows which SDK, version and OS made it (the same
    /// three headers in every agent44 SDK): the app's "SDK versions in use" and the
    /// contact's `sdk` / `sdk_version` / `platform` attributes.
    public static let sdkHeaders = [
        "X-A44-SDK": "ios",
        "X-A44-SDK-Version": agent44SDKVersion,
        "X-A44-Platform": "ios",
    ]

    /// The URL for `path` with `query`; nil and empty values are left out.
    public nonisolated func url(_ path: String, _ query: [String: String?] = [:]) -> URL {
        var components = URLComponents(string: base + path)!
        let items = query.compactMap { key, value -> URLQueryItem? in
            guard let value, !value.isEmpty else { return nil }
            return URLQueryItem(name: key, value: value)
        }.sorted { $0.name < $1.name }
        if !items.isEmpty {
            components.queryItems = (components.queryItems ?? []) + items
            // URLComponents leaves `+` alone in queries; servers read it as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    /// The headers for a request: `identity` replaces the current identity headers.
    func headers(json: Bool = false, identity: [String: String]? = nil) async -> [String: String] {
        var h = [
            "Authorization": "Bearer \(publicKey)",
            "Accept": "application/json",
            "User-Agent": Self.userAgent,
        ]
        h.merge(Self.sdkHeaders) { _, new in new }
        if json { h["Content-Type"] = "application/json" }
        let id: [String: String]
        if let identity { id = identity } else { id = await identityHeaders() }
        h.merge(id) { _, new in new }
        return h
    }

    private func request(_ url: URL, method: String, headers: [String: String], body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = method
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = body
        return r
    }

    // MARK: Requests

    /// GET a JSON object. With `cache`, a 304 returns the last body for this URL.
    public func getJSON(_ path: String, query: [String: String?] = [:], cache: Bool = true) async throws -> JSONObject {
        try await getJSONWithHeaders(path, query: query, cache: cache).body
    }

    /// `getJSON`, with the response's headers (lowercase names).
    public func getJSONWithHeaders(_ path: String, query: [String: String?] = [:], cache: Bool = true) async throws
        -> (body: JSONObject, headers: [String: String])
    {
        let url = url(path, query)
        let key = url.absoluteString
        let remembered = cache ? etags[key] : nil
        let response = try await refreshingToken {
            var h = await self.headers()
            if let remembered { h["If-None-Match"] = remembered.etag }
            return try await self.withRetries(self.request(url, method: "GET", headers: h))
        }
        if response.statusCode == 304, let remembered { return (remembered.body, response.headers) }
        let body = try Self.decode(response)
        if cache, let etag = response.headers["etag"] {
            if etags[key] == nil {
                if etagOrder.count >= Self.maxCached { etags[etagOrder.removeFirst()] = nil }
                etagOrder.append(key)
            }
            etags[key] = (etag, body)
        }
        return (body, response.headers)
    }

    /// POST JSON. Returns the decoded body, or nil for 204. `identity` replaces the
    /// identity headers for this request (a sign-in that isn't kept yet).
    @discardableResult
    public func postJSON(_ path: String, body: JSONValue? = nil, query: [String: String?] = [:], identity: [String: String]? = nil)
        async throws -> JSONObject?
    {
        let data = body.map(JSONCoding.encode)
        let url = url(path, query)
        // A sign-in not kept yet carries its own token: nothing stored to refresh.
        let response = try await refreshingToken(refresh: identity == nil) {
            try await self.send(self.request(url, method: "POST", headers: await self.headers(json: true, identity: identity), body: data))
        }
        if response.statusCode == 204 || response.body.isEmpty {
            try Self.check(response)
            return nil
        }
        return try Self.decode(response)
    }

    /// DELETE, with `body` as JSON when given (identifiers like a push token go in the
    /// body, not the path, so they stay out of access logs). Never retried.
    public func delete(_ path: String, body: JSONValue? = nil) async throws {
        let data = body.map(JSONCoding.encode)
        let url = url(path)
        let response = try await refreshingToken {
            try await self.send(self.request(url, method: "DELETE", headers: await self.headers(json: data != nil), body: data))
        }
        try Self.check(response)
    }

    /// multipart/form-data upload with one file field.
    public func upload(_ path: String, field: String, data: Data, filename: String, contentType: String) async throws -> JSONObject {
        let boundary = "agent44-\(UUID().uuidString)"
        let safeName = filename.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let url = url(path)
        let response = try await refreshingToken {
            var h = await self.headers()
            h["Content-Type"] = "multipart/form-data; boundary=\(boundary)"
            return try await self.send(self.request(url, method: "POST", headers: h, body: body))
        }
        return try Self.decode(response)
    }

    /// POST JSON and read the answer as newline-delimited JSON, one object per line.
    ///
    /// Every error is an `Agent44Error`: a network error when the request fails, the
    /// connection drops mid-body, or the server stops sending for `streamIdleTimeout`.
    /// Lines that aren't JSON objects are skipped.
    public func postNDJSON(_ path: String, body: JSONValue, query: [String: String?] = [:]) async throws -> AsyncThrowingStream<JSONObject, Error> {
        do {
            return try await streamNDJSON(path, body: body, query: query)
        } catch let error as Agent44Error where error.isTokenExpired {
            // Refused before a line came: a fresh sign-in token may let it through, once.
            guard await freshToken() else { throw error }
            return try await streamNDJSON(path, body: body, query: query)
        }
    }

    private func streamNDJSON(_ path: String, body: JSONValue, query: [String: String?]) async throws -> AsyncThrowingStream<JSONObject, Error> {
        var h = await headers(json: true)
        h["Accept"] = "application/x-ndjson"
        let req = request(url(path, query), method: "POST", headers: h, body: JSONCoding.encode(body))
        let head: HTTPResponse
        let chunks: AsyncThrowingStream<Data, Error>
        do {
            (head, chunks) = try await transport.stream(req)
        } catch {
            throw Agent44Error.network(error)
        }
        let idle = streamIdleTimeout
        let timed = IdleTimeout.wrap(chunks, idle: idle)
        if head.statusCode >= 400 {
            var data = Data()
            do {
                for try await chunk in timed { data.append(chunk) }
            } catch {}
            try Self.check(HTTPResponse(statusCode: head.statusCode, headers: head.headers, body: data))
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var splitter = NDJSONSplitter()
                do {
                    for try await chunk in timed {
                        for line in splitter.push(chunk) {
                            if let object = NDJSONSplitter.parse(line) { continuation.yield(object) }
                        }
                    }
                    for line in splitter.finish() {
                        if let object = NDJSONSplitter.parse(line) { continuation.yield(object) }
                    }
                    continuation.finish()
                } catch let error as Agent44Error {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: Agent44Error.network(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// GET JSON from a public URL outside agent44 (Apple's app lookup): none of the SDK's
    /// headers, so the key and identity stay with agent44; no cache, no retries.
    public func getPublicJSON(_ url: URL, timeout: TimeInterval = 10) async throws -> JSONValue {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let response: HTTPResponse
        do {
            response = try await transport.send(r)
        } catch {
            throw Agent44Error("Couldn't reach \(url.host ?? "the server")", cause: String(describing: error))
        }
        if response.statusCode >= 400 { throw Agent44Error("Request failed (\(response.statusCode))", statusCode: response.statusCode) }
        guard let decoded = JSONCoding.decode(response.body) else { throw Agent44Error("Unexpected response", statusCode: response.statusCode) }
        return decoded
    }

    // MARK: Internals

    /// Runs `run`, and once more after the token refresher found a fresh token when the answer
    /// is 401 `identity_token_expired`. `run` must build its headers on each call.
    private func refreshingToken(refresh: Bool = true, _ run: () async throws -> HTTPResponse) async throws -> HTTPResponse {
        let response = try await run()
        guard refresh, response.statusCode == 401,
            JSONCoding.decode(response.body)?.object?["code"]?.string == "identity_token_expired",
            await freshToken()
        else { return response }
        return try await run()
    }

    private func freshToken() async -> Bool {
        guard let refresher = tokenRefresher else { return false }
        return await refresher()
    }

    private func withRetries(_ request: URLRequest) async throws -> HTTPResponse {
        var attempt = 0
        while true {
            do {
                let response = try await transport.send(request)
                let retryable = response.statusCode == 429 || response.statusCode >= 500
                if !retryable || attempt >= maxRetries { return response }
                try await Self.sleep(Self.retryAfter(response) ?? backoff(attempt))
            } catch let error as CancellationError {
                throw error
            } catch {
                if attempt >= maxRetries { throw Agent44Error.network(error) }
                try await Self.sleep(backoff(attempt))
            }
            attempt += 1
        }
    }

    private func send(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            return try await transport.send(request)
        } catch {
            throw Agent44Error.network(error)
        }
    }

    static func sleep(_ seconds: TimeInterval) async throws {
        if seconds > 0 { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    }

    static func retryAfter(_ response: HTTPResponse) -> TimeInterval? {
        guard let raw = response.headers["retry-after"], let seconds = Int(raw.trimmingCharacters(in: .whitespaces)) else { return nil }
        return TimeInterval(min(max(seconds, 1), 30))
    }

    static func check(_ response: HTTPResponse) throws {
        guard response.statusCode >= 400 else { return }
        var message = "Request failed (\(response.statusCode))"
        var code: String?
        var body: JSONObject?
        let text = String(decoding: response.body, as: UTF8.self)
        if let decoded = JSONCoding.decode(response.body) {
            if let error = decoded["error"]?.string { message = error }
            code = decoded["code"]?.string
            body = decoded.object
        } else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.count < 300 { message = trimmed }
        }
        throw Agent44Error(message, statusCode: response.statusCode, code: code, body: body)
    }

    /// A successful response's JSON object; anything else (HTML, a JSON array, bytes that
    /// aren't UTF-8) is `Agent44Error("Unexpected response")`, never a network error.
    static func decode(_ response: HTTPResponse) throws -> JSONObject {
        try check(response)
        if response.body.isEmpty { return [:] }
        guard let object = JSONCoding.decode(response.body)?.object else {
            throw Agent44Error("Unexpected response", statusCode: response.statusCode)
        }
        return object
    }
}

/// Splits a byte stream into lines, across chunk boundaries.
package struct NDJSONSplitter {
    private var buffer = Data()

    package init() {}

    package mutating func push(_ chunk: Data) -> [String] {
        buffer.append(chunk)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<newline]
            lines.append(String(decoding: line, as: UTF8.self))
            buffer = Data(buffer[buffer.index(after: newline)...])
        }
        return lines
    }

    package mutating func finish() -> [String] {
        defer { buffer = Data() }
        return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)]
    }

    /// One line as a JSON object, or nil (blank, not JSON, not an object).
    package static func parse(_ line: String) -> JSONObject? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        return JSONCoding.decode(Data(trimmed.utf8))?.object
    }
}

/// Ends a stream with a network error when no chunk arrives for `idle` seconds.
enum IdleTimeout {
    static func wrap(_ source: AsyncThrowingStream<Data, Error>, idle: TimeInterval) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let last = Locked(Date())
            let reader = Task {
                do {
                    for try await chunk in source {
                        last.set(Date())
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error is Agent44Error ? error : Agent44Error.network(error))
                }
            }
            let watchdog = Task {
                while !Task.isCancelled {
                    let wait = idle - Date().timeIntervalSince(last.get())
                    if wait <= 0 {
                        continuation.finish(throwing: Agent44Error("Couldn't reach agent44", cause: "No data from agent44 for \(Int(idle)) s"))
                        reader.cancel()
                        return
                    }
                    try? await Task.sleep(nanoseconds: UInt64(min(wait, 1) * 1_000_000_000))
                }
            }
            continuation.onTermination = { _ in
                reader.cancel()
                watchdog.cancel()
            }
        }
    }
}

/// The SDK's own `URLSession`: no cookies, no URL cache, so nothing about the user stays
/// in the app's shared storage.
public final class URLSessionTransport: NSObject, HTTPTransport, @unchecked Sendable {
    public init(configuration: URLSessionConfiguration? = nil) {
        let config = configuration ?? {
            let c = URLSessionConfiguration.ephemeral
            c.httpCookieStorage = nil
            c.httpShouldSetCookies = false
            c.urlCache = nil
            c.requestCachePolicy = .reloadIgnoringLocalCacheData
            return c
        }()
        self.configuration = config
        self.session = URLSession(configuration: config)
        super.init()
    }

    private let configuration: URLSessionConfiguration
    private let session: URLSession

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let http = response as? HTTPURLResponse {
                    continuation.resume(returning: HTTPResponse(statusCode: http.statusCode, headers: Self.headers(http), body: data ?? Data()))
                } else {
                    continuation.resume(throwing: URLError(.badServerResponse))
                }
            }
            task.resume()
        }
    }

    public func stream(_ request: URLRequest) async throws -> (HTTPResponse, AsyncThrowingStream<Data, Error>) {
        let delegate = StreamDelegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        let (chunks, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        delegate.chunks = continuation
        continuation.onTermination = { _ in
            task.cancel()
            session.finishTasksAndInvalidate()
        }
        let head: HTTPResponse = try await withCheckedThrowingContinuation { headContinuation in
            delegate.head = headContinuation
            task.resume()
        }
        return (head, chunks)
    }

    static func headers(_ response: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let k = key as? String, let v = value as? String { out[k.lowercased()] = v }
        }
        return out
    }
}

private final class StreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    var head: CheckedContinuation<HTTPResponse, Error>?
    var chunks: AsyncThrowingStream<Data, Error>.Continuation?

    private func takeHead() -> CheckedContinuation<HTTPResponse, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let h = head
        head = nil
        return h
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse {
            takeHead()?.resume(returning: HTTPResponse(statusCode: http.statusCode, headers: URLSessionTransport.headers(http)))
            completionHandler(.allow)
        } else {
            takeHead()?.resume(throwing: URLError(.badServerResponse))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        chunks?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            takeHead()?.resume(throwing: error)
            chunks?.finish(throwing: error)
        } else {
            takeHead()?.resume(throwing: URLError(.badServerResponse))
            chunks?.finish()
        }
        session.finishTasksAndInvalidate()
    }
}
