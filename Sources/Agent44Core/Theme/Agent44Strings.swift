import Foundation

/// Every piece of text on the SDK's screens, in English by default. Override any of them
/// (for another language, or your app's voice) and pass the result to `configure`:
///
/// ```swift
/// var strings = Agent44Strings()
/// strings.newConversation = "Écrivez-nous"
/// Agent44.configure(publicKey: "…", strings: strings)
/// ```
///
/// The SDK ships English only: your app supplies its own translations, including the
/// VoiceOver labels below (`back`, `dismiss`, `removeAttachment`…).
public struct Agent44Strings: Sendable, Equatable {
    public init() {}

    public var messengerTitle = "Messages"
    public var newConversation = "Send us a message"
    public var recentConversations = "Your conversations"
    public var seeAllConversations = "See all"
    public var noConversations = "No conversations yet"
    public var composerHint = "Compose your message…"
    public var send = "Send"
    public var attach = "Attach"
    public var attachPhoto = "Photo"
    public var attachFile = "File"
    public var attachPhotoTooltip = "Attach a photo"
    public var you = "You"
    public var support = "Support"
    public var closedConversation = "This conversation is closed. Write to reopen it."
    public var rateTitle = "How did we do?"
    public var rateCommentHint = "Anything to add? (optional)"
    public var rateSubmit = "Send rating"
    public var rateThanks = "Thanks for your rating"
    /// The card asking a user with no email address for one, so the team's reply reaches
    /// them after they've left (`Conversation.askEmail`).
    public var emailCaptureTitle = "Get the reply by email"
    public var emailCaptureBody = "We'll answer here, and email you too in case you've left."
    /// The email field's label, for VoiceOver.
    public var emailCaptureLabel = "Your email"
    /// The email field's placeholder, here and on a workflow's Email question.
    public var emailCaptureHint = "you@example.com"
    public var emailCaptureSave = "Save"
    /// The card's close button, for VoiceOver.
    public var emailCaptureDismiss = "No thanks"
    /// Shown under an email field when the address isn't one.
    public var emailCaptureInvalid = "That doesn't look like an email address."
    /// Shown once saved; `{email}` is the address.
    public var emailCaptureSaved = "We'll email replies to {email}. Check your inbox to confirm it's yours."
    /// Shown once saved when the address is already confirmed; `{email}` is the address.
    public var emailCaptureSavedConfirmed = "We'll email replies to {email} too."
    public var sources = "Sources"
    public var helpTitle = "Help"
    public var searchHelp = "Search for help"
    public var noResults = "No articles match"
    public var searchTitle = "Search"
    public var clearSearch = "Clear"
    public var cantFindIt = "Can't find it?"
    public var askAi = "Ask AI"
    public var askAiHint = "Ask a question…"
    public var askAiNoAnswer = "We couldn't find an answer in our help articles."
    public var askAiInterrupted = "The answer was cut off. Try again."
    public var contactTeam = "Talk to the team"
    public var wasThisHelpful = "Was this helpful?"
    public var yes = "Yes"
    public var no = "No"
    public var feedbackThanks = "Thanks for the feedback"
    public var articles = "Articles"
    public var collections = "Collections"
    public var featured = "Popular articles"
    public var latestNews = "Latest news"
    public var whatsNew = "What's new"
    public var changelogTitle = "What's new"
    public var changelogEmpty = "No updates yet"
    public var loadMore = "Load more"
    public var labelNew = "New"
    public var labelImproved = "Improved"
    public var labelFixed = "Fixed"
    public var retry = "Try again"
    public var somethingWentWrong = "Something went wrong"
    public var offline = "You're offline. Check your connection and try again."
    public var close = "Close"
    public var reply = "Reply"
    public var replyHint = "Reply…"
    public var updateNow = "Update now"
    public var contactSupport = "Contact support"
    /// `{version}` is replaced.
    public var version = "Version {version}"
    /// `{name}` is replaced.
    public var fromWorkspace = "from {name}"
    public var chatTitle = "Chat"
    public var online = "Online"
    /// `{name}` is replaced.
    public var aiAnswersRightAway = "{name} answers right away"
    public var today = "Today"
    public var yesterday = "Yesterday"
    public var sent = "Sent"
    public var sending = "Sending…"
    public var notSent = "Not sent. Check your connection."
    public var deleteUnsent = "Delete"
    /// `{name}` is replaced.
    public var typing = "{name} is typing…"
    public var history = "Previous conversations"
    public var searchHelpTooltip = "Search help"
    public var submit = "Send"
    public var firstReplyNote = "We'll get back to you here as soon as we can."
    public var aiLabel = "AI"
    public var chatWithUs = "Chat with us"
    public var newConversationShort = "New conversation"
    public var startCardTitle = "How can we help?"
    public var homeGreeting = "Hi there!"
    public var homeTab = "Home"
    public var updatesTab = "Updates"
    /// `{n}` is replaced.
    public var unreadConversations = "{n} unread"
    /// For VoiceOver, on a conversation's unread dot.
    public var unreadReply = "Unread reply"
    /// Read out by VoiceOver when a reply arrives while the chat is open: `{name}` wrote `{message}` (or `sentAFile`).
    public var incomingMessage = "{name}: {message}"
    public var sentAFile = "Sent a file"
    public var recentMessage = "Recent message"
    public var latestUpdates = "Latest updates"
    public var earlier = "Earlier"
    public var askQuestion = "Ask a question"
    /// `{name}` is replaced.
    public var conversationWith = "{name} support"
    /// `{n}` is replaced.
    public var articleCount = "{n} articles"
    public var articleCountOne = "1 article"
    public var poweredBy = "Powered by"
    public var justNow = "now"
    /// `{n}` is replaced.
    public var minutesAgo = "{n}m"
    /// `{n}` is replaced.
    public var hoursAgo = "{n}h"
    public var monthsShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    public var dayMonth = "{day} {month}"
    public var dayMonthYear = "{day} {month} {year}"
    public var ratingStar = "{n} of {total}"
    /// In a survey's optional comment box.
    public var surveyCommentHint = "Tell us more (optional)"
    /// In the answer box of a survey that asks for words.
    public var surveyAnswerHint = "Your answer"
    public var surveyNotLikely = "Not likely"
    public var surveyVeryLikely = "Very likely"
    /// A survey score for screen readers; `{n}` and `{total}` are replaced.
    public var surveyScore = "{n} out of {total}"
    /// After a high star rating, when the survey offers the store page.
    public var surveyStoreTitle = "Thanks! Would you rate us on the store too?"
    public var surveyStoreBody = "It takes a moment and helps a lot."
    public var surveyRateOnStore = "Rate the app"
    public var notNow = "Not now"
    /// Under an AI agent's confirm card once the user confirmed, while the action runs.
    public var confirmWorking = "Confirmed. Working on it…"
    /// Under a confirm card whose action ran.
    public var confirmDone = "Done"
    /// Under a confirm card whose action failed.
    public var confirmFailed = "That didn't work. The team will follow up."
    /// Under a confirm card the user cancelled.
    public var confirmCancelled = "Cancelled"
    /// Under a confirm card nobody answered in time.
    public var confirmExpired = "This request expired."
    public var playVideo = "Play {provider} video"
    public var gif = "GIF"
    public var citation = "source {n}"
    public var citationWithTitle = "Source {n}: {title}"
    public var attachmentLimit = "You can attach up to 10 files to a message"
    public var attachmentUnsupported = "Attach an image, a PDF or a text file"
    public var attachmentTooLarge = "Files can be up to 10 MB"
    public var attachmentPermissionDenied = "Allow access to your photos in Settings to attach one"
    public var attachmentPickFailed = "Couldn't open that file. Try again."
    /// VoiceOver label of the back button.
    public var back = "Back"
    /// VoiceOver label of the button that hides a notice in the chat.
    public var dismiss = "Dismiss"
    /// VoiceOver label of the button that takes a picked file off the next message; `{name}` is replaced.
    public var removeAttachment = "Remove {name}"
    /// In place of a screen when the app's SDK key is missing or refused (release builds).
    public var supportUnavailable = "Support isn't available right now."
    /// The key screen in debug builds, for the app's developers.
    public var keySetupTitle = "agent44 isn't set up"
    public var keySetupStepsTitle = "To get a key"
    public var keySetupSteps = [
        "In the agent44 dashboard, open Settings › Apps.",
        "Pick your app (or add it), then open SDK & keys.",
        "Create an SDK key and copy it: it starts with a44_pub_.",
        "Pass it to Agent44.configure(publicKey:) and restart the app.",
    ]
    public var keySetupDebugOnly = "Only debug builds show these steps."
    /// The pill over the chat when a message arrives while the user has scrolled up.
    public var newMessage = "New message"
    /// A help center or collection with no articles in it.
    public var noArticles = "No articles here yet"

