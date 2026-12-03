# agent44 example app

Every screen of the SDK behind a button, signing in and out, and push. agent44 is at [agent44.ai](https://agent44.ai).

```sh
brew install xcodegen
cd Example
xcodegen
open Agent44Example.xcodeproj
```

Put your iOS app's public key (Settings › Apps in agent44, `a44_pub_…`) in `project.yml`'s `A44_KEY`, or build with `xcodebuild … A44_KEY=a44_pub_…`. For push, give the target the Push Notifications capability and your own bundle id and team.
