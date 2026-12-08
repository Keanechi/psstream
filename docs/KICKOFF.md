# Kickoff prompt

Paste everything below the line into Claude Code, from the repo root, after `CLAUDE.md` is in place.

---

Read CLAUDE.md first and follow it strictly, especially the clean-room rule.

We're building PSSTream: a clean Swift Remote Play client for PS5/PS4 on iPhone, iPhone Duo, iPad and Mac. Work through the milestones below in order. At the end of each one, stop and give me a short summary covering what works, what you tested, and what you need from me. Then wait for my go-ahead before starting the next one.

## M0: Scaffold
- Set up `project.yml` (XcodeGen) with:
  - an iOS app target (iPhone + iPad, including iPhone Duo)
  - a native macOS app target
  - the local `RemotePlayKit` Swift package
- Add `scripts/build.sh` (ios | mac) and `scripts/test.sh`.
- Add `.gitignore`: `*.xcodeproj`, `research/*` except `research/README.md`, DerivedData.
- Create the docs skeleton:
  - `docs/protocol/README.md`
  - `docs/protocol/SOURCES.md`
  - `docs/protocol/OPEN_QUESTIONS.md`
  - `docs/decisions/0001-clean-room.md` (why we rewrote instead of forking an AGPL client)
- Build a placeholder SwiftUI app with three screens: a host list, an "Add host by IP" form, and a stream view with a fake test-pattern video layer and stats overlay.
- Done when both targets build, `swift test` passes, and the app runs in the iOS simulator and on the Mac.

## M1: Protocol spec (research, no app code)
- Write `docs/protocol/` from permissive or public sources only: public writeups, talks, RFCs, MIT/BSD projects, plus my captures in `research/`. Log every source in `SOURCES.md`.
- Cover these stages: discovery + wake, registration (PIN), session setup, transport (reliability, FEC, congestion feedback), stream crypto, video/audio framing, and input/haptics packets.
- For each stage, mark it as one of: known / partially known / unknown.
- Then give me a capture plan: exactly which Wireshark captures I should take of the official app talking to my PS5 to fill the gaps.

## M2: Discovery + wake (LAN)
- Implement discovery and wake in `RemotePlayKit/Discovery` using Network.framework.
- Handle the iOS local network permission flow properly.
- Write golden-packet unit tests using fixtures from `research/` (or synthetic ones if none exist yet).
- Wire this into the host list, and add manual "Add host by IP" for Tailscale.

## M3: Registration
- PIN-based pairing, with credentials stored in the Keychain and synced across my devices.

## M4: First frame
- Session setup + transport + VideoToolbox decode into AVSampleBufferDisplayLayer.
- Show real stats: rtt, decode ms, drops, bitrate.

## M5: Input + audio
- GameController input with low-latency send.
- Basic rumble.
- Audio playback with a small buffer.

## M6: Device polish
- iPhone Duo:
  - live fold/unfold resize mid-stream
  - fit, fill and zoom modes
  - half-folded layout with on-screen controls
- iPad: Stage Manager.
- Mac: full screen and keyboard/mouse mapping.

## M7: Remote + tuning
- Tailscale mode with an MTU cap and a connection-quality hint (direct vs relayed if detectable).
- Latency tuning pass with before/after numbers from the stats overlay.

## M8: Ship to friends
- Bundle IDs, signing notes, an About screen with the Sony disclaimer, and a TestFlight checklist.

Start with M0 now.
