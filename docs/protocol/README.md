# Protocol spec

This folder is the only place protocol knowledge enters the codebase (CLAUDE.md, clean-room rule).
Every fact cites `SOURCES.md`. Gaps are `TODO(spec):` entries in `OPEN_QUESTIONS.md`, never guesses.

## Status by stage (2026-11-25, after captures S-008 to S-010)

| Stage | Status | What we know | Next step |
|---|---|---|---|
| Discovery + wake | **Known** (PS5), except the wake credential | Text messages on UDP 9302: `SRCH` broadcast, `200 Ok` / `620 Server Standby` replies with host id, type, name and firmware; `WAKEUP` carries a `user-credential` [S-010]. See `discovery.md`. | D6 |
| Registration (PIN) | **Partially known** | PSN sign-in, then a code from the PS5; `POST /sie/ps5/rp/sess/rgst` on TCP 9295 with an opaque body [S-008]. See `session.md`. | R4, K2 |
| Session setup | **Partially known** | HTTP on TCP 9295: `sess/init`, `init2`, `ctrl`; ctrl stays open with `RPCS`-framed messages, 5 s keep-alive [S-008, S-010]. Payloads opaque. | S2, K2 |
| Transport | **Partially known** | UDP 9296 (stream) and 9297 (side channel); type byte + 4-byte tag; handshake-like start [S-010]. | T2–T4 |
| Stream crypto | **Encrypted, scheme unknown** | Registration body, `RP-Data`, ctrl messages and all stream payloads are opaque (entropy ~8 bits/byte) [S-010]. | See Risk |
| Video / audio framing | **Unknown** | Packet types and rates suggest video (0x02) and audio (0x03, 10 ms) [S-010]; contents encrypted. | See Risk |
| Input + haptics | **Unknown** | Nothing. | C6, C7 after crypto |

## What public, permissive sources give us

Very little. Almost every detailed public description of this protocol traces back to GPL/AGPL clients,
which we can't use. The permissive material we found (S-003 to S-005) covers PS4 discovery and wake at a
high level only. So **the owner's captures are our main source**, which is what `CAPTURE_PLAN.md` is for.

## Risk: encryption

Captures show *when* and *how big* things are, and the clear-text parts (most likely discovery and the
start of session setup). If the stream and pairing are encrypted, which is likely, captures alone will not
reveal key exchange, ciphers, or the layout of video, audio and input inside encrypted packets.

Options when we reach that wall (decision for the owner, not now):
1. Find a permissive (MIT/BSD/Apache) or public written description of the crypto. Keep looking during M2–M3.
2. Commission or write a clean-room spec: one person reads whatever is needed and writes a prose spec with
   no code; a different person (or session) implements from the prose only. Legally the standard approach.
3. Narrow scope to what captures can support (discovery, wake, a status dashboard) until 1 or 2 lands.

M2 (discovery + wake) does not depend on this. M3 onward probably does.

## Files

- `discovery.md`, `session.md`: what the captures show, stage by stage.
- `CAPTURE_PLAN.md`: exactly what to capture with Wireshark, and how.
- `OPEN_QUESTIONS.md`: every gap, tagged with the capture that should answer it.
- `SOURCES.md`: everything used, plus what was rejected and why.
