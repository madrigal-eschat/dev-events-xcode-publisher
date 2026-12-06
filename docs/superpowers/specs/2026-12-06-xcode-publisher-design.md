# dev-events Xcode publisher: design

Status: initial design, written 2026-12-06 before implementation. Decisions
marked **[call]** were made by the builder on the owner's behalf and are
listed for review at the end. Items marked **[open]** are recorded, not
decided.

## Intent

Publish Xcode activity as dev-events (CloudEvents 1.0, structured JSON over
MQTT, `MESSAGE-FORMAT.md` in `dev-events-mqtt` is normative), to the same
quality bar and with the same CI shape as the JetBrains and Orca publishers.

Xcode has no in-process plugin API. Xcode Source Editor Extensions only add
menu commands that transform the current buffer; they cannot observe builds,
saves, focus or the debugger. So this publisher is a small native macOS
companion that collects signals from outside Xcode.

## Goals

- Emit only event types defined in `MESSAGE-FORMAT.md` (1.2).
- Source `editor/{host}/xcode/xcode`; `sourcetype: editor`; subject is the
  project root relative to the home directory (`~/...`).
- Per-event mode `OFF` / `REDACTED` / `FULL`, default `OFF`, like the
  siblings. Every optional field can be switched off (`REDACTED` omits all
  optional fields; test counts are normalised).
- Host label and subject are user-configurable; optional home-network gate
  (CIDR) as in the JetBrains publisher.
- Broker password in the macOS Keychain, never in the config file, logs or
  payloads. No file contents, commit messages, prompts or credentials in
  payloads or logs.
- Fire-and-forget QoS 0.

## Non-goals

- Keypresses (`devevents.keypresses`): skipped on purpose. It would need the
  Input Monitoring or Accessibility permission and a global event tap, which is
  a privacy cost the owner ruled out.
