# CLAUDE.md

## What this is

PSSTream ("psst" + "stream") is a third-party PS5/PS4 Remote Play client for Apple devices:
iPhone, iPhone Duo (foldable), iPad, and Mac. It is a **clean Swift implementation**. It is not a port of chiaki or chiaki-ng.

Goals, in order:
1. A stable, low-latency stream on the local network.
2. Great layouts on every device, especially iPhone Duo (fold/unfold mid-session, half-folded posture).
3. Remote play over Tailscale (manual host IP), with PSN connection setup as a later extra.
4. Shareable via TestFlight, and possibly the App Store later.

## Hard rules

### Clean-room (most important)
- **Never read, open, fetch, search or paste source code from chiaki, chiaki-ng, chiaki4deck or any other GPL/AGPL Remote Play client.** That includes GitHub, code search, mirrors, and snippets in blog posts or issues.
- Protocol knowledge comes only from:
  - `docs/protocol/*.md` (the spec in this repo), and
  - packet captures and notes the owner provides in `research/`.
- If the spec is missing something, stop and add a `TODO(spec):` entry to `docs/protocol/OPEN_QUESTIONS.md`. Don't guess from memory of other projects' code.
- Encrypted parts of the protocol come from a separate spec-writer session's prose (kept private, outside this repo), per `docs/decisions/0003-clean-room-spec-writer.md`. Implementers read only that prose, never its underlying sources.
- Permissive-licensed sources (MIT/BSD/Apache) are fine for reference. Record what was used in `docs/protocol/SOURCES.md`.
- Every constant, key, port or magic value in code must cite its source in `SOURCES.md`.

### No Sony branding
- App name: **PSSTream**. Bundle ID prefix: `com.keanechi.psstream`.
- The brand leans on "psst" (a whisper, a secret stream), never on PlayStation:
  - Icon: the "Whoosh" frost-glass frames, and the "psstream" wordmark (see `docs/design/brand/README.md`).
  - Never use PlayStation shapes (triangle/circle/cross/square), Sony fonts or Sony colours.
  - Never write the name split as "PS Stream" or "PS-Stream".
- No "PlayStation", "PS5" or "DualSense" in the icon, bundle ID or marketing headlines.
- Describing compatibility in body text is fine ("works with PS5 consoles").
- Show this disclaimer in the About screen: "Not affiliated with or endorsed by Sony Interactive Entertainment."

### Secrets
- Never commit registration keys, PSN tokens, account IDs or pcaps containing them. `research/` is git-ignored except for `README.md`.

## Tech stack

- Swift 6 with strict concurrency, SwiftUI, minimum iOS/iPadOS/macOS 26.
- **XcodeGen** (`project.yml`) generates the Xcode project. Never hand-edit `.xcodeproj`, and keep it out of git.
- Apple frameworks only, unless there's a clear gap:
  - Network.framework: UDP/TCP and discovery
  - CryptoKit: crypto. If an algorithm or curve CryptoKit lacks is needed, flag it before adding a dependency.
  - VideoToolbox + Metal (AVSampleBufferDisplayLayer fallback): H.264/HEVC decode and display
  - GameController: DualSense/DualShock/MFi input, haptics, light bar
  - AVFAudio: audio. Check Apple's built-in codec support before adding a library.
- Any third-party dependency must be permissive-licensed and approved by the owner first.

## Layout

```
project.yml
Packages/RemotePlayKit/        # all protocol + media logic, platform-agnostic
  Sources/RemotePlayKit/
    Discovery/  Registration/  Session/  Transport/  Crypto/
    Video/  Audio/  Input/  Stats/
  Tests/RemotePlayKitTests/    # golden-packet tests from research fixtures
Apps/Shared/                   # SwiftUI views shared by all targets
Apps/iOS/                      # iPhone, iPhone Duo, iPad target
Apps/macOS/                    # native macOS target (not Catalyst)
docs/protocol/                 # the spec, SOURCES.md, OPEN_QUESTIONS.md
docs/decisions/                # short ADRs
research/                      # owner's captures and notes (git-ignored)
scripts/                       # build/test helpers
```

`RemotePlayKit` must not import UIKit or AppKit.

## Commands

```bash
brew install xcodegen               # one-time
xcodegen generate                   # regenerate the project after editing project.yml
swift test --package-path Packages/RemotePlayKit
scripts/build.sh ios                # xcodebuild for the iOS simulator
scripts/build.sh mac                # xcodebuild for macOS
```

Run `swift test` and both builds before calling any task done.

## Streaming principles (Moonlight-style)

- The console owns the encoder. Only resolution, fps, bitrate and codec are negotiated at session start.
- Decode with VideoToolbox and show with Metal (ADR 0005): newest frame per display-link tick, AVSampleBufferDisplayLayer only as the fallback setting. Keep the jitter buffer minimal and drop late frames instead of queuing them.
- Pace frames to the display link. ProMotion/120Hz is available on iPhone Duo, iPad Pro and recent Macs.
- Prefer HEVC when the console offers it.
- Send input on change, off the main thread, never tied to the frame tick.
- Always have a stats overlay: rtt, decode time, dropped frames, bitrate.

## Device notes

- **iPhone Duo:** the inner screen is roughly 1.4:1 and the cover screen is smaller.
  - Fold/unfold changes the window size live. Resize the display layer without restarting the session.
  - Request the stream resolution for the inner screen.
  - Offer fit, fill and zoom scaling modes.
  - Half-folded posture: video on the top half, touch controls on the bottom half. Detect it from an OS posture API if iOS exposes one, otherwise from window geometry.
- **iPad:** support Stage Manager and Split View at any window size, plus pointer and keyboard.
- **Mac:** native windowing and full screen, keyboard/mouse mapping, network client entitlement for the sandbox.
- **Tailscale:** LAN discovery (broadcast) won't cross it, so manual host IP entry is a first-class flow. Keep UDP payloads under a 1280-byte path MTU when the user turns on "VPN mode".

## Working style

- Talk to the owner casually and keep explanations simple. Technical terms are fine, but don't overcomplicate.
- Small commits, one milestone at a time (see `docs/KICKOFF.md`).
- When blocked on protocol details, say exactly what capture or info is needed instead of guessing.
