# agent44 for iOS

Add customer support to your iOS app in a few minutes: a chat with your team and AI agent, a help center, "update your app" screens and What's New. You manage all of it from your [agent44](https://agent44.ai) dashboard.

SwiftUI and UIKit, **iOS 15** and newer. Written in Swift, no dependencies.

Also for [Flutter](https://github.com/agent44-ai/agent44-flutter), [Android](https://github.com/agent44-ai/agent44-android) and [React Native](https://github.com/agent44-ai/agent44-react-native), with the same screens and the same behaviour.

**Guides:** [agent44 for iOS](https://agent44.ai/platforms/ios) · [Force an app update on iOS](https://agent44.ai/blog/force-update-ios-android-react-native) · [Show a What's New screen](https://agent44.ai/blog/whats-new-screen) · [developer docs](https://agent44.ai/help-center/developers)

---

## Quick start

### 1. Get your SDK key

In agent44, open **Settings › Apps**, pick your iOS app (or **Add app**) and click **Create SDK key**. Copy it: it starts with `a44_pub_` and is shown only once.

### 2. Install the package

**Swift Package Manager** (Xcode: File › Add Package Dependencies…):

```
https://github.com/agent44-ai/agent44-ios
```

Add the **Agent44** product to your app target. (**Agent44Core** is every API without the screens, for apps that build their own.)

Or in a `Package.swift`:

```swift
.package(url: "https://github.com/agent44-ai/agent44-ios", from: "1.1.0"),
// …
.product(name: "Agent44", package: "agent44-ios"),
```

**CocoaPods** (from this repository: the pods aren't on CocoaPods trunk, which is read-only):

```ruby
pod 'Agent44Core', :git => 'https://github.com/agent44-ai/agent44-ios.git', :tag => 'v1.1.0'
pod 'Agent44', :git => 'https://github.com/agent44-ai/agent44-ios.git', :tag => 'v1.1.0'
```

So users can attach photos, the SDK uses the system photo picker, which needs no permission. If your app reads the photo library elsewhere, keep your own `NSPhotoLibraryUsageDescription` in `Info.plist`; the SDK doesn't need one.

### 3. Start the SDK

SwiftUI:

```swift
import Agent44
import SwiftUI

@main
struct MyApp: App {
    init() {
        Agent44.configure(publicKey: "a44_pub_YOUR_IOS_KEY")
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

UIKit: call `Agent44.configure(publicKey:)` in `application(_:didFinishLaunchingWithOptions:)`.

`configure` returns at once and never waits on the network. Calls made while it's starting (`identify`, a screen) wait for it.

### 4. Add a chat button

Put the round chat button in the corner of any screen. It shows the unread count, and a tap opens the chat:

```swift
ContentView()
    .agent44Launcher() // bottom left or right, as set in agent44
```

UIKit: add an `Agent44LauncherButton` to your view and pin it to a corner. It sizes itself (60 × 60) and shows the unread count:

```swift
let launcher = Agent44LauncherButton()
launcher.translatesAutoresizingMaskIntoConstraints = false
view.addSubview(launcher)
NSLayoutConstraint.activate([
    launcher.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
    launcher.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
])
```

Or open the chat from your own button:

```swift
Button("Chat with us") { Agent44.openChat() }
```

**That's it.** Run your app, tap the button and send a message. It appears in your agent44 inbox, and the "Install the SDK" step in your dashboard's setup checklist ticks itself off.

**Check it worked.** Open the chat: you should see your workspace's name and greeting. If the key is wrong or missing, a setup screen says what's wrong with it instead, and the debug console logs `agent44: showing the key problem in place of a screen: …`.

Before you submit to the App Store, see [Data the SDK collects](#data-the-sdk-collects) for the privacy labels. The SDK ships a privacy manifest (`PrivacyInfo.xcprivacy`) that Xcode adds to your app's privacy report.

---

## Tell agent44 who your users are

Call this after your user signs in, so your team knows who they're talking to and the user sees their conversations on every device:

```swift
try await Agent44.identify(Agent44User(
    userId: user.id,       // your app's own user id
    email: user.email,     // everything else is optional
    name: user.name,
    phone: user.phone,
    avatarUrl: user.photoURL?.absoluteString, // a String
    company: Agent44Company(
        name: "Acme",
        url: "https://acme.com",
        employment: Agent44Employment(title: "CTO"),
        geolocation: Agent44Geolocation(city: "London", country: "GB")
    ),
    signature: user.agent44Hash // see "Verify your users" below
))
```

Or the short form: `try await Agent44.identify(userId: user.id, email: user.email, signature: user.agent44Hash)`.

And when they sign out:

```swift
await Agent44.logout()
```

`identify` throws an `Agent44Error` when agent44 can't be reached. Catch it and try again later: the previous identity stays in place until it works. `logout` never throws, so it's safe to call in your sign-out flow. [Error handling](#error-handling) lists what every call throws.

People can chat before they sign in too. Their conversations move to their account when you call `identify`.

### Verify your users

Without verification, agent44 trusts the id you send. Anyone with your app's key and a user's id could then read that user's conversations. Identity verification stops that, and **new workspaces start with it enforced**: until your server signs user ids, `identify` is refused (401) and signed-in screens show their error state, while people who haven't signed in chat as usual.

1. In agent44, open **Settings › Identity verification** and click **Generate secret**. The secret starts with `a44_idv_` and is shown only once: copy it into your server's configuration. It belongs on your server only. One secret covers every app in the workspace (iOS, Android and web).
2. When your app signs in, have your server compute the HMAC-SHA256 of the user's id, keyed with the whole secret (the `a44_idv_` included). Return it as lowercase hex.
3. Pass it as `signature` to `Agent44.identify`. The SDK sends it with every request (`X-A44-User-Hash`).
4. If Enforce is off in your workspace, click **Turn on Enforce** once your app version with signatures is live.

```js
// Node, on your server
crypto.createHmac('sha256', process.env.AGENT44_IDENTITY_SECRET).update(user.id).digest('hex');
```

While Enforce is off, a missing or wrong signature is ignored and the id is trusted as sent, so you can ship the app version that sends signatures first. While it's on, a user id with a missing or wrong signature gets a 401: `identify` throws an `Agent44Error` with `statusCode` 401 (`isUnauthorized`), nothing is saved, and the screens show their error state. If your app has no server that could sign ids, an admin can turn Enforce off in the same place; use ids that can't be guessed then.

**Rotate secret** replaces the secret at once, and signatures made with the old one stop matching. With Enforce on, update your server straight after rotating.

Either way, use ids that can't be guessed: your database id or a UUID, not an email address or a number like `42`.

### Verify with your sign-in provider instead

If your app signs people in with Firebase Auth, Supabase Auth or an OpenID Connect provider (Auth0, Clerk, Cognito…), connect it in **Settings › Identity verification** and pass the user's sign-in token instead of a signature: no server code needed. The token's `sub` must be the `userId` you pass. Either a signature or a token proves the user; sending both is fine.

```swift
let user = Auth.auth().currentUser!
try await Agent44.identify(Agent44User(userId: user.uid, token: try await user.getIDToken()))

// Keep it fresh: most requests then never meet an expired token.
Auth.auth().addIDTokenDidChangeListener { _, user in
    user?.getIDToken { token, _ in Task { await Agent44.updateUserToken(token) } }
}
```

Tokens expire (an hour, for Firebase). When agent44 answers that the token has expired, the SDK calls `configure`'s `onTokenExpired` once for every request refused at that moment, stores what it returns and sends each request again, once:

```swift
Agent44.configure(publicKey: "…", onTokenExpired: {
    try await Auth.auth().currentUser?.getIDTokenResult(forcingRefresh: true).token
})
```

Returning nil (nobody is signed in to your provider any more) leaves the request refused. The token is kept in the Keychain with the signature.

### Where the signature is kept

The SDK keeps the user id, signature and sign-in token in the **Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: readable after the first unlock, so a launch from a push works, and never copied to another device by a backup). Everything else (the anonymous id, the last app version, which messages were seen) is in `UserDefaults`, under keys starting with `agent44.`.

- **A reinstall starts signed out.** Keychain items outlive the app, so the SDK ignores what it finds there until this install has written it.
- **`logout()` clears both.** If the Keychain can't delete, the SDK ignores what's left from then on.
- Pass your own `storage:` to `configure` (anything conforming to `Agent44Storage`) to keep the values elsewhere; `SecureIdentityStorage(secure:storage:)` splits them the same way.

---

## Everything you can open

Each of these is one line, called from any button or menu. They present over your app's top view controller; pass `from:` to choose one.

| What | Code |
|---|---|
| The chat (latest open conversation, or a new one) | `Agent44.openChat()` |
| Messenger (home, messages, help and updates tabs) | `Agent44.showMessenger()` |
| Start a new message | `Agent44.showNewConversation()` |
| One conversation | `Agent44.showConversation(id)` |
| Help center | `Agent44.showHelpCenter()` |
| Search help | `Agent44.showHelpSearch()` |
| Ask AI a question | `Agent44.showAskAi()` |
| One help article | `Agent44.showArticle("abc123def4")` |
| What's new (changelog) | `Agent44.showChangelog()` |

The article id is the 10 characters after `/articles/` in the article's web address.

To put the messenger, the help center or the changelog inside your own layout (a tab, say), use `Agent44.embedded(.helpCenter)` as a SwiftUI view.

---

## Common tasks

### Show an unread messages badge

SwiftUI:

```swift
@ObservedObject private var agent44 = Agent44State.shared

Button { Agent44.showMessenger() } label: {
    Image(systemName: "bubble.left")
}
.overlay(alignment: .topTrailing) {
    if agent44.unreadCount > 0 { Text("\(agent44.unreadCount)") }
}
```

UIKit: `Agent44.unreadCountPublisher.sink { count in … }`.

### React to what happens in the chat

```swift
Task {
    for await event in Agent44.events {
        switch event {
        case .messageReceived(_, let message): analytics.log("support_reply", ["id": message.id])
        case .pickerAnswered(let pickerId, let value, _): analytics.log("picked", [pickerId: value])
        case .chatClosed: await Agent44.refreshUnreadCount()
        default: break
        }
    }
}
```

`Agent44.eventsPublisher` is the same as a Combine publisher. `.messageSent` fires once agent44 has the message: the chat shows a message the moment the user presses Send and sends it in the background (unsent messages are kept on the device and sent when the app is back online).

### Tag users and log what they do

```swift
try await Agent44.setSegments(["vip", "beta"])               // adds
try await Agent44.setSegments(["free"], overwrite: true)     // replaces

try await Agent44.trackEvent("Checkout failed", data: ["cart_items": 3], color: .red)
```

Segments are 1–64 of `a-z`, `0-9`, `-` and `_` (up to 50 a user); timeline events appear on the user's **Timeline** in the inbox. `trackEvent` is best effort: it only throws for an invalid name.

### Show messages in the chat

`showMessage` adds a message from your team to the chat. It stays on the user's device and is never sent to agent44:

```swift
Agent44.showMessage(.picker(PickerContent(
    id: "topic",
    text: "What is it about?",
    choices: [
        PickerChoice(value: "billing", label: "Billing", icon: "💳"),
        PickerChoice(value: "bug", label: "Something isn't working", icon: "🐞"),
    ]
)))
```

To open every new chat with a greeting: `Agent44.configure(publicKey: …, welcomeMessages: [.text("Hi there 👋 What can we help you with?")])`.

### Workflows

Workflows are scripted conversations built in agent44 (AI agent › Workflows). One whose trigger is "a new chat starts" greets every new chat by itself: its messages show before the user writes, and its question's choices sit as chips over the message box. A tap sends the choice; typing works too. Nothing to set up in the app.

Start one whose trigger is "started by your app" by its id:

```swift
try await Agent44.runWorkflow("onboarding") // opens the chat on it
```

An unknown id, or a workflow that's turned off, throws an `Agent44Error` with `statusCode` 404 (`isNotFound`); a conversation already in a workflow, 409.

Messages a workflow sends are drawn with an initials tile, never the AI agent's eyes or its AI label (`Message.senderKind` is `.workflow`); the AI agent's own messages are `.aiAgent`.

A workflow's Email question (a field whose `format` is `email`, `FieldContent.isEmail`) opens the email keyboard with autofill. The address is saved on the user's profile, and agent44 emails it a link to confirm it.

### Show your team useful details about the user

```swift
try await Agent44.setAttributes(["plan": "pro", "seats": 3])
try await Agent44.setAttributes(["trial": .null]) // removes an attribute
```

You don't need to send the platform, app version, build, OS version, device model or language: the SDK does that for you. Using RevenueCat with an App User ID that isn't your user id? Send `"revenuecat_app_user_id"`.

### Match your app's look

```swift
Agent44.configure(
    publicKey: "…",
    theme: Agent44Theme(brandColor: .systemIndigo, fontName: "Inter-Regular"),
    strings: {
        var s = Agent44Strings()
        s.newConversation = "Écrivez-nous"
        return s
    }()
)
```

The screens follow your app's light or dark mode, Dynamic Type and right-to-left languages, and take the brand colour from agent44 unless you pass one.

**Translations are yours to supply.** The SDK ships English only. Every word on its screens, VoiceOver labels included (`back`, `close`, `dismiss`, `removeAttachment`, `chatWithUs`…), is a property of `Agent44Strings`: set the ones for each language your app speaks, from your own localized strings, and pass them to `configure`. The UIKit `Agent44LauncherButton` uses them too.

On iPad (regular width, 600 points or more) the messenger has a side rail instead of the bottom tab bar, and its home is in two columns, as in the Flutter SDK.

### Links in messages and articles

The screens open links only when they're `https://`, `http://`, `mailto:` or `tel:`, or a deep link with one of your `deepLinkSchemes` (`configure(…, deepLinkSchemes: ["myapp"])`). Anything else is ignored.

---

### Actions Ana asks the user to confirm

When a workspace lets Ana, the AI agent, take an action for a signed-in user (an AI data lookup marked "Changes something", such as cancelling a subscription), she never runs it by herself. She sends a confirm card in the chat, and the action runs only when the user taps Confirm. Typing "yes" never counts. The SDK's chat draws these cards for you and says it can, so there's nothing to do. Ana only offers actions to users proven by identity verification.

If you draw your own chat, declare the capability and answer the card yourself:

```swift
Agent44.client?.conversations.capabilities.insert("confirm_card")
let card = try await Agent44.client?.conversations.confirm(conversationId, messageId: messageId, confirm: true)
```

A 409 means the card was already answered, expired, or a teammate took over; `ConversationsAPI.confirmRefusal(error)` gives you the card as it now stands.

### Start a chat from an in-app message

An in-app message's button (a modal, a banner or What's New) can be set to **Start a chat** in Engagement. Tapping it opens the chat on a new conversation, where Ana answers first while she's on for chat. The SDK handles it; there's nothing to set up.

## Update prompts and What's New

No extra code needed. Create these in agent44 under **Engagement**, and the SDK shows them when the app opens:

- **Force update**: a full screen the user can't close until they update. **Contact support** under its button opens the chat over it.
- **Recommended update**: a sheet asking them to update, which they can skip.
- **What's New**: shown once after the user updates, with your changelog entry.
- **Announcements, banners and chat messages**: for news and offers.

Only the most important one shows each time the app opens. The SDK sends the device's iOS version with each check, so a phone too old for the new build (its **Minimum system** in agent44) isn't locked out.

**Surveys.** A survey from **Engagement** asks one question in a sheet: a 0 to 10 score (NPS), a star rating, a choice from your options, or a written answer, with an optional comment. The SDK sends the answer and the results show on the campaign's page. A star rating can offer your App Store page, on its review form, to people who rated 4 or 5 and up; lower ratings stay with your team.

**Show a message when something happens.** Give a modal, banner or survey a trigger event in the dashboard and it waits for your app to track that event, instead of showing at launch: `try await Agent44.trackEvent("order_placed")`. Names are compared without case, and each triggered message shows at most once per launch.

**Buttons that open a screen of your app.** A message's button can carry a deep link (`myapp://sale/42`). agent44 only sends such a message to an app that lists the scheme in `deepLinkSchemes`.

**Ask for notification permission at a good moment.** A message's button can be "Turn on notifications": the SDK shows the system's prompt and, when it's allowed, calls `registerForRemoteNotifications()`, so your app delegate gets the token as usual. Users who already allow notifications don't get the message.

To choose when they show, pass `showInAppMessages: false` to `configure` and call `await Agent44.checkInAppMessages()` yourself. To draw a message yourself, pass `onInAppMessage: { message in … return true }` and report what happened with `await Agent44.client?.engagement.track(message.id, .clicked)` (`.shown`, `.clicked` or `.dismissed`).

---

## Push notifications (optional)

With push, users get a notification when your team or the AI agent replies (tapping it opens the conversation), and you can send push campaigns from agent44's **Engagement**. agent44 sends straight to Apple (APNs).

**1. In agent44:** open **Settings › Apps**, pick the iOS app and set up **Push notifications** with your APNs key (the `.p8` file from Apple Developer › Keys, with its Key ID and your Team ID).

**2. In your app:** add the Push Notifications capability, then:

```swift
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions …) -> Bool {
        Agent44.configure(publicKey: "a44_pub_…")
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            if granted { DispatchQueue.main.async { application.registerForRemoteNotifications() } }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await Agent44.setPushToken(deviceToken) }
    }

    // A tap: a reply opens its conversation, a campaign opens its link.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { _ = Agent44.handle(response) }
    }

    // While the app is open: keeps the badge and the open conversation up to date.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await MainActor.run { Agent44.presentationOptions(for: notification) }
    }
}
```

(SwiftUI apps: `@UIApplicationDelegateAdaptor(AppDelegate.self) var delegate`.)

Good to know:

- `setPushToken` sends the `sandbox` environment in debug builds and `production` otherwise; pass `sandbox:` to override (a debug build distributed through TestFlight, say). Pass `enabled: false` when the user turned notifications off.
- A tap that launched the app waits for the SDK and a window, up to 30 seconds, so it's fine to call `handle` before your UI is up. It's dropped if the user signs out first.
- Campaign links can be an `https://` page or your own deep link (with `deepLinkSchemes`). Pass `openURL:` to `handle` to route links yourself.
- Using Firebase Messaging or another library? Pass the **APNs** token (not the FCM token) to `setPushToken`, and each notification's `userInfo` to `handlePushTap` / `handleForegroundPush`.
- **Images in campaigns.** iOS shows a notification's image only when a Notification Service Extension attaches it. Add one to your app (Xcode › File › New › Target › Notification Service Extension), link `Agent44Core` to it, and hand it the request:

  ```swift
  import Agent44Core
  import UserNotifications

  final class NotificationService: UNNotificationServiceExtension {
      override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
          Agent44NotificationImage.attach(to: request, contentHandler: contentHandler)
      }
  }
  ```

  Without the extension the campaign still arrives, without its image.
- **Local-time campaigns.** The SDK registers the device's time zone with its token, so a campaign set to "9:00 in each person's time zone" arrives at their 9:00.
- `Agent44.logout()` stops that user's notifications on the device.

---

## Data the SDK collects

The SDK writes nothing to the device log in release builds. Debug builds log failures with `print`. To collect failures in release builds, pass `onError` to `configure`: it only calls your handler, and sends nothing anywhere itself.

**Sent automatically**

- **An anonymous id:** random, made on the device the first time the SDK runs, and sent with every request. `logout()` replaces it.
- **Device and app:** platform, app version and build, iOS version, device model, the device's language and region (like `en-GB`), and the SDK's version.
- **The iOS version** with each check for in-app messages, so an update this device can't install is left out.
- **What the user does in the SDK's screens:** help articles they open, taps on "Talk to the team", in-app messages shown, tapped or dismissed.

The SDK doesn't read an advertising id, location, contacts or the camera, sends no crash or performance data, and doesn't track users across other companies' apps.

**Only when your app provides it:** your user id, signature and sign-in token, the profile you pass to `identify`, attributes, segments, timeline events, and the push token.

**What the user types or attaches:** chat messages, answers to pickers and fields, replies to in-app chat messages, attachments they choose (photos re-encoded as JPEG unless PNG or GIF, and PDFs, text files and images from Files, up to 10 MB each), ratings and their comments, help center searches and Ask AI questions, and an email address if they leave one on the chat's "Get the reply by email" card. That card shows at the end of a conversation waiting on your team when agent44 has no address for the user (`Conversation.askEmail`; turn it off in agent44's Settings › Inbox › Email for chat visitors), and agent44 emails the address a link to confirm it.

**Stored on the device:** the anonymous id; the user id, signature and sign-in token (Keychain) until `logout()`; the last app version; the push token and who it was registered for; the ids of in-app messages already seen or tapped; and messages not yet sent (their text and the ids of files already uploaded), until they're sent or deleted.

**Where it goes:** everything goes over HTTPS to agent44 (`api.agent44.ai`), into your workspace. Ids and tokens go in headers or the body, never in URLs. Two exceptions: help articles load your help center's public web page in a web view with its own, non-persistent storage (it gets no user id); and when an update has no store link, "Update now" asks Apple's public lookup (`itunes.apple.com`) for your App Store page with your bundle id and the user's region.

**App Store privacy labels.** Declare at least these as linked to the user, used for App Functionality, and not used for tracking (the SDK's privacy manifest declares the same):

| Category | Data type | What it is |
|---|---|---|
| Identifiers | Device ID | The anonymous id and the push token |
| Identifiers | User ID | Your user id, if you call `identify` |
| Contact Info | Name, Email Address, Phone Number | What you pass to `identify`, an email left on the chat's email card, or a field asks for |
| User Content | Customer Support | Chat messages and ratings |
| User Content | Photos or Videos, Other User Content | Attachments |
| Search History | Search History | Help center searches and Ask AI questions |
| Usage Data | Product Interaction | Articles opened, in-app messages shown and tapped, your `trackEvent` events |

This is a guide, not legal advice: add what your app passes to `identify`, `setAttributes` and `trackEvent`.

---

## Error handling

| Call | Throws |
|---|---|
| `identify`, `setAttributes`, `setSegments` | `Agent44Error` when agent44 can't be reached or refuses (`isNetworkError`, `statusCode`, `isUnauthorized`); `Agent44ArgumentError` for a bad argument |
| `runWorkflow` | `Agent44Error` (404 unknown or off, 409 already in a workflow, 429 too often); `Agent44ArgumentError` for a blank id |
| `trackEvent` | Only `Agent44ArgumentError` for an invalid name; network errors are logged |
| `logout`, `setPushToken`, `checkInAppMessages`, `refreshUnreadCount`, the push handlers, the screens | Never |

Before `configure`, or after it failed in a release build, the throwing calls throw `Agent44NotConfiguredError` and the others do nothing. A missing, malformed or refused key never stops the app: opening a screen shows "agent44 isn't set up" with what's wrong and, in debug builds, how to get a key.

`Agent44Error.message` is the server's own sentence, safe to show to the user. `code` is the server's reason when it gave one, and `isTokenExpired` is true for an expired sign-in token that `onTokenExpired` couldn't replace. A reply that isn't agent44's JSON (a captive portal's page) is "Unexpected response" with its status, not a network error.

### Reporting SDK errors

```swift
Agent44.configure(publicKey: "…", onError: { error, context in
    if let e = error as? Agent44Error, e.isNetworkError { return }
    Crashlytics.crashlytics().record(error: error, userInfo: ["agent44": context.name])
})
```

`context.name` is short and stable (`push_token`, `in_app_messages`, `ask_ai`, `user_token`…).

---

## Troubleshooting

**UI tests or snapshots catch the SDK mid-animation**
Set `Agent44Motion.animate = false` (from `Agent44Core`) in your test setup: the typing dots, Ana's eyes and loading placeholders stand still and screens appear without moving, as with Reduce Motion.

**Xcode can't find a version of the package**
Use `https://github.com/agent44-ai/agent44-ios` with the rule "Up to Next Major Version" from `1.1.0`. Releases are tagged `vX.Y.Z` in that repository.

**The chat shows a setup screen instead of your workspace**
The key is missing or mistyped. It must be the public SDK key from **Settings › Apps**, starting with `a44_pub_`. The screen says what's wrong with it.

**Nothing opens, and the console says "Opening a screen skipped"**
`Agent44.configure(publicKey:)` hasn't run yet. Call it at launch, in your `App`'s `init` or `application(_:didFinishLaunchingWithOptions:)`.

**`identify` fails with 401**
Your workspace enforces identity verification: pass a `signature` (or a sign-in `token`), or generate the secret first. See [Verify your users](#verify-your-users).

## Advanced: build your own screens

`Agent44.client` (or `Agent44Client.create(publicKey:)` in the **Agent44Core** product) gives you every API without the screens:

```swift
let client = try await Agent44Client.create(publicKey: "a44_pub_…")
let conversations = try await client.conversations.list()
let article = try await client.help.article("abc123def4")
for await event in client.help.ask("How do refunds work?") { … }
```

`ConversationController` runs a chat without UI (loading, polling, the outbox, answers to pickers and fields), as the SDK's own chat screen does.

---

## Not yet in this version

Compared with the Flutter SDK 1.0.0, this version doesn't have these yet:

- **Videos inside help content.** A YouTube, Vimeo or Loom embed shows its thumbnail and opens the video in the browser instead of playing in the article.
- **Article page storage.** Help articles open in a web view with non-persistent storage, so anything the page stores (its own preferences, say) resets each time an article opens.

---

## Support

Questions and bugs: [support@agent44.ai](mailto:support@agent44.ai) or [GitHub issues](https://github.com/agent44-ai/agent44-ios/issues).

## License

MIT. See [LICENSE](LICENSE).
