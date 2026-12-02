import Foundation

/// The workspace's help center: published articles only, already filtered to this
/// device's platform and app version.
public struct HelpAPI: Sendable {
    let http: Agent44HTTP
    let device: @Sendable () -> DeviceContext
    let identity: IdentityStore

    /// Platform and app version: the server filters articles by them, so they belong in the
    /// URL (and the ETag cache key). No identifier is ever in a URL: the server reads the
    /// user from the `X-A44-User-Id` header every request carries.
    private func reader(_ extra: [String: String?] = [:]) -> [String: String?] {
        device().targeting().merging(extra) { _, new in new }
    }

    /// Nil when the workspace has no help center for the app (a 404).
    public func info() async throws -> HelpCenterInfo? {
        do {
            return HelpCenterInfo.from(try await http.getJSON("/v1/help"))
        } catch let error as Agent44Error where error.isNotFound {
            return nil
        }
    }

    /// All collections of a tab (default: the first), flat; nest them by `parentId`.
    public func collections(tabId: String? = nil) async throws -> [HelpCollection] {
        let json = try await http.getJSON("/v1/help/collections", query: reader(["tab": tabId]))
        return list(json["collections"], HelpCollection.from)
    }

    /// The articles of a tab or collection, or the featured ones.
    public func articles(tabId: String? = nil, collectionId: String? = nil, featured: Bool = false) async throws -> [HelpArticleSummary] {
        let json = try await http.getJSON("/v1/help/articles", query: reader(["tab": tabId, "collection": collectionId, "featured": featured ? "1" : nil]))
        return list(json["articles"], HelpArticleSummary.from)
    }

    /// One article with its body; a 404 when it isn't for this device.
    public func article(_ id: String) async throws -> HelpArticle {
        let json = try await http.getJSON("/v1/help/articles/\(ConversationsAPI.encode(id))", query: reader())
        guard let article = HelpArticle.from(json) else { throw Agent44Error("Article not found", statusCode: 404) }
        return article
    }

    /// Full-text search; up to 20 results. A query under 2 characters returns nothing
    /// without asking agent44.
    public func search(_ query: String) async throws -> [HelpArticleSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count < 2 { return [] }
        let json = try await http.getJSON("/v1/help/search", query: reader(["q": String(q.prefix(200))]), cache: false)
        return list(json["results"], HelpArticleSummary.from)
    }

    /// "Was this helpful?": -1, 0 or 1 (clamped). One per device per article.
    public func feedback(articleId: String, rating: Int, comment: String? = nil) async throws {
        var payload: JSONObject = ["rating": .number(Double(min(max(rating, -1), 1))), "device_id": .string(await identity.anonymousId)]
        if let c = comment?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { payload["comment"] = .string(c) }
        try await http.postJSON("/v1/help/articles/\(ConversationsAPI.encode(articleId))/feedback", body: .object(payload))
    }

    /// Records that the article was read. Never throws.
    public func trackView(_ articleId: String) async { await event("article_view", articleId) }

    /// Records a tap on "contact us" (from `articleId`, if any). Never throws.
    public func trackContactClick(_ articleId: String? = nil) async { await event("contact_click", articleId) }

    private func event(_ type: String, _ articleId: String?) async {
        var payload: JSONObject = ["type": .string(type)]
        if let articleId { payload["article_id"] = .string(articleId) }
        do {
            try await http.postJSON("/v1/help/events", body: .object(payload))
        } catch {
            Agent44Log.error(.tracking, error, "agent44: recording \(type) failed: \(error)")
        }
    }

    /// Ask AI: an answer from the help center, streamed. Always ends with exactly one
    /// `.done` or `.failed`, and never throws: a dropped connection, a stall or a stream
    /// that closes mid-answer is a `.failed` with its reason.
    public func ask(_ question: String) -> AsyncStream<AskEvent> {
        let http = self.http
        let identity = self.identity
        let query = reader()
        return AsyncStream { continuation in
            let task = Task {
                let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                if q.count < 3 {
                    continuation.yield(.failed(AskFailed(limited: false, message: "Ask a question of at least 3 characters")))
                    continuation.finish()
                    return
                }
                let failed: AskFailed
                do {
                    let body: JSONValue = ["question": .string(String(q.prefix(300))), "device_id": .string(await identity.anonymousId)]
                    let lines = try await http.postNDJSON("/v1/help/ask", body: body, query: query)
                    for try await line in lines {
                        // Nil for lines the SDK doesn't know, such as the `{"status":"thinking"}` heartbeat.
                        guard let event = Self.parseAskEvent(line) else { continue }
                        continuation.yield(event)
                        if event.isFinal {
                            continuation.finish()
                            return
                        }
                    }
                    failed = AskFailed(limited: false, message: "The answer was cut off", reason: .interrupted)
                    Agent44Log.error(.askAi, Agent44Error("The answer was cut off"), "agent44: an Ask AI answer was cut off")
                } catch let error as Agent44Error {
                    failed = AskFailed(limited: error.isRateLimited, message: error.message, reason: error.isNetworkError ? .network : .rejected)
                    // Over the limits is the help center working as set up, not a failure.
                    if !error.isRateLimited { Agent44Log.error(.askAi, error, "agent44: Ask AI failed: \(error)") }
                } catch {
                    failed = AskFailed(limited: false, message: "Something went wrong", reason: .unexpected)
                    Agent44Log.error(.askAi, error, "agent44: Ask AI failed: \(error)")
                }
                continuation.yield(.failed(failed))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One NDJSON line of `/v1/help/ask` as an event.
    public static func parseAskEvent(_ json: JSONObject) -> AskEvent? {
        if json["sources"]?.array != nil { return .sources(list(json["sources"], AskSource.from)) }
        if let delta = json["delta"]?.string { return .delta(delta) }
        if json["done"]?.bool == true { return .done(answered: boolean(json["answered"]), answerId: str(json["answerId"])) }
        if let error = json["error"]?.string {
            return .failed(AskFailed(limited: error == "limit", message: strOr(json["message"], "AI answers are unavailable right now")))
        }
        return nil
    }
}
