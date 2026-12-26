import Foundation

/// One item in a chat: a stored message, a message the app showed (local or welcome), or
/// one of the user's messages on its way.
public struct ChatEntry: Sendable, Equatable, Identifiable {
    public enum Origin: Sendable, Equatable {
        case server
        case local
        case outgoing(OutgoingStatus, error: Agent44Error?)
    }

    public let id: String
    public let origin: Origin
    public let author: MessageAuthor
    public let authorName: String?
    public let authorAvatarUrl: String?
    /// For the team's side: the AI agent or a workflow (`Message.senderKind`).
    public let senderKind: SenderKind?
    public let body: String
    public let attachments: [Attachment]
    /// Files of a message on its way: their bytes when picked this run.
    public let outgoingAttachments: [OutgoingAttachment]
    public let sources: [MessageSource]
    public let content: MessageContent?
    public let createdAt: Date
    /// The user's message's client id, for "Try again" and "Delete".
    public let clientId: String?

    public var isLocal: Bool { origin == .local }
    public var isFromUser: Bool { author == .user }
    public var isOutgoing: Bool { if case .outgoing = origin { return true }; return false }
    public var isFailed: Bool { if case .outgoing(.failed, _) = origin { return true }; return false }
    public var isAgent: Bool { author == .agent }
    /// Written by the AI agent: drawn with its face and the AI label. A workflow's messages
    /// speak as the workspace.
    /// Written by the AI agent. The app's own messages (`showMessage`, the welcome messages) are
    /// never labelled "AI": they speak for the team, as in the other SDKs.
    public var isAiAgent: Bool { author == .agent && senderKind != .workflow && origin != .local }
    /// From the messenger's starter, drawn before the conversation exists.
    public var isStarter: Bool { id.hasPrefix(Self.starterPrefix) }

    static let starterPrefix = "starter_"

    static func from(_ m: Message, content: MessageContent?) -> ChatEntry {
        let c = content ?? m.content
        // A quick-reply question's body also lists its choices, for apps that can't draw
        // them: the chips do that here, so the bubble shows the question alone.
        var body = m.body
        if case .picker(let p)? = c, p.isQuickReplies { body = p.text }
        // A confirm card draws its own title and words.
        if case .confirm? = c { body = "" }
        return ChatEntry(
            id: m.id, origin: .server, author: m.author, authorName: m.authorName, authorAvatarUrl: m.authorAvatarUrl,
            senderKind: m.senderKind, body: body, attachments: m.attachments, outgoingAttachments: [], sources: m.sources, content: c,
            createdAt: m.createdAt, clientId: m.clientId)
    }

    /// The messenger starter's messages, drawn as if its sender had written them at `at`,
    /// until the chat's first message opens the conversation.
    static func starter(_ starter: WorkflowStarter, at: Date) -> [ChatEntry] {
        starter.messages.enumerated().map { i, content in
            var body = ""
            var rich: MessageContent? = content
            switch content {
            case .text(let text): body = text; rich = nil
            case .picker(let p): body = p.text
            case .field(let f): body = f.text
            case .carousel(let c): body = c.text
            default: break
            }
            return ChatEntry(
                id: "\(starterPrefix)\(i)", origin: .server, author: .agent, authorName: starter.senderName.isEmpty ? nil : starter.senderName,
                authorAvatarUrl: nil, senderKind: starter.senderKind, body: body, attachments: [], outgoingAttachments: [], sources: [],
                content: rich, createdAt: at, clientId: nil)
        }
    }

    static func from(_ m: LocalMessage, name: String?, avatarUrl: String?) -> ChatEntry {
        let body: String
        switch m.content {
        case .text(let text): body = text
        // A quick-reply question's chips go over the message box: its bubble shows the question.
        case .picker(let p) where p.isQuickReplies: body = p.text
        default: body = ""
        }
        let content: MessageContent?
        if case .text = m.content { content = nil } else { content = m.content }
        return ChatEntry(
            id: m.id, origin: .local, author: .agent, authorName: name, authorAvatarUrl: avatarUrl, senderKind: nil, body: body, attachments: [],
            outgoingAttachments: [], sources: [], content: content, createdAt: m.createdAt, clientId: nil)
    }

    static func from(_ o: OutgoingMessage) -> ChatEntry {
        ChatEntry(
            id: "outgoing:\(o.clientId)", origin: .outgoing(o.status, error: o.error), author: .user, authorName: nil, authorAvatarUrl: nil,
            senderKind: nil, body: o.body, attachments: [], outgoingAttachments: o.attachments, sources: [], content: nil, createdAt: o.createdAt,
            clientId: o.clientId)
    }

