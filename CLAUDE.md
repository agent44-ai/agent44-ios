# CLAUDE.md

Guidance for Claude (and humans) working on agent44's iOS SDK. Keep it current: when a convention changes, update this file in the same change.

## What this is

The native iOS SDK for [agent44](https://agent44.ai): a port of the Flutter SDK (`agent44-ai/agent44-flutter`, `lib/src/`) that talks to the same API (`harithwick/agent44-nextjs`, `app/api/v1/**`, contracts in `docs/sdk/*.md` and `docs/developers/api-*.md`) in the same way. **Keep it in step with both.** When the Flutter SDK or the server changes a wire behaviour (an endpoint, a header, a field, a retry rule, a payload key), change it here in the same way; where Flutter and the server disagree, the server's code wins.

## Layout

| Path | What |
|---|---|
| `Sources/Agent44Core/` | Foundation only, builds on Linux: `Core/` (HTTP with ETag cache and GET-only retries, identity, storage incl. Keychain and `SecureIdentityStorage`, links, device context, errors, logging), `Models/`, `API/` (one struct per area, as Flutter's `lib/src/api/`), `Messenger/` (the outbox, `ConversationController`: the chat without UI, poll policy), `Engagement/` (in-app message rules, store links), `Client/` (`Agent44Client`, `Agent44Runtime`: everything the facade does that isn't drawing), `Theme/` (colour math and palette, `Agent44Strings`) |
| `Sources/Agent44/` | SwiftUI + UIKit, iOS 15+. Every file is inside `#if canImport(UIKit)`. `Agent44.swift` is the public facade; `UI/` shared pieces (`SDKContext`, `Common`, `DocView`, `Presentation`), `Messenger/`, `Help/`, `Engagement/`, `Launcher.swift`, `Theme/`, `PrivacyInfo.xcprivacy` |
| `Tests/Agent44CoreTests/` | XCTest for the core, with a fake transport (`Support.swift`) and a `URLProtocol` stub |
| `Example/` | The example app as an XcodeGen spec (`project.yml`) |
| `Agent44Core.podspec`, `Agent44.podspec` | CocoaPods: two pods, so `import Agent44Core` and `Agent44Core.x` work as in SwiftPM |

Cross-module internals use `package` access (SwiftPM sets the package name; the podspecs pass `-package-name agent44`).

## Rules

- Wire behaviour matches Flutter exactly: headers (`Authorization: Bearer`, `X-A44-Anonymous-Id`, `X-A44-User-Id`, `X-A44-User-Hash`, `User-Agent: agent44-ios/<version>`, and `X-A44-SDK: ios` / `X-A44-SDK-Version` / `X-A44-Platform: ios` on every request, `Agent44HTTP.sdkHeaders`), the ETag cache, retries (GETs only), the outbox's client ids, the device attribute keys, query parameters. Put new wire logic in the core and test it there.
- Logic goes in `Agent44Core` (testable on Linux); the UI module draws. A screen that needs new behaviour gets it from a core type (`ConversationController`, `Agent44Runtime`) rather than doing it in a view.
- Never log or send to `onError` message contents, push tokens or signatures. Release builds log nothing.
- Links the SDK opens go through `Agent44Links` (`SDKContext.openLink` in the UI).
- The look follows Flutter's `messenger_style.dart` (`MessengerPalette.make`); text is `Agent44Strings` (Flutter's `strings.dart`), never a literal in a view.
- iOS 15 APIs only, or behind `#available`.
- Bump `agent44SDKVersion` (`Sources/Agent44Core/Core/Log.swift`), both podspecs and `CHANGELOG.md` together.

## Commands

```bash
swift build && swift test            # the core, on macOS or Linux
xcodebuild build -scheme Agent44 -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
xcodebuild test -scheme Agent44-Package -destination 'platform=iOS Simulator,name=iPhone 16'
cd Example && xcodegen && open Agent44Example.xcodeproj
pod lib lint Agent44.podspec --include-podspecs=Agent44Core.podspec
```

CI (`.github/workflows/ci.yml`) runs the core's tests on Linux and macOS, builds the SDK and the example app for the iOS simulator, and lints the podspecs.

## Releasing

Trunk-based: `main` only, squash-merged PRs with Conventional Commit titles, and a `vX.Y.Z` tag runs `.github/workflows/release.yml`. The steps are in `RELEASING.md`; contributor rules in `CONTRIBUTING.md`.
