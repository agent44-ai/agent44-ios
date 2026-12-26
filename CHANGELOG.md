## Unreleased

### Added

- **Get the reply by email.** When a conversation waits on your team and agent44 has no email address for the user, the chat shows a card asking for one, so the team's reply reaches them after they've left (`Conversation.askEmail`, set by agent44; turned off in Settings › Inbox › Email for chat visitors). The address is saved with the new `ConversationsAPI.saveEmail` (`ConversationController.saveEmail`, `showsEmailCard`, `dismissEmailCard`), and agent44 emails it a link to confirm it. "No thanks" hides the card in that conversation until the app restarts. New strings: `emailCaptureTitle`, `emailCaptureBody`, `emailCaptureLabel`, `emailCaptureHint`, `emailCaptureSave`, `emailCaptureDismiss`, `emailCaptureInvalid`, `emailCaptureSaved`, `emailCaptureSavedConfirmed`.
- **Workflow Email questions.** A field with `format: "email"` (`FieldContent.format`, `isEmail`) opens the email keyboard with autofill, checks the address before sending it, and shows `emailCaptureHint` when it has no placeholder of its own.

## 1.0.1

### Fixed

- After a signed-in user's sign-in token expired, the launch ping (`/v1/identify`) failed even when `onTokenExpired` returned a fresh token: the retry sent the old token in the request body, which agent44 reads before the `X-A44-User-Token` header, so it was refused again with a 401 "This user couldn't be verified". The stored token now travels only in the header, which the retry rebuilds.

## 1.0.0

### Release

- The first stable release, together with the Flutter, React Native, Android and iOS SDKs at the same version. From 1.0 the public API follows semantic versioning: minor and patch releases never break your code.

### Fixed

- The message box matches the Flutter SDK's: the field across the whole box (the placeholder no longer cuts off on a small iPhone), then a file and a photo button and Send under it, instead of one paperclip with a Photo or File menu. On an iPad it sits in the chat's column, lined up with the messages.
- The greeting at the top of a new chat goes once it has messages, as in the other SDKs.
- The app's own welcome messages (and `showMessage`) are no longer labelled "AI": only the AI agent's are.
- The phone home shows the workspace's name beside its logo, as Flutter and the web do.
- The launcher draws in the brand colour from the last launch while the settings load, instead of flashing the default blue.
- A row of cards in the chat scrolls across the chat's whole column on an iPad (it was cut to one card's width).

## 0.8.0

### Added

- Motion, on the same timings as every agent44 messenger (agent44's `docs/sdk/motion.md`, tokens in `Agent44Motion`): new messages rise in (yours from below and shown at 70% until sent, the team's and Ana's with a slight fade and scale, a burst 40 ms apart), the typing dots fade and lift in turn, Ana's eyes scan on a smoother curve, the typing row and the New message pill pop in, quick replies rise in one after another and dip when pressed, the Send button and launcher press and spring back, the launcher's eyes blink three times after it appears and its badge pops in, each tab's page rises in, the messenger opens up from the bottom in 340 ms and closes in 240 ms on the contract's curves (it used the system's cover transition), and first loads show placeholder rows after 300 ms instead of a spinner. Pushed screens keep iOS's own navigation (swipe back). With Reduce Motion nothing moves or scales. `Agent44Motion.animate = false` stills it all for your UI tests.

### Fixed

- A quick-reply question shown with `Agent44.showMessage` lost its text in the chat: only its chips showed.
- Tapping a quick reply greyed out every chip; now the tapped one stays and the others fade out.

# Changelog

## 0.7.1

### Release

- Releases are tagged `vX.Y.Z` only (no plain `X.Y.Z` tag any more): CocoaPods' `:tag` is `'v0.7.1'`. SwiftPM's version rules are unchanged.

### Added