    public func versionLabel(_ number: String) -> String { version.replacingOccurrences(of: "{version}", with: number) }
    public func fromWorkspaceLabel(_ name: String) -> String { fromWorkspace.replacingOccurrences(of: "{name}", with: name) }
    public func aiAnswersNow(_ name: String) -> String { aiAnswersRightAway.replacingOccurrences(of: "{name}", with: name) }
    public func conversationWithLabel(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? support : conversationWith.replacingOccurrences(of: "{name}", with: trimmed)
    }
    public func articleCountLabel(_ n: Int) -> String { n == 1 ? articleCountOne : articleCount.replacingOccurrences(of: "{n}", with: "\(n)") }
    public func unreadConversationsLabel(_ n: Int) -> String { unreadConversations.replacingOccurrences(of: "{n}", with: "\(n)") }
    public func incomingMessageLabel(name: String, message: String) -> String {
        incomingMessage.replacingOccurrences(of: "{name}", with: name).replacingOccurrences(of: "{message}", with: message)
    }
    public func removeAttachmentLabel(_ name: String) -> String { removeAttachment.replacingOccurrences(of: "{name}", with: name) }
    public func emailCaptureSavedLabel(_ email: String, confirmed: Bool) -> String {
        (confirmed ? emailCaptureSavedConfirmed : emailCaptureSaved).replacingOccurrences(of: "{email}", with: email)
    }
    public func typingLabel(_ name: String) -> String { typing.replacingOccurrences(of: "{name}", with: name) }
    public func minutesAgoLabel(_ minutes: Int) -> String { minutesAgo.replacingOccurrences(of: "{n}", with: "\(minutes)") }
    public func hoursAgoLabel(_ hours: Int) -> String { hoursAgo.replacingOccurrences(of: "{n}", with: "\(hours)") }