    /// Whether `a` and `b` sit in one group of bubbles: the same speaker, a few minutes apart.
    public static func sameGroup(_ a: ChatEntry, _ b: ChatEntry, calendar: Calendar = .current) -> Bool {
        a.author == b.author && a.authorName == b.authorName && a.senderKind == b.senderKind && abs(b.createdAt.timeIntervalSince(a.createdAt)) < 5 * 60
            && calendar.isDate(a.createdAt, inSameDayAs: b.createdAt)
    }
}

/// What an open chat does, without any UI: loads the conversation, polls it, merges
/// pages, sends through the outbox, answers pickers and fields, pages back. The SDK's
/// chat screen draws it; a custom chat can too. Call `start()` when it's shown and
/// `stop()` when it's gone, and `setVisible` as it's covered and uncovered.
@MainActor
public final class ConversationController {
    /// Opens `conversationId`, or a new conversation when nil. With `resumeLatest`, finds
    /// the user's newest open conversation first (offline, it starts a new one).
    public init(client: Agent44Client, conversationId: String? = nil, resumeLatest: Bool = false, policy: PollPolicy = PollPolicy()) {
        self.client = client
        self.id = conversationId
        self.resumeLatest = resumeLatest
        self.policy = policy
        startedNew = conversationId == nil && !resumeLatest
        loading = conversationId != nil || resumeLatest
    }

    public let client: Agent44Client
    public let resumeLatest: Bool
    public let policy: PollPolicy

    /// Called after every change; draw again.
    public var onChange: (() -> Void)?
    /// For the answer errors it describes.
    public var strings = Agent44Strings()

    public private(set) var id: String?
    public private(set) var conversation: Conversation?
    public private(set) var messages: [Message] = []
    public private(set) var settings: MessengerSettings?
    public private(set) var loading: Bool
    public private(set) var loadError: Error?
    public private(set) var hasOlder = false
    public private(set) var loadingOlder = false
    public private(set) var olderError: Error?
    /// The entry whose answer is being sent.
    public private(set) var busyEntry: String?
    public private(set) var answerError: String?
    /// The conversation was new on this screen (it shows the welcome messages).
    public private(set) var startedNew: Bool

    private var thread: String?
    /// When the chat opened: the time the messenger's starter is drawn at.
    private let openedAt = Date()
    private var cursor: String?
    private var failures = 0
    private var loadedOnce = false
    private var sentHere = Set<String>()
    private var answered: [String: MessageContent] = [:]
    private var checking: Task<Void, Never>?
    private var checkAgain = false
    private var checkAgainFull = false
    private var pollTask: Task<Void, Never>?
    private var resolving: Task<Void, Never>?
    private var visible = true
    private var started = false
    private var stopped = false
    private var openedReported = false
    private var countedOpen: String?
    private var subscriptions: [EventSubscription] = []
    private var sentHandler: UUID?

    private static var openCounts: [String: Int] = [:]

    /// Whether a chat for `conversationId` is on screen (a push for it then isn't shown).
    public static func isOpen(_ conversationId: String) -> Bool { (openCounts[conversationId] ?? 0) > 0 }

    public var isClosed: Bool { conversation?.isClosed ?? false }

    /// Who is writing a reply right now.
    public var typing: ConversationTyping? {
        guard let typing = conversation?.typing, !isClosed else { return nil }
        return typing
    }

    /// The user has written and nobody has answered yet: the chat shows the first-reply
    /// note ("We'll get back to you…", or the workspace's expected reply time).
    public var waitingForTeam: Bool {
        Self.waitingForTeam(hasConversation: id != nil, messages: messages, closed: isClosed, typing: typing != nil)
    }

