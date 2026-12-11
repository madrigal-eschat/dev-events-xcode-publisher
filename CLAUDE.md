# Maintaining the Xcode publisher

This is a Swift package for a small macOS companion to Xcode, which has no
plugin API that can observe editor events. The design, the capability
research and the open questions are in
`docs/superpowers/specs/2026-12-06-xcode-publisher-design.md`. The dev-events
`MESSAGE-FORMAT.md` (in `dev-events-mqtt`) is normative. Publish only event
types defined there, and raise any new event as a proposal instead of
emitting it.

## Commands

Run `swiftlint lint --strict` and
`swift format lint --strict --recursive Package.swift Sources Tests` (use
`swift format format --in-place …` to fix). Run `./scripts/coverage.sh` for
tests and `coverage/lcov.info`, then
`diff-cover coverage/lcov.info --compare-branch=origin/main --fail-under=100`.
Run `./scripts/integration-test.sh` (Docker) or
`./scripts/integration-test.sh --brew` for real MQTT delivery to a throwaway
loopback Mosquitto. `swift test --filter <Suite>` runs one suite.

## Layout

- `Sources/DevEventsCore`: pure logic with no macOS frameworks. This covers
  event model and modes, settings, envelope, Behaviors handling, reflog and
  xcresult parsing, and the MQTT message, options and failure-code types
  behind the `MQTTTransport` seam. Its only dependency is Yams, for the settings file.
- `Sources/DevEventsXcode`: macOS glue behind small seams. This covers the
  mqtt-nio adapter (`MQTTNIOTransport`, on a Network.framework event loop
  group so TLS stays the system's), Keychain, FSEvents, NSWorkspace focus, the
  watch router, the installers and the CLI. The CLI takes all side effects
  through `CLI.Dependencies` so every command is unit-tested.
- `Sources/devevents-xcode`: the composition root (`main.swift`,
  `LiveDependencies.swift`). It is not in a test bundle and so not in the
  coverage report. Keep it to wiring only.

Tests use Swift Testing. Keep new code testable through injected closures
rather than adding exclusions. Use temporary folders, an in-process
`NWListener` broker and a custom `NotificationCenter` instead of real Xcode.

## Rules

- Every event defaults to `OFF`. `REDACTED` keeps required fields only, and
  every optional field must stay switchable off.
- Never put file contents, commit messages, test names or failure text,
  prompts or credentials in payloads or logs. Log only event type and
  outcome code.
- The broker password goes only into the Keychain.
- Publishing commands always exit 0 so an Xcode Behavior never fails.
- Keep shared workflow references in `.github/workflows/ci.yml` pinned to
  released `ci-workflows` commits. semantic-release handles the release and
  rewrites `Version.swift`.
- Signing and notarization are out of scope. Release binaries are unsigned.