    public func monthShort(_ month: Int) -> String {
        guard (1...12).contains(month) else { return "\(month)" }
        return month <= monthsShort.count ? monthsShort[month - 1] : Agent44Strings().monthsShort[month - 1]
    }

    public func shortDate(day: Int, month: Int, year: Int? = nil) -> String {
        (year == nil ? dayMonth : dayMonthYear)
            .replacingOccurrences(of: "{day}", with: "\(day)")
            .replacingOccurrences(of: "{month}", with: monthShort(month))
            .replacingOccurrences(of: "{year}", with: year.map { "\($0)" } ?? "")
    }

    public func surveyScoreLabel(_ n: Int, total: Int) -> String {
        surveyScore.replacingOccurrences(of: "{n}", with: "\(n)").replacingOccurrences(of: "{total}", with: "\(total)")
    }

    public func ratingStarLabel(_ n: Int, total: Int = 5) -> String {
        ratingStar.replacingOccurrences(of: "{n}", with: "\(n)").replacingOccurrences(of: "{total}", with: "\(total)")
    }

    public func playVideoLabel(_ provider: String) -> String { playVideo.replacingOccurrences(of: "{provider}", with: provider) }

    public func citationLabel(_ n: Int, title: String? = nil) -> String {
        guard let title else { return citation.replacingOccurrences(of: "{n}", with: "\(n)") }
        return citationWithTitle.replacingOccurrences(of: "{n}", with: "\(n)").replacingOccurrences(of: "{title}", with: title)
    }

    public func changelogLabel(_ label: String) -> String {
        switch label {
        case "new": return labelNew
        case "improved": return labelImproved
        case "fixed": return labelFixed
        default: return label
        }
    }

    /// What to show for an error: the server's sentence, or the offline text.
    public func describe(_ error: Error) -> String {
        if let e = error as? Agent44Error { return e.isNetworkError ? offline : e.message }
        return somethingWentWrong
    }

    /// `now`, `5m`, `3h`, `Yesterday`, `12 Mar`, `12 Mar 2025`: how long ago, for lists.
    public func ago(_ time: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(time)
        if seconds < 60 { return justNow }
        if seconds < 3600 { return minutesAgoLabel(Int(seconds / 60)) }
        if seconds < 86400, calendar.component(.day, from: time) == calendar.component(.day, from: now) { return hoursAgoLabel(Int(seconds / 3600)) }
        if seconds < 2 * 86400 { return yesterday }
        return dayDate(time, now: now, calendar: calendar)
    }

    /// `12 Mar`, or `12 Mar 2025` for another year.
    public func dayDate(_ time: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.day, .month, .year], from: time)
        let year = calendar.component(.year, from: now)
        return shortDate(day: c.day ?? 1, month: c.month ?? 1, year: c.year == year ? nil : c.year)
    }

    /// The workspace's greeting without emoji, which not every device's fonts draw, ending
    /// in "!" where the emoji ended it: "Hi there 👋" is "Hi there!". `homeGreeting` when
    /// nothing is left. The same as the Flutter SDK's `plainGreeting`.
    public func plainGreeting(_ greeting: String) -> String {
        var text = String(String.UnicodeScalarView(greeting.unicodeScalars.filter { !Self.isEmoji($0) }))
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for mark in [".", ",", "!", "?", "…", ":", ";"] { text = text.replacingOccurrences(of: " " + mark, with: mark) }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return homeGreeting }
        return ".!?…。！？".contains(text.last!) ? text : text + "!"
    }

    /// Whether the greeting gets the waving hand: it had 👋, or there's none and
    /// `homeGreeting` stands in ("Hi there 👋" is the default).
    public static func greetingWaves(_ greeting: String) -> Bool {
        greeting.unicodeScalars.contains { $0.value == 0x1F44B }
            || greeting.unicodeScalars.allSatisfy { isEmoji($0) || $0.properties.isWhitespace }
    }

    private static func isEmoji(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x1F000...0x1FAFF, 0x2300...0x23FF, 0x2600...0x27BF, 0x2B00...0x2BFF, 0xFE0F, 0x200D, 0x20E3, 0xE0020...0xE007F: return true
        default: return false
        }
    }
}