    /// `waitingForTeam` for a thread: a conversation whose messages are all the user's, not
    /// closed and with nobody writing. The same rule as the Flutter SDK's chat.
    public nonisolated static func waitingForTeam(hasConversation: Bool, messages: [Message], closed: Bool, typing: Bool) -> Bool {
        hasConversation && !messages.isEmpty && messages.allSatisfy(\.isFromUser) && !closed && !typing
    }

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        let outbox = client.outbox!
        let thread = id ?? outbox.newThread
        self.thread = thread
        subscriptions.append(client.conversationActivity.observe { [weak self] changed in
            Task { @MainActor in if changed == self?.id { self?.refresh() } }
        })
        subscriptions.append(client.localMessagesChanged.observe { [weak self] _ in Task { @MainActor in self?.changed() } })
        subscriptions.append(outbox.changes.observe { [weak self] _ in Task { @MainActor in self?.changed() } })
        sentHandler = outbox.onSent { [weak self] sent in self?.onSent(sent) }
        Task {
            if let s = try? await client.conversations.settings() {
                settings = s
                changed()
            }
        }
        if id == nil, resumeLatest {
            // Written while the conversation is looked up: shown at once, sent to the one found.
            outbox.hold(thread)
            resolving = Task { await resolveLatest(thread) }
        } else {
            reportOpened()
            // What an earlier visit left unsent here is tried again.
            outbox.retryFailed(thread)
            if id != nil { refresh(full: true) }
        }
        syncOpen()
    }

    public func stop() {
        guard started, !stopped else { return }
        stopped = true
        reportOpened()
        client.emit(.chatClosed(conversationId: id))
        track(nil)
        subscriptions.forEach { $0.cancel() }
        subscriptions.removeAll()
        if let sentHandler { client.outbox.removeSentHandler(sentHandler) }
        pollTask?.cancel()
    }

    /// The chat was covered (a sheet, another screen, the app in the background) or shown again.
    public func setVisible(_ isVisible: Bool) {
        let was = visible
        visible = isVisible
        syncOpen()
        if isVisible, !was, id != nil, loadedOnce { refresh() }
    }

    /// The app came back: unsent messages go again, and the chat checks at once.
    public func resume() {
        if let thread { client.outbox.retryFailed(thread) }
        if visible, id != nil { refresh() }
    }

    private func changed() { if !stopped { onChange?() } }

    private func reportOpened() {
        guard !openedReported else { return }
        openedReported = true
        client.emit(.chatOpened(conversationId: id))
    }

    private func syncOpen() { track(visible && !stopped ? id : nil) }

    private func track(_ conversationId: String?) {
        guard conversationId != countedOpen else { return }
        if let old = countedOpen {
            let n = (Self.openCounts[old] ?? 1) - 1
            Self.openCounts[old] = n > 0 ? n : nil
        }
        if let conversationId { Self.openCounts[conversationId, default: 0] += 1 }
        countedOpen = conversationId
    }

    private func resolveLatest(_ thread: String) async {
        var found: String?
        do {
            // Capped well below the client's own timeout and retries: past that, the user is
            // better off writing in a new conversation than watching a spinner.
            let list = try await withDeadline(10) { [client] in try await client.conversations.list() }
            found = list.first(where: { !$0.isClosed })?.id
        } catch {
            // Offline or too slow: start a new one; sending tells the user what's wrong.
        }
        client.outbox.release(thread, into: found)
        client.outbox.retryFailed(thread)
        resolving = nil
        guard !stopped else { return }
        id = found
        startedNew = found == nil
        loading = found != nil
        syncOpen()
        reportOpened()
        changed()
        if found != nil { refresh(full: true) }
    }

    // MARK: Checking for messages

    /// Checks for new messages (`full`: reloads the latest page), then schedules the next
    /// check. Checks never overlap.
    public func refresh(full: Bool = false) {
        if checking != nil {
            checkAgain = true
            checkAgainFull = checkAgainFull || full
            return
        }
        guard id != nil, !stopped else { return }
        pollTask?.cancel()
        checking = Task {
            var nextFull = full
            repeat {
                checkAgain = false
                checkAgainFull = false
                let next = await check(full: nextFull)
                nextFull = checkAgainFull
                if !checkAgain { schedulePoll(next) }
            } while checkAgain && !stopped
            checking = nil
        }
    }

    private func schedulePoll(_ delay: TimeInterval) {
        pollTask?.cancel()
        guard !stopped, id != nil else { return }
        pollTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
            guard let self, !Task.isCancelled, !self.stopped else { return }
            if self.visible {
                self.refresh()
            } else {
                // Covered: wait, without polling, until it's visible again.
                self.schedulePoll(PollPolicy.maximum)
            }
        }
    }

    private func check(full: Bool) async -> TimeInterval {
        guard let id, !stopped else { return policy.interval }
        do {
            let since = full ? nil : cursor
            let thread = try await client.conversations.get(id, since: since)
            if stopped { return policy.interval }
            let recovered = failures > 0
            failures = 0
            if let last = thread.messages.last { cursor = last.createdAtRaw }
            let known = Set(messages.map(\.id))
            let fresh = thread.messages.filter { !known.contains($0.id) }
            let announce = loadedOnce
            let keptOlder = since == nil ? ThreadMerge.olderThan(thread.messages, in: messages) : []
            loadError = nil
            loading = false
            loadedOnce = true
            if full {
                messages = ThreadMerge.replacingLatest(thread.messages, in: messages, sentHere: sentHere)
            } else {
                messages = ThreadMerge.addingPoll(fresh, to: messages)
            }
            if since == nil, keptOlder.isEmpty { hasOlder = thread.hasMore }
            conversation = thread.conversation
            changed()
            // agent44 has these: their "sending" bubbles go.
            if let chat = self.thread {
                client.outbox.settle(chat, clientIds: thread.messages.compactMap(\.clientId))
                if recovered { client.outbox.retryFailed(chat) }
            }
            // A confirm card's action finished when the AI agent writes again: a poll only
            // brings new messages, so reload the page for the card's own new status.
            if since != nil, fresh.contains(where: { !$0.isFromUser }), messages.contains(where: Self.confirmRunning) {
                checkAgain = true
                checkAgainFull = true
            }
            if announce {
                for m in fresh where !m.isFromUser { client.emit(.messageReceived(conversationId: id, message: m)) }
            }
            if thread.conversation.unread || fresh.contains(where: { !$0.isFromUser }) {
                let conversations = client.conversations
                Task { try? await conversations.markRead(id) }
            }
            // A full page means more came than fit: fetch the rest straight away.
            if since != nil, thread.hasMore, !fresh.isEmpty { return 0 }
            return policy.next(failures: 0, suggested: thread.pollAfter)
        } catch {
            if stopped { return policy.interval }
            failures += 1
            if loading {
                loadError = error
                changed()
            }
            return policy.next(failures: failures, suggested: nil)
        }
    }

    /// Loads the page before the oldest message. Call when the thread is scrolled to its top.
    public func loadOlder() async {
        guard let id, hasOlder, !loadingOlder, olderError == nil, let oldest = messages.first, !stopped else { return }
        loadingOlder = true
        olderError = nil
        changed()
        defer {
            loadingOlder = false
            changed()
        }
        do {
            let page = try await client.conversations.get(id, before: oldest.createdAtRaw, beforeId: oldest.id)
            // A full reload that couldn't keep the loaded pages moved the top: this one no longer fits.
            guard self.id == id, messages.first?.id == oldest.id else { return }
            let known = Set(messages.map(\.id))
            let older = page.messages.filter { !known.contains($0.id) }
            messages.insert(contentsOf: older, at: 0)
            // A page with nothing new can't move the cursor, so asking again would loop.
            hasOlder = page.hasMore && !older.isEmpty
        } catch {
            olderError = error
        }
    }

    /// "Try again" after loading older messages failed.
    public func retryOlder() async {
        olderError = nil
        await loadOlder()
    }

    /// "Try again" after the first load failed.
    public func retryLoad() {
        loadError = nil
        loading = true
        changed()
        refresh(full: true)
    }

    // MARK: Sending

    /// Send: the message is in the thread at once and goes out in the background.
    public func send(_ body: String, attachments: [OutgoingAttachment] = []) {
        guard let thread else { return }
        // A new chat that shows the messenger's starter opens its conversation from it
        // (agent44 matches typed text to a choice's label).
        client.outbox.add(thread, body: body, attachments: attachments, starter: opening?.answer())
    }

    private func onSent(_ sent: OutboxSent) {
        guard !stopped, let thread, sent.thread == client.outbox.resolve(thread) else { return }
        let message = sent.message
        if let message { sentHere.insert(message.id) }
        if sent.started, let opened = sent.opened {
            id = opened.conversation.id
            conversation = opened.conversation
            loadedOnce = true
            loading = false
            var known = Set(messages.map(\.id))
            var merged = messages
            for m in opened.messages where known.insert(m.id).inserted { merged.append(m.id == message?.id ? message! : m) }
            messages = merged.sorted(by: ThreadMerge.ordered)
            hasOlder = opened.hasMore
            olderError = nil
            syncOpen()
            changed()
            schedulePoll(policy.soonAfterSend)
            // The conversation exists, so the message was sent even if the answer left it out.
            if message == nil { refresh(full: true) }
            return
        }
        guard let message else { return }
        if !messages.contains(where: { $0.id == message.id }) {
            messages = (messages + [message]).sorted(by: ThreadMerge.ordered)
            changed()
        }
        // Sending reopens a closed conversation: pick up its new status.
        if isClosed {
            refresh(full: true)
        } else if checking == nil {
            schedulePoll(policy.soonAfterSend)
        }
    }

    /// "Try again" on a message that couldn't be sent.
    public func retry(_ entry: ChatEntry) {
        guard let thread, let clientId = entry.clientId else { return }
        client.outbox.retry(thread, clientId: clientId)
    }

    /// "Delete" on a message that couldn't be sent.
    public func discard(_ entry: ChatEntry) {
        guard let thread, let clientId = entry.clientId else { return }
        client.outbox.discard(thread, clientId: clientId)
    }

    /// Sends an answer and waits for agent44: the question is only marked answered once it's in.
    private func sendAnswer(_ body: String, answer: ContentAnswer) async throws {
        if let resolving { await resolving.value }
        guard !stopped else { return }
        let conversations = client.conversations
        if let id {
            let message = try await conversations.send(id, body: body, attachmentIds: [], answer: answer, clientId: nil)
            if !messages.contains(where: { $0.id == message.id }) { messages.append(message) }
            changed()
            client.emit(.messageSent(conversationId: id, message: message))
            if isClosed { refresh(full: true) } else if checking == nil { schedulePoll(policy.interval) }
        } else {
            let thread = try await conversations.create(body: body, answer: answer)
            id = thread.conversation.id
            conversation = thread.conversation
            loadedOnce = true
            loading = false
            messages = thread.messages
            hasOlder = thread.hasMore
            olderError = nil
            syncOpen()
            changed()
            schedulePoll(policy.interval)
            if let sent = thread.messages.last(where: \.isFromUser) ?? thread.messages.last {
                client.emit(.messageSent(conversationId: thread.conversation.id, message: sent))
            } else {
                refresh(full: true)
            }
        }
    }

    private func answer(_ entry: ChatEntry, label: String, answer: ContentAnswer, updated: MessageContent, event: Agent44Event) async {
        busyEntry = entry.id
        answerError = nil
        changed()
        do {
            try await sendAnswer(label, answer: answer)
            if entry.isLocal {
                client.updateLocalMessage(entry.id, content: updated)
            } else {
                answered[entry.id] = updated
            }
            client.emit(event)
        } catch {
            answerError = strings.describe(error)
        }
        busyEntry = nil
        changed()
    }

    /// The user chose `choice` in `picker`.
    public func choose(_ entry: ChatEntry, picker: PickerContent, choice: PickerChoice) async {
        // The starter's question: the choice opens the conversation, sent like a typed message.
        if entry.isStarter {
            guard let opening, let thread else { return }
            client.outbox.add(thread, body: choice.label, starter: opening.answer(choice: choice.value))
            client.emit(.pickerAnswered(pickerId: picker.id, value: choice.value, label: choice.label))
            return
        }
        await answer(
            entry, label: choice.label, answer: ContentAnswer(id: picker.id, value: choice.value, messageId: entry.isLocal ? nil : entry.id),
            updated: .picker(picker.choosing(choice.value)),
            event: .pickerAnswered(pickerId: picker.id, value: choice.value, label: choice.label))
    }

    /// The user answered `field` with `value`.
    public func submit(_ entry: ChatEntry, field: FieldContent, value: String) async {
        var updated = field
        updated.value = value
        await answer(
            entry, label: value, answer: ContentAnswer(id: field.id, value: value, messageId: entry.isLocal ? nil : entry.id),
            updated: .field(updated), event: .fieldSubmitted(fieldId: field.id, value: value))
    }

    static func confirmRunning(_ m: Message) -> Bool {
        if case .confirm(let card)? = m.content { return card.status == .confirmed }
        return false
    }

    /// Confirm (`confirm` true) or Cancel on the AI agent's confirm card. The tap is never
    /// repeated by itself: a refusal (answered, expired, taken over) shows the card as it
    /// now stands, with `answerError`.
    public func confirm(_ entry: ChatEntry, card: ConfirmContent, confirm: Bool) async {
        guard let id, !entry.isLocal, !stopped else { return }
        busyEntry = entry.id
        answerError = nil
        changed()
        var updated: Message?
        do {
            updated = try await client.conversations.confirm(id, messageId: entry.id, confirm: confirm)
        } catch {
            updated = ConversationsAPI.confirmRefusal(error)
            answerError = strings.describe(error)
        }
        busyEntry = nil
        if let updated, let i = messages.firstIndex(where: { $0.id == entry.id }) { messages[i] = updated }
        changed()
        // The AI agent writes how it went next.
        if self.id == id, checking == nil { schedulePoll(policy.interval) }
    }

    /// Addresses saved from the email card, and the cards the user closed, by conversation,
    /// for as long as the app runs.
    private static var savedEmails: [String: SavedEmail] = [:]
    private static var dismissedEmailCards: Set<String> = []

    /// The address saved from this conversation's "Get the reply by email" card, if any. It
    /// stays after the next read stops asking, so the line saying where replies go stays too.
    public var savedEmail: SavedEmail? { id.flatMap { Self.savedEmails[$0] } }

    /// Whether to draw the "Get the reply by email" card (`Conversation.askEmail`), or the
    /// line that replaces it once saved.
    public var showsEmailCard: Bool {
        guard let id, let conversation, !conversation.isClosed else { return false }
        return Self.savedEmails[id] != nil || (conversation.askEmail && !Self.dismissedEmailCards.contains(id))
    }

    /// Saves the address from the email card. Throws as `ConversationsAPI.saveEmail` does.
    @discardableResult
    public func saveEmail(_ email: String) async throws -> SavedEmail? {
        guard let id else { return nil }
        let saved = try await client.conversations.saveEmail(id, email: email)
        Self.savedEmails[id] = saved
        changed()
        return saved
    }

    /// "No thanks" on the email card: it stays away in this conversation while the app runs.
    public func dismissEmailCard() {
        guard let id else { return }
        Self.dismissedEmailCards.insert(id)
        changed()
    }

    /// A quick check before sending: agent44 checks the address properly and answers 422 otherwise.
    public nonisolated static func looksLikeEmail(_ value: String) -> Bool {
        value.count <= 254 && value.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    /// Rates the closed conversation.
    public func rate(_ rating: Int, comment: String?) async throws {
        guard let id else { return }
        try await client.conversations.rate(id, rating: rating, comment: comment)
        refresh(full: true)
    }

    // MARK: What to show

    /// The messenger's starter (`MessengerSettings.starter`), while this is a new chat that
    /// hasn't opened its conversation yet: drawn as its sender's messages, its question's
    /// choices as quick replies. Once the first message opens the conversation, agent44 has
    /// written the same messages, and the thread shows them instead.
    public var opening: WorkflowStarter? {
        startedNew && id == nil && messages.isEmpty ? settings?.starter : nil
    }

    /// The newest entry's question, when its choices are quick replies still waiting for an
    /// answer (nil once the conversation is closed).
    public func quickReplies(_ entries: [ChatEntry]) -> PickerContent? {
        guard !isClosed, let last = entries.last, !last.isFromUser, case .picker(let p)? = last.content, p.isQuickReplies, p.selected == nil
        else { return nil }
        return p
    }

    /// Everything in the chat, in order: stored messages, welcome and local messages, then
    /// the user's messages on their way, always last, in the order written.
    public func entries() -> [ChatEntry] {
        let s = settings
        let name = s?.aiAgentName ?? ((s?.name.isEmpty ?? true) ? nil : s?.name)
        let avatar = s?.team.first?.avatarUrl ?? s?.logoUrl
        var list = messages.map { ChatEntry.from($0, content: answered[$0.id]) }
        if startedNew { list += client.welcomeMessages.map { ChatEntry.from($0, name: name, avatarUrl: avatar) } }
        if let opening { list += ChatEntry.starter(opening, at: openedAt) }
        if !isClosed { list += client.localMessages.map { ChatEntry.from($0, name: name, avatarUrl: avatar) } }
        list = list.enumerated().sorted { a, b in
            a.element.createdAt != b.element.createdAt ? a.element.createdAt < b.element.createdAt : a.offset < b.offset
        }.map(\.element)
        if let thread {
            let stored = Set(messages.compactMap(\.clientId))
            list += client.outbox.items(thread).filter { !stored.contains($0.clientId) }.map(ChatEntry.from)
        }
        return list
    }
}

/// `work`, or an error when it takes longer than `seconds`.
func withDeadline<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw Agent44Error("Couldn't reach agent44", cause: "timed out")
        }
        let first = try await group.next()!
        group.cancelAll()
        return first
    }
}
