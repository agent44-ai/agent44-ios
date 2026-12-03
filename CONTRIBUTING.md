# Contributing to agent44 for iOS

Thanks for helping. Bug reports, fixes and docs improvements are all welcome. agent44 is at [agent44.ai](https://agent44.ai).

## Before you start

- **Bugs and feature requests:** open an issue with the SDK version, your platform and OS version, what you did, what you expected and what happened. Leave your SDK key, user ids and signatures out: issues are public.
- **Anything about your agent44 account or workspace:** email [support@agent44.ai](mailto:support@agent44.ai).
- **Security problems:** never in an issue. See [SECURITY.md](SECURITY.md).
- For a larger change, open an issue first so we can agree on the approach before you write it.
- **Keep in step with agent44-flutter and the server.** This SDK is a port of the [Flutter SDK](https://github.com/agent44-ai/agent44-flutter). Wire behaviour (endpoints, headers, fields, retries, polling) must match it; if your change alters one, say so in the PR so the other SDKs follow.

## Making a change

1. Fork the repository and branch from `main`.
2. Make the change, with a test for any bug fix.
3. Run the checks CI runs:

   ```sh
   swift build && swift test
   ```

4. Add a line under `## Unreleased` in [CHANGELOG.md](CHANGELOG.md) if users will notice the change.
5. Open a pull request against `main`.

## Pull request titles

Pull requests are squash merged, so the PR title becomes the commit on `main`. Write it as a [Conventional Commit](https://www.conventionalcommits.org):

- `feat: show a typing indicator while the AI agent answers`
- `fix: keep unsent messages after the app restarts`
- `docs: explain identity verification in the README`
- `feat!: rename configure's userId option` (a `!` marks a breaking change)

Other types: `refactor`, `test`, `chore`, `ci`, `perf`.

## Licence

By contributing you agree that your contribution is licensed under this repository's [MIT License](LICENSE).
