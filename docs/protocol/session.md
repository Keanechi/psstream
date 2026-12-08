# Registration and session (PS5)

From the owner's captures, 2026-11-25 (S-008 first pairing and session, S-010 wake and session).
Only clear-text structure is described. Bodies and many header values are encrypted or authenticated, and
their contents are unknown (see README "Risk: encryption"). Header values are not reproduced.

## Registration (pairing)

- The official app needed a PSN sign-in first, then a code shown on the PS5 [S-008, owner's notes].
  Owner's recollection of the menu path: Settings › System › Remote Play › Pair Device (unconfirmed).
- `POST /sie/ps5/rp/sess/rgst` over HTTP on TCP **9295**, `Connection: close` [S-008].
  - Request headers: `HOST`, `User-Agent`, `Content-Length` (587), `RP-Version: 1.0`, `RP-SupportCmd`, `RP-Hmac`.
  - Body: 587 bytes, opaque.
  - Response: `200`, headers `RP-SupportGcm: 1`, `RP-Feature: 3`, body 195 bytes, opaque.

## Session start

All HTTP/1.1 over TCP 9295 [S-008, S-010].

| Step | Request | Notable headers (names only) | Response headers |
|---|---|---|---|
| 1 | `GET /sie/ps5/rp/sess/init` | `RP-Registkey`, `Rp-Version`, `RP-SupportCmd`, `RP-Pubkey`, `RP-Hmac`, `RP-Feature` | `RP-Nonce`, `RP-Version`, `RP-SupportCmd`, `RP-Feature`, `RP-Pubkey`, `RP-Hmac`, `RP-DevACha`, `RP-DevAChaTag` |
| 2 | `GET /sie/ps5/rp/sess/init2` (first session after pairing only; absent in S-010) | `RP-Data`, `RP-Tag` | `RP-Version`, `RP-SupportCmd` |
| 3 | `GET /sie/ps5/rp/sess/ctrl`, `Connection: keep-alive` | `RP-Data`, `RP-Tag` | `RP-Data`, `RP-Tag` |

`RP-Pubkey` values are base64 and start with `BA`, i.e. a leading `0x04` byte, which is the usual prefix of an
uncompressed elliptic-curve public key. Curve and use are unknown (K2).

## Control channel

The `ctrl` connection stays open for the whole session [S-010].

- Every message starts with ASCII `RPCS`, then a 4-byte big-endian length, then an opaque payload.
- Keep-alive: the console sends a 40-byte message every 5.00 s; the client answers within about 1 ms with 40 bytes.
- The client sends occasional 44-byte messages during the session (meaning unknown).
- Teardown: on Disconnect the client sent a 64-byte message; the UDP stream stopped 2 s later.

## Stream transport

UDP to console ports **9296** (stream) and **9297** (small side channel, 53 packets in a session) [S-008, S-010].

- Each packet starts with a type byte, then a 4-byte tag. Type `0x00` packets carry chunks whose sequence at
  the start of each port (types 1, 2, 10, 11, then 3 and 0) looks like an association handshake
  (init, init-ack, cookie-echo, cookie-ack) followed by acknowledgements and data. Interpretation unconfirmed.
- Console → client, by first byte, at the PS5 home screen (S-010, ~75 s):

| First byte | Rate | Typical size (UDP payload) | Likely content |
|---|---|---|---|
| `0x02` | ~115/s | mostly 1424, some smaller | video |
| `0x03` | ~100/s | 268, constant | audio (10 ms frames) |
| `0x12` | ~22/s | varies | unknown |
| `0x00` | ~10/s | 17–65 | handshake / acks |

- Client → console: mostly 23–86-byte packets (acks and, presumably, input).
- Payloads of `0x02`, `0x03` and `0x12` packets measure 7.99–8.0 bits/byte of entropy and contain no H.264
  start codes, so they are encrypted (K1).
- Volume: about 10 MB for 75 s of a still home screen [S-010]; about 29 MB for 78 s in S-008.