- Signed or notarized builds. Release artifacts are unsigned; see
  [Release](#release).
- A GUI settings window. Settings are a JSON file plus CLI commands.
- Any new event type. Proposals are listed at the end, not emitted.

## Research and verification

Everything below was checked on the builder's machine: macOS 27.2.1, Xcode
27.2 (27B52), Swift 6.4.2, unless it says otherwise. The Xcode GUI itself was
not driven, so nothing was observed firing from a real Xcode session.

### Xcode Behaviors (Settings > Behaviors)

A Behavior can **Run** a script (an executable file, or an Automator workflow,
which Xcode now rejects: `Automator workflows are not currently supported`).

- Event identifiers, from `IDEKit` and `IDEFoundation` strings and the
  `IDEAlertDefaults.plist` shipped in Xcode: `Xcode.AlertEvent.BuildStart`,
  `BuildSucceeds`, `BuildFails`, `TestingStart`, `TestingSucceeds`,
  `TestingFails`, `RunStart`, `RunCompletes`, `RunPauses`,
  `RunExitsUnexpectedly`, plus find, install, localization and bot events.
  The user's configured Behaviors live in `com.apple.dt.Xcode` defaults under
  `Xcode.AlertEvents.17_0`.
- **Environment variables** given to the script, from the strings next to the
  run-script alert's launch code in `IDEKit` (`Behaviors/Alerts`):
  `XcodeWorkspace`, `XcodeWorkspacePath`, `XcodeProject`, `XcodeProjectPath`,
  `XcodeAlertAffectedPaths`, `XcodeDeveloperDirectory`,
  `XcodeDeveloperApplicationsDirectory`, `XcodeDeveloperPlatformsDirectory`.
  There is **no variable naming the event** (no `XcodeAlertType`), and the
  Behaviors UI takes a script path with no arguments. So each event needs its
  own wrapper script; `devevents-xcode install-behaviors` writes them.
- Not verified: which variables are populated for a Swift package opened as a
  folder (there is no `.xcodeproj`), and whether `XcodeWorkspacePath` is set
  for a plain project (Xcode wraps it in an implicit workspace).

### How a Behaviors script knows its project **[open]**

The design question from the brief. Findings and the chosen order:

1. `XcodeWorkspacePath`, then `XcodeProjectPath`, from the script's
   environment (names verified in the binary, values not observed live). The
   subject is the containing directory of the `.xcworkspace` / `.xcodeproj`;
   for a workspace inside a project (`Foo.xcodeproj/project.xcworkspace`) the
   directory above the `.xcodeproj`; for a package workspace
   (`.swiftpm/xcode/package.xcworkspace`) the package directory.
2. Fallback not implemented, recorded for the owner: ask Xcode over Apple
   Events (`tell application "Xcode" to path of active workspace document`).
   That needs the Automation permission (a TCC prompt the first time) and
   reports the front window, which can differ from the window that built.
   `lsof` on the Xcode process and `NSWorkspace` do not say which window built,
   so they are worse.
3. If neither is available the event is sent without `subject`. The
   protocol makes `subject` optional, so the event is still valid.

Decision needed: is the AppleScript fallback worth a TCC prompt? Default in
this build: no.

### `.xcresult` bundles (test counts)

`xcrun xcresulttool get test-results summary --path <bundle> --compact`
exists in this Xcode (tool version 25407, schema 0.5.0). Its JSON has
`passedTests`, `failedTests`, `skippedTests`, `expectedFailures`, `startTime`
and `finishTime` (UNIX seconds, double), all checked in `--schema`. It also
has test names and failure messages, which this publisher never reads into a
payload.

Xcode writes test bundles to
`~/Library/Developer/Xcode/DerivedData/<Name>-<hash>/Logs/Test/*.xcresult`, and
each DerivedData folder's `info.plist` has `WorkspacePath`, which maps it back
to the project (verified on a real DerivedData folder). Not verified: that the
bundle is complete when the `TestingSucceeds` / `TestingFails` behavior runs.
If the summary cannot be read, the publisher falls back to normalised counts
and its own start/finish timing, so the event is still sent.

### Build and test durations

Behaviors give start and end events but no duration. The CLI records the
start time in a small state file per project and kind
(`~/Library/Application Support/dev-events-xcode/state/`) and computes
`duration_ms` at the end event. A missing start (publisher installed mid-build)
gives `duration_ms: 0`. `exit_code` is not available from Xcode and is never
sent.

### Editor focus

`NSWorkspace.didActivateApplicationNotification` and
`didDeactivateApplicationNotification`, filtered on bundle identifier
`com.apple.dt.Xcode`, give `editor.focus.gained` / `editor.focus.lost`
without any permission. These are documented AppKit APIs; the filtering and
mapping are unit-tested by posting notifications on the workspace
notification centre.

### File saved

FSEvents with `kFSEventStreamCreateFlagFileEvents` reports per-file
modifications under watched roots, with no permission for folders the user
owns (folders under `~/Desktop`, `~/Documents` and `~/Downloads` can trigger a
Files and Folders TCC prompt). FSEvents cannot say which process wrote a
file, so the watcher:

- watches only configured project roots (`watchPaths`),
- ignores `.git`, `DerivedData`, `.build`, `build`, `xcuserdata`,
  `.swiftpm` and `*.xcuserstate` paths,
- by default publishes only while Xcode is the frontmost app
  (`requireXcodeFrontmost`), so terminal edits and `git checkout` with Xcode in
  the background do not count.

Writes from formatters running inside Xcode while it is frontmost still count;
that is accepted.

### Version control

Reading the git reflogs needs no hooks and no repository changes. Verified
locally with git: `logs/HEAD` gets one line per change, and the message after
the tab starts with:

| Reflog message prefix | Event |
|---|---|
| `commit:`, `commit (initial):`, `commit (amend):`, `commit (merge):` | `devevents.vcs.committed` |
| `checkout: moving from A to B` | `devevents.vcs.branch.changed` |
| `update by push` in `logs/refs/remotes/<remote>/<branch>` | `devevents.vcs.pushed` |

`fetch` updates the remote-tracking reflog with message `fetch`, so pushes and
fetches are distinguishable. Only the prefix is read; the commit message that
follows it is never parsed into a payload or logged. The branch name for
`branch.changed` comes from `.git/HEAD` (`ref: refs/heads/<name>`); a detached
HEAD sends no `branch` field.

Limits: this sees commits from any tool, not just Xcode's Source Control
menu, so the same `requireXcodeFrontmost` gate applies. A push to a URL with
no remote-tracking ref is not seen. Worktrees and submodules with a `.git`
file are resolved through the `gitdir:` line.

### Breakpoint hit

LLDB supports scripted stop hooks (`target stop-hook add -P <class>`). Verified
locally with `xcrun lldb`: a stop hook added before any target is created goes
to the dummy target and is copied into new targets, and `handle_stop` gets
`eStopReasonBreakpoint` plus the frame's file and line. A breakpoint stop
reported `reason=3 bp=True file=/…/main.c line=4`; the initial launch stop
reported a non-breakpoint reason and was filtered out.

Xcode's debugger reads `~/.lldbinit-Xcode` if it exists, otherwise
`~/.lldbinit` (LLDB's application-specific init file; the `.lldbinit-` prefix
is in the LLDB framework). `devevents-xcode install-lldb` writes the Python
hook to the support folder and prints the two lines to add to that file; it
does not edit the user's init file. The hook spawns `devevents-xcode
breakpoint --file … --line …` without waiting, so the debugger is not slowed
down by the network. Not verified inside Xcode's GUI debugger.

The `RunPauses` behavior is not used for this: it fires on any pause (manual
pause, crash, breakpoint) and has no location.

### File opened / closed

Possible only through the Accessibility API: Xcode's windows expose
`AXDocument` (the file URL of the focused editor) and an observer can watch
`kAXFocusedUIElementChangedNotification` / `kAXTitleChangedNotification`.
That needs the Accessibility permission and only sees the *focused* document
changing; it cannot tell an editor tab closing from switching tabs. Not
implemented in this version. Recorded as a decision for the owner.

### Capability table

| dev-events type | Xcode signal | Class | In this build |
|---|---|---|---|
| `devevents.task.started` | Behavior Build Starts | Reliable (manual setup) | Yes |
| `devevents.task.succeeded` | Behavior Build Succeeds + state file timing | Reliable (manual setup) | Yes |
| `devevents.task.failed` | Behavior Build Fails + state file timing; no `exit_code` | Reliable (manual setup) | Yes |
| `devevents.test.started` | Behavior Testing Starts | Reliable (manual setup) | Yes |
| `devevents.test.succeeded` / `failed` | Behavior Testing Succeeds / Fails + newest `.xcresult` summary | Reliable; counts best effort | Yes |
| `devevents.editor.focus.gained` / `lost` | `NSWorkspace` activation notifications | Reliable, no permission | Yes (watcher) |
| `devevents.file.saved` | FSEvents on configured roots, Xcode frontmost | Heuristic, no permission | Yes (watcher) |
| `devevents.vcs.committed` | `logs/HEAD` reflog `commit…` | Reliable for git; any tool | Yes (watcher) |
| `devevents.vcs.branch.changed` | `logs/HEAD` reflog `checkout:` + `.git/HEAD` | Reliable for git; any tool | Yes (watcher) |
| `devevents.vcs.pushed` | remote-tracking reflog `update by push` | Reliable for git with tracking refs | Yes (watcher) |
| `devevents.breakpoint.hit` | LLDB scripted stop hook in `~/.lldbinit-Xcode` | Needs manual setup; GUI unverified | Yes |
| `devevents.file.opened` / `closed` | Accessibility `AXDocument` | Needs Accessibility permission; approximate | No |
| `devevents.keypresses` | Event tap | Needs Input Monitoring; excluded by owner | No |
| `devevents.vcs.pullrequest.*` | none in Xcode | Not possible | No |
| `devevents.agent.*` | Xcode's coding assistant has no observable hook | Not possible today | No |

## Architecture **[call]**

A Swift package (SwiftPM), macOS 14+, Swift 6 language mode, one third-party
runtime dependency, `mqtt-nio` (see "MQTT client").

- `DevEventsCore` (library): pure logic. Event types and modes, settings model
  and JSON coding, envelope and topic, payload builders per mode, subject and
  project-root resolution, CIDR gate, reflog parsing, xcresult summary
  parsing, Behaviors environment handling, and the MQTT message and failure-code
  types behind the `MQTTTransport` seam (no networking).
- `DevEventsXcode` (library): macOS glue behind small protocols. The
  mqtt-nio adapter (`MQTTNIOTransport`), Keychain password store, FSEvents watcher, NSWorkspace
  focus observer, process runner for `xcresulttool`, the CLI command
  implementation and the watcher daemon.
- `devevents-xcode` (executable): a one-line `main.swift` calling the CLI.

CLI:

| Command | Purpose |
|---|---|
| `behavior <build-started\|build-succeeded\|build-failed\|test-started\|test-succeeded\|test-failed>` | Called by the wrapper scripts Behaviors run. |
| `breakpoint --file <path> --line <n>` | Called by the LLDB hook. |
| `watch` | Long-running watcher (focus, file saves, git). Run by a launchd agent. |
| `install-behaviors` | Writes the six wrapper scripts and prints the Behaviors setup steps. |
| `install-lldb` | Writes the LLDB hook and prints the init-file lines. |
| `install-launch-agent` | Writes `~/Library/LaunchAgents/com.github.madrigal-eschat.dev-events-xcode.plist` and prints the `launchctl` command. |
| `config init\|path\|show` | Create, locate and print the settings file (no secrets). |
| `password set` (reads stdin) / `password clear` | Keychain password. |

Why a short-lived CLI per Behavior event rather than an IPC call to the
watcher: Behaviors and the LLDB hook keep working when the watcher is not
installed, there is no socket protocol to secure, and connect-publish-
disconnect on a LAN broker is a few milliseconds. The watcher opens one
connection per event too, which keeps both paths identical. Bursts of
FSEvents are coalesced per file (FSEvents latency 0.5 s).

### MQTT client **[call]**

**Superseded 2026-12-06.** The first draft chose a small own MQTT 3.1.1 client
(CONNECT, CONNACK, PUBLISH QoS 0, DISCONNECT over `Network.framework`) so
there was no dependency to audit. The owner decided to use the maintained
library instead ("seems the right choice to me"), because a maintained,
widely used client is better than owning a protocol implementation, and the
owner may later want persistent sessions or QoS 1.

The publisher now uses `mqtt-nio` 2.13.0 (pinned exactly, with `swift-nio`
2.105.3 and `swift-nio-transport-services` 1.28.0, which the adapter imports
directly; `Package.resolved` is committed). 2.13.0 is the latest stable
release, targets Swift tools 5.7 and macOS 10.14, and builds in Swift 6
language mode. The 3.0 line needs macOS 15 and is still a release candidate,
so it is not used.

- **Boundary.** `DevEventsCore` keeps `MQTTTransport`, now one call,
  `publish(_:options:)`, plus `MQTTMessage`, `MQTTConnectOptions` and the
  `MQTTError` failure codes. `EventPublisher`, `PublishEnvironment`
  (`makeTransport`) and the CLI are unchanged. Unit tests use a fake
  transport. `MQTTNIOTransport` in `DevEventsXcode` is the only code that
  imports mqtt-nio.
- **TLS.** The adapter creates a `NIOTSEventLoopGroup`, so mqtt-nio takes its
  Network.framework path and `ssl://` and `mqtts://` use the system's TLS and
  trust store. mqtt-nio lists `swift-nio-ssl` as an unconditional macOS
  dependency, so BoringSSL is compiled and linked, but it is not used at
  runtime. SwiftPM offers no way to leave it out.
- **Short-lived process.** Each publish builds one client and one
  single-thread event loop group, connects, publishes at QoS 0, disconnects,
  and shuts both down before returning. The connect timeout is 250 ms
  (`MQTTNIOTransport.connectTimeout`; the owner's call, 2026-12-06, because
  the CLI runs once per Behavior event and a down broker must not stall it).
  It bounds the connection bootstrap: DNS lookup, TCP connect and TLS
  handshake (mqtt-nio's channel only becomes active once Network.framework
  reports the connection ready). Waiting for the CONNACK has a separate 3 s
  limit (`responseTimeout`). Pings are off.
- **Failure codes.** CONNACK return codes 4 and 5 map to `broker_auth_failed`,
  other refusals to `broker_refused_<n>`, mqtt-nio and connect timeouts to
  `timed_out`, a closed connection to `connection_closed`, protocol errors to
  `malformed_packet`, and everything else (Network.framework and TLS errors)
  to `connection_failed`.
- **Measured** on this Mac, release build, one `behavior` event to loopback
  Mosquitto, 5 runs each (median of the warm runs; the first run of a new
  binary pays about 215 to 245 ms for the system's first-launch checks in
  both builds):

  | | Own client | mqtt-nio |
  |---|---|---|
  | Wall time per event, median | 31.7 ms | 34.0 ms |
  | Release binary | 629,952 bytes | 14,223,904 bytes (7.7 MB stripped) |
  | Broker port closed (connection refused) | 31 ms | about 310 ms (250 ms connect timeout, was 3,058 ms with a 3 s timeout) |

  Network.framework reports a refused connection as a "waiting" state, and
  mqtt-nio's NIOTS bootstrap waits for it instead of failing, so a reachable
  host with nothing listening costs the full connect timeout. The `homeSubnet`
  gate still skips publishing off the home network.

### Settings **[call]**

`~/Library/Application Support/dev-events-xcode/config.json`, same names as
the siblings where they overlap:

| Key | Default | Meaning |
|---|---|---|
| `brokerUrl` | `tcp://localhost:1883` | No credentials in the URL (rejected). |
| `username` | `""` | Password is in the Keychain (service `dev-events-xcode`, account `broker-password`). |
| `clientId` | generated, saved | Suffixed per process with `-<pid>` so the CLI and watcher never kick each other off. |
| `topicPrefix` | `dev-events` | |
| `includeHost` | `true` | Topic `{prefix}/{host}`; off gives `{prefix}`. |
| `hostLabel` | `""` | Override for the host; blank uses the first label of the hostname. |
| `homeSubnet` | `""` | IPv4 CIDR; blank publishes on any network. |
| `includeProject` | `true` | Off omits `subject`. |
| `watchPaths` | `[]` | Project roots for file and git watching. |
| `requireXcodeFrontmost` | `true` | Gate for watcher-derived file and git events. |
| `eventModes` | all `OFF` | Map of event type to `OFF`/`REDACTED`/`FULL`. |

Mode semantics, per event:

- `OFF`: not published.
- `REDACTED`: required fields only. Optional fields (`name`, `file_path`,
  `line`, `branch`) are omitted; test counts are normalised (`1/0/0` or
  `0/1/0`). `duration_ms` is required and always sent.
- `FULL`: all fields. `file_path` is relative to the project root, or `~/…` /
  absolute when outside it.

## Repository and CI (madrigal-eschat standard) **[call]**

Mirrors the Orca publisher, which uses `madrigal-eschat/ci-workflows` pinned
to `901ba5472928a008524b102bfbdd2fb98637aef2` (v1.2.0). That release has no
Swift workflow, so the Swift job is inline in `ci.yml`; the other jobs reuse
the shared workflows at the same pin:

- `swift` (inline, `macos-latest`): `swiftlint --strict`,
  `swift format lint --strict --recursive`, `swift build`, `swift test
  --enable-code-coverage`, `llvm-cov export -format=lcov` via
  `scripts/coverage.sh`, and on pull requests `diff-cover --fail-under=100`
  against `origin/<base>`. The Swift compiler is the typecheck.
- `integration` (inline, `macos-latest`): Mosquitto from Homebrew on a random
  loopback port, then the integration test. Docker is not available on GitHub
  macOS runners, so `docker-compose.yml` is for local use only, as in the Orca
  publisher.
- `gitleaks`, `commitlint`, `markdown-lint`, `prose-lint`, `semantic-release`
  from the shared workflows.
- `release-assets` (inline, after a release): builds a universal
  (`arm64` + `x86_64`) release binary and attaches a `.tar.gz` to the GitHub
  release.

Suggested follow-up for the owner: upstream the Swift job as
`_swift-ci.yml` in `ci-workflows`.

## Release

Semantic-release on `main`, as in the siblings; `@semantic-release/exec`
updates `Sources/DevEventsXcode/Version.swift`, and `@semantic-release/git`
commits it with `CHANGELOG.md`. Binaries are **not signed or notarized**
(out of scope). Consequences, documented in the README: Gatekeeper quarantines
the downloaded binary (`xattr -d com.apple.quarantine`), and the Keychain item
is bound to the binary's code identity, so a new unsigned build may ask once
for Keychain access. Building from source avoids the quarantine step.

## Testing

TDD with Swift Testing. Unit tests cover settings parsing and defaults,
envelope and topic, payload builders per mode, subject and file-path
formatting, CIDR gate, reflog parsing, xcresult parsing, Behaviors handling
and timing, the publish session against an in-memory transport, the mqtt-nio
adapter against an in-process `NWListener`, the FSEvents watcher on a temp folder, focus mapping with
synthetic notifications, and the CLI with fakes. The Keychain store takes
its `SecItem` calls as an injected `SecItemAPI`, and its tests use an
in-memory fake, so the test suite never reads or writes a real keychain. An integration test publishes
through the real client to a throwaway loopback Mosquitto
(`scripts/integration-test.sh`, Docker locally or Homebrew in CI) and checks
the received envelope with `mosquitto_sub`.

## Proposed protocol additions (not emitted)

- `devevents.run.started` / `devevents.run.exited`: Xcode's Run Starts / Run
  Completes / Run Exits Unexpectedly behaviors are reliable and are the most
  common Xcode action besides build. They do not fit `task.*` well, since a
  run is open-ended rather than a job with success or failure.
- `devevents.debugger.paused`: for the `RunPauses` behavior, which fires on
  any pause, not only breakpoints.

## Calls made on the owner's behalf (please review)

1. Companion CLI plus launchd watcher instead of an extension.
2. `mqtt-nio` for MQTT (replaced the own minimal client; see "MQTT client").
3. Wrapper scripts per Behavior, since Behaviors pass no event name.
4. Git events from reflogs rather than installed hooks.
5. `requireXcodeFrontmost` default on for file and git events.
6. LLDB hook installed by the user editing `~/.lldbinit-Xcode`, not by the
   tool.
7. File opened/closed not implemented (Accessibility permission).
8. Project for Behaviors from `XcodeWorkspacePath`/`XcodeProjectPath`, no
   AppleScript fallback.