- Every request names the SDK, its version and the OS in `X-A44-SDK` (`ios`), `X-A44-SDK-Version` and `X-A44-Platform` (`ios`), the same three headers every agent44 SDK sends (`Agent44HTTP.sdkHeaders`). agent44 shows them as the app's "SDK versions in use" and stores them on the contact (`sdk`, `sdk_version`, `platform`).
- Sign-in tokens: `Agent44User.token` proves the user with the workspace's sign-in provider (Firebase Auth, Supabase Auth, OpenID Connect), sent as `X-A44-User-Token` and `user_token` in `/v1/identify`; either it or `signature` is enough. `Agent44.updateUserToken(_:)` replaces it when the provider refreshes it. `configure`'s `onTokenExpired` is asked for a fresh token when agent44 answers 401 `identity_token_expired`: requests refused at the same time share one call, and each is sent again once (a message keeps its `client_id`). The token is kept in the Keychain with the signature.
- Confirm cards: the AI agent can ask the user to confirm an action it would take for them (cancel a subscription, change a booking). `MessageContent.confirm` (`ConfirmContent`) draws as a card with Confirm and Cancel, then how it went; nothing happens until the user taps. `ConversationsAPI.confirm(_:messageId:confirm:)` answers one (`confirmRefusal` reads the card back from a 409), `ConversationController.confirm(_:card:confirm:)` does it for a chat, and `ConversationsAPI.capabilities` declares `confirm_card`, which `Agent44.configure` sets for the SDK's own chat. Needs agent44 with AI actions.
- `Agent44Error.code` and `.body`: the server's reason and whole JSON error, when it sent them. `Agent44ErrorContext.userToken` reports an `onTokenExpired` that threw.
- A tablet layout, as in the Flutter SDK: in a regular-width window 600 points or wider, the messenger has a side navigation rail instead of the bottom tab bar and its home is in two columns (conversations and news, help and updates). Titles and content share one inset (20 points, 32 beside the rail).
- The chat's top bar has the Flutter SDK's actions: search the help center (when the messenger shows help) and the user's other conversations (History). "Talk to the team" in that search comes back to the chat.
- In the chat: the time of each message (beside the team's name, under the user's messages, "Sent · 14:05" under the latest), the first-reply note while nobody has answered yet ("We'll get back to you here as soon as we can.", or the workspace's reply time), and a Send button with its icon.
- A "New message" pill when a reply arrives while the user is scrolled up, instead of the chat jumping to it; the chat scrolls to the newest message when the keyboard opens.
- VoiceOver announces a confirm card's new status line (working, done, failed, cancelled, expired) when it changes.
- Ask AI draws the answer's Markdown (bold, `inline code`, bullets and headings) instead of showing backticks and asterisks; `AnswerText` gives the same spans to custom screens. Sources cited twice (two sections of one article) are listed once: `AskSource.unique(_:)`, `MessageSource.unique(_:)`.
- An empty help center, tab or collection says so (`noArticles`).
- `ConversationController.waitingForTeam`.
- `Agent44Strings`: `back`, `dismiss`, `removeAttachment`, `supportUnavailable`, the key screen's texts (`keySetupTitle`, `keySetupStepsTitle`, `keySetupSteps`, `keySetupDebugOnly`), `newMessage` and `noArticles`. Every text and VoiceOver label the SDK shows now comes from `Agent44Strings`; the SDK ships English only and apps supply their translations.

### Fixed

- Close, back, attach, send, rating stars, the image viewer's close and in-app messages' close buttons have 44-point tap areas (they look the same size).
- Dynamic Type: faces, logos, tab icons and the launcher's badge grow with the text size; titles take two lines at the accessibility sizes instead of shrinking; tab labels stay on one line; the Online pill no longer wraps.
- A chat bubble's tail is on the speaker's side in right-to-left languages.
- The UIKit launcher button's VoiceOver label uses the app's `Agent44Strings`.

## 0.7.0

### Added

- Workflows (agent44's scripted conversations, AI agent › Workflows), which replaced bot scenarios. `Agent44.runWorkflow(_:)` and `Agent44Client.runWorkflow(_:conversationId:)` start one whose trigger is "started by your app" (`POST /v1/workflows/<id>/run`).
- The messenger's starter (`MessengerSettings.starter`, `WorkflowStarter`): a new chat opens with the workspace's greeting and a question before the user writes. Its choices sit as chips over the message box; a tap, or the user's first typed message, opens the conversation with `starter` (`StarterAnswer`) and agent44 writes the greeting, the answer and what comes next.
- Quick replies (`PickerStyle.quickReplies`): a question's choices drawn as chips over the message box for the newest message only, gone once it's answered. The bubble shows the question alone. `ConversationController.opening` and `quickReplies(_:)` give a custom chat the same.
- `Message.senderKind` (`.aiAgent` or `.workflow`, from `sender_kind`) and `Message.isFromAiAgent`: a workflow's messages are drawn with an initials tile and no AI label; only the AI agent's get the Horizon eyes and the "AI" pill, and VoiceOver says "AI" only for those.

### Removed

- `runBotScenario`: bot scenarios are gone from agent44 (`/v1/bot-scenarios` answers 404). Use `runWorkflow` with the workflow's id.

## 0.6.0

### Added

- In-app messages whose button starts a chat (`open_chat`, `.openChat`): the button opens a new conversation, where the workspace's AI agent answers first when it's on. The SDK declares the `open_chat` capability, so released SDKs never get these messages.
- `MessengerSettings.showUpdates`: the messenger leaves out its Updates tab when the workspace switches it off in Design studio › Messenger (`show_updates` in `/v1/messenger`). The newest update still shows on the home.

### Changed

- The AI agent is drawn as agent44's Horizon character, as on the web: its messages show a small planet in the brand colour with two white eyes (`HorizonAvatar`, colours from `HorizonPlanet` in the core) instead of an initial, the typing indicator shows the eyes scanning side to side while the AI agent is answering (still with Reduce Motion; people keep the three dots), and the launcher shows the two eyes instead of a chat bubble. Teammates keep their photo or initial: eyes always mean the AI agent.
- The messenger's Updates tab leads with the newest update, large (its main image, labels and date, title and a two-line summary, with no card around it), then lists the earlier ones under "Earlier" as a title and date on one line.
- The help center's home is laid out like the web messenger's Help tab: a pill-shaped search field, the help center's tabs as pills (near-black when selected), then the tab's collections (name, description, article count) and loose articles as rows on the page instead of inside cards. A collection's screen lists its sub-collections and articles the same way.
- Changelog labels: "New" is in the brand colour and the others are grey on every SDK.
- "Powered by agent44" shows at the bottom of the help center's home and the Updates tab too, as in the Flutter SDK, and on each screen it's a link: it opens `https://agent44.ai/?utm_source=ios_sdk&utm_medium=referral&utm_campaign=powered_by` in the browser (`Agent44Links.poweredByURL`), the same link (with each SDK's own `utm_source`) as the web messenger and the other SDKs.
- The Updates list has no "Load more" button: the next page loads by itself as you scroll near the end, with a small spinner until it arrives.
- Screens that are still loading their first content (Updates, Help, Messages) show only a spinner, without the title bar.
- The help center's tab pills are smaller (36 points high, still a 44-point tap area).

### Fixed

- VoiceOver reads out a reply that arrives while the chat is open (who wrote it, then its text), and conversations' unread dots say "Unread reply". New strings: `unreadReply`, `incomingMessage`, `sentAFile`.
- On iPad and in landscape the chat is a readable column (680 points at most) and bubbles stay at most 78% of it.
- A modal in-app message stays inside the safe area: a long message or large text scrolls inside the card instead of running under the status bar and home indicator.
- A message waiting for an event (`trigger`) is no longer lost when the app tracks the event before the launch check has its messages, or while another message is on screen: the event waits (up to a minute, the last 10 events) and its message shows once the check lands or the message on screen closes.

## 0.5.0

### Added

- Surveys: an in-app message can ask a 0 to 10 score, a star rating, a choice or a written answer (`InAppMessageKind.survey`, `InAppMessage.survey`, `engagement.respondToSurvey`). A star rating at or above the survey's threshold offers the App Store's review form afterwards (`StoreLink.reviewLink`).
- Event triggers: a message with `triggerEvent` waits for `Agent44.trackEvent` with that name instead of showing at launch (`InAppMessageCoordinator.onEvent`).
- Two button actions: `.deepLink` (the app's own scheme, opened only when it's in `deepLinkSchemes`) and `.requestPush`, which shows the system's notification prompt and registers for remote notifications.
- `/v1/prompts` is sent `caps` (`engagement.capabilities`) so agent44 only returns messages this app can show, and `push=granted` once notifications are allowed.
- Push registration sends `timezone` and `utc_offset_minutes`, for campaigns sent at each user's local time.
- `Agent44NotificationImage.attach(to:contentHandler:)` in `Agent44Core`, for a Notification Service Extension to show a campaign's image (`a44_image`), and `Agent44PushPayload.imageURL`.
- A changelog update's and a post's main image (`image` on `ChangelogEntry` and `Post`): above the title on its screen, and as the picture on its card (before, the first image in the text).
- Views for the dashboard's Engagement analytics: `engagement.trackChangelog(_:_:)` and `trackPost(_:_:)` report an update or post as shown (listed, or on the home) and clicked (opened), once each per session. The screens call them.

### Changed

- The help center's home no longer has an Ask AI row, as in Flutter. Ask AI still opens from a search and from `Agent44.showAskAi()`.
- The home's second line is "How can we help?", not the workspace's intro, and the reply time always shows under the button. "Send us a message" has its paper plane at the end.
- A tab or a screen opened on its own has a large title; the Help tab is titled "Help" and the Updates tab "Latest updates", as in the other SDKs.
- "Sent" shows under your last message once it's delivered.
- While the workspace's logo loads, its tile is neutral instead of showing the initial first.

### Fixed

- On iPad, screen titles sat at the screen's edge while the content was in a centred column. They share the column now.
- Text and icons on a brand-coloured button (Ask AI, the launcher) are now white whenever white reaches 3:1 on the brand colour, and black only on light colours such as yellow or orange. Before, white needed 4.5:1, so a saturated colour like pure red got black text that was hard to read.

## 0.2.0

### Added

- The home's greeting ends in "!" ("Hi there!") with a waving hand drawn by the SDK itself (wave.svg, bundled), instead of the 👋 emoji, which didn't draw on devices without an emoji font. The greeting, screen titles and the selected tab's label are a step lighter.
- Every SDK screen (home, messages, chat, help center, collections, articles, search, Ask AI, the changelog and posts) now sits on the messenger home's backdrop: a soft wash of the brand colour from the top end corner with twinkling brand-coloured dots. It is one shared component, still under Reduce Motion. The glow is now radial from the corner, as in Flutter, instead of a flat band.
- A missing, malformed or refused public SDK key no longer leaves the app stuck or the screens empty. The SDK's screens show "agent44 isn't set up", what's wrong with the key and, in debug builds, the steps to get one from Settings › Apps. Release builds say only that support isn't available.
- `configure` with a missing or malformed key no longer stops debug builds with an assertion.

### Fixed

- Fixed the `Agent44` module not compiling: Ask AI's `done` event gained `answerId` in the core, and the help screen now matches it.
- CocoaPods builds in Swift 5 mode, like SwiftPM (`swift-tools-version:5.9`). The podspecs no longer list Swift 6.0, which turned on strict concurrency checks that the UI module doesn't pass yet, so `pod lib lint` failed.
- Example: `A44_KEY` now reaches the app. It goes in a real `Info.plist`, because Xcode drops custom `INFOPLIST_KEY_` settings.

## 0.1.0

The first release of agent44 for iOS, a native port of the Flutter SDK (agent44-flutter 0.3.0), talking to the same API in the same way.

- **Messenger:** home, messages, help and updates tabs; the chat with the team's card, grouped bubbles, an "AI" label on the AI agent's messages and its sources, a typing indicator, older messages loading as you scroll up, ratings on closed conversations, and photo and file attachments (system photo picker and Files, up to 10 per message, 10 MB each).
- **Sends that don't get lost:** a message is on screen the moment Send is pressed and goes in the background with a client id, so a retry never sends it twice. Unsent messages survive the chat closing and the app restarting, and go again when the app is back online, once agent44 says repeats are safe. A refused one stays as "Not sent" with Try again and Delete.
- **Bot scenarios and rich content:** pickers, fields, carousels, files, GIFs and audio; `showMessage`, `welcomeMessages` and `runBotScenario`.
- **Help center:** tabs, collections, search as you type, articles in their web page (loaded with `?a44_embed=sdk`, links outside the help center open outside the app, its contact link opens the chat), and Ask AI with streamed answers and sources.
- **In-app messages:** force and recommended updates (store page from the dashboard or Apple's lookup), What's New, modals, sheets, banners and chat messages; once, every launch or until clicked; `onInAppMessage` to draw your own.
- **Changelog and posts**, rendered natively.
- **Identity:** `identify` (sent as the new user, kept only once agent44 has it; a logout during it wins), identity verification signatures on every request, the user and signature in the Keychain by default, `logout`, attributes, segments and timeline events.
- **Push:** APNs tokens, reply taps that open the conversation (even from a cold launch), campaign links, foreground handling and presentation options.
- **Look:** the workspace's brand colour (readable as text whatever it is), light and dark, Dynamic Type, VoiceOver labels, right-to-left layouts; `Agent44Theme` and `Agent44Strings` to change them.
- **Agent44Core:** every API without UI, Foundation only, unit-tested on Linux (CI also runs the tests on macOS).
- Not yet in this version: a tablet layout, videos playing inside help articles, persistent storage for the article page, and translated VoiceOver labels on four buttons (see the README).
- A privacy manifest (`PrivacyInfo.xcprivacy`).
