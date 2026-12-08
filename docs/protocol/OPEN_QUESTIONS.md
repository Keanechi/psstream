# Open questions

`TODO(spec):` entries. Each names the capture (see `CAPTURE_PLAN.md`) or info that should answer it.

## Discovery + wake
- ANSWERED: D1. UDP 9302, text `SRCH` request and HTTP-like response. `discovery.md` [S-010]
- ANSWERED: D2. Status line `200 Ok` (awake) vs `620 Server Standby` (rest). [S-010]
- ANSWERED: D3. `host-id`, `host-name`, `host-type`, `system-version`; `host-request-port:997` (meaning open, session used TCP 9295). [S-010]
- ANSWERED (format): D4. `WAKEUP * HTTP/1.1` to UDP 9302 with a `user-credential` field. Source of the credential split out as D6. [S-010]
- ANSWERED: D5. Broadcast from every interface, about once a second, and only after the user presses Connect. [S-009, S-010]
- ANSWERED: D6. The credential is the registration key (`PS5-RegistKey`) read as hex. [S-011 pairing.md 5]
- TODO(spec): D6b. Signed or unsigned decimal? S-011 says decimal of the hex value; the official app's WAKEUP (S-010) carried a negative 10-digit number, so it prints it as a signed 32-bit value. PSSTream sends the signed form. Confirm on a console whose regist key is above 0x7FFFFFFF.
- TODO(spec): D8. WAKEUP `model:` field: S-011 says `model:w` (reference client), capture S-010 shows `model:m` (official Mac app). PSSTream sends `m`. Unknown whether the console checks it.
- TODO(spec): R6. The official app's `rgst` request also sends `RP-SupportCmd` and `RP-Hmac` headers (S-008); the reference client in S-011 sends neither. PSSTream follows S-011. If the console rejects it, add those headers (their values are not specified).
- PARTIAL: D7. `SRC3`/`RES3` on UDP 9295 finds the registration responder [S-011 pairing.md 2]. Meaning of `host-request-port:997` still open. [S-008, S-010]

## Registration
- ANSWERED: R1. Both: PSN sign-in in the app, then a code shown on the PS5. [S-008]
- ANSWERED: R2. `POST /sie/ps5/rp/sess/rgst`, HTTP on TCP 9295, opaque 587-byte body. `session.md` [S-008]
- ANSWERED: R3. Decrypted reply holds PS5-RegistKey, RP-Key, PS5-Mac, PS5-Nickname; stored in the Keychain. Live pairing works (2026-11-25). [S-011 pairing.md 4]
- TODO(spec): R5. Exact PS5 menu path that shows the pairing code. S-011 says Settings › System › Remote Play › Link Device; owner recalls "Pair Device". The Pair sheet mentions both until confirmed.
- ANSWERED: R4. PIN XORs into bytes 12..15 of the REG table key (big-endian). [S-011 pairing.md 3.3]

## Session setup
- ANSWERED: S1. HTTP on TCP 9295: `sess/init`, `init2` (first time), `ctrl`. `session.md` [S-008, S-010]
- ANSWERED: S2. RP-StreamingType in ctrl plus resolution/fps/bitrate/codec in the encrypted launch spec inside BIG. [S-011 session.md 3.1, transport.md 6.4]
- ANSWERED: S3. 40-byte `RPCS` message each way every 5 s on the ctrl connection; 64-byte client message on disconnect. Contents opaque. [S-010]

## Transport
- ANSWERED: T1. UDP 9296 (stream) and 9297 (side channel); largest payload 1424 bytes; size table in `session.md`. [S-010]
- ANSWERED: T2. SCTP-like Takion: tags, cookie, TSNs, cumulative DATA_ACK, client resends 200 ms × 25. [S-011 transport.md 4-5]
- ANSWERED: T3. Video: Cauchy Reed-Solomon over GF(2^8) per frame; audio: redundant copies. Implemented and tested. [S-011 media.md 3-4]
- ANSWERED: T4. Congestion report (type 5) every 200 ms. [S-011 transport.md 8]

## Stream crypto
- ANSWERED: K1. Yes: registration body, `RP-Data`, ctrl messages and all stream payloads are opaque from the first message after discovery. [S-008, S-010]
- ANSWERED: K2. secp256k1 ECDH, HMAC-SHA256 key derivation, AES keystream with little-endian counter, 4-byte GMAC. All vectors pass, live MACs verify. [S-011 crypto.md 2-4]

## Media
- ANSWERED: M1. Units with a 2-byte padding count, Annex B frames, codec header from STREAMINFO. Live H.264 decodes. [S-011 media.md 2-3]
- ANSWERED: M2. Opus, 2 ch, 48 kHz, 480 samples (from STREAMINFO, confirmed live). [S-011 media.md 4]

## Input + haptics
- ANSWERED: I1. State packets on change and every 200 ms; one history packet per event. [S-011 input.md 2-3]
- ANSWERED: I2. Button codes, sticks big-endian signed 16, triggers 0..255 events. [S-011 input.md 2-3]
- ANSWERED (partly): I3. Rumble (data type 7) and pad info (type 9) implemented; adaptive triggers (type 11) decoded and applied (S-019 3, S-020 T-AT1); DualSense haptics audio still open.
- ANSWERED: T-AT1. DualSense zone trigger blocks: 0x21 feedback, 0x25 weapon, 0x26 vibration, 0x05 off, decoded in `TriggerEffect.mode` and mapped to `GCDualSenseAdaptiveTrigger` per-position modes; older 0x01 best effort; anything else stays off and is logged once per type (S-020 T-AT1). Still open: the vibration frequency scale (P8/255 is a guess) and whether games send the older 0x02/0x06 types. Needs a live game with trigger effects.

## Session and stream (from S-011 vs captures)
- OPEN (not blocking): S4. The official app uses an `RPCS`-framed, GCM ctrl variant (S-008, S-010); S-011's ctrl works on current firmware, so PSSTream keeps it.
- TODO(spec): S5. `/sie/ps5/rp/sess/init2` appears in S-008 (first session after pairing) but not in S-011's reference client.
- TODO(spec): T5. Launch spec `network.mtu`: never 0; 1454 / rtt 1 without the probe (S-011 live-test-answers.md 0). VPN mode sends 1234 (46 below Tailscale's 1280, like 1454 vs 1500); confirm the console then keeps UDP payloads under 1280.
- ANSWERED: S6. `InvalidSessionId` is normal on current firmware; the fallback ID works (S-011 live-test-answers.md a).
- ANSWERED: S7. The crash was launch spec `network.mtu`/`rtt` = 0; with 1454/1 the stream runs (live 2026-11-25, 35 s at 60 fps, 0 lost frames).

- TODO(spec): T6. Resolutions above 1920×1080 and frame rates above 60 (S-011 transport.md 6.4 calls them uncertain). PSSTream offers only 720p/1080p at 30/60 until a capture confirms more. Also whether non-16:9 sizes (e.g. the Duo's ~1.4:1 inner screen) are accepted.
- TODO(spec): M3. HEVC codec header layout in STREAMINFO (S-011 media.md 5: "presumably VPS, SPS and PPS"). PSSTream feeds it as Annex B; confirm with a live HEVC session.
- ANSWERED: B1. No mid-session bitrate or resolution request exists; the console adapts its bitrate itself from the 200 ms congestion reports, and changing either means a new session (S-019 1.1, 1.3). PSSTream reports real loss when Dynamic bitrate is on (zero when off) and keeps the one-tap "Lower quality" reconnect.
- TODO(spec): B2. CONNECTIONQUALITY field 1 (console target bitrate): probably kbps (S-019 1.2, S-020 B2), no source confirms it. Stats show the raw value as "kbps?". Live check: start a session at 10000 kbps on a clean LAN and read Target: near 10000 means kbps, near 10,000,000 means bit/s. RTT (field 5) is probably ms, also unconfirmed. Also whether the console raises its bitrate again once loss falls.
- PARTIAL: H1. HDR (S-019 2, S-020 H1). No protocol message reports the dynamic range; the SPS VUI does. PSSTream decides per parameter-set change: 10-bit with PQ transfer and BT.2020 primaries in the VUI → HDR (EDR layer), anything else (incl. Main 10 with BT.709) → SDR. Still open: whether an SDR game arrives already mapped into PQ (likely) and whether the console sends HDR10 SEI (types 39/40, payload 137/144). Capture: dump an HDR session's codec header bytes.
- ANSWERED: M-MIC1. Mic mute polarity, ctrl 0x0036 byte 2: `01` = muted, `00` = live (S-020 M-MIC1), as `Microphone.mutedByte` already had it.
- TODO(spec): M-MIC2. The meaning of 10273 in the mic unit info word, and whether stereo is ever accepted (PSSTream sends mono, matching the header). Mic packets use the PS5 layout only (byte 19); a PS4 session would need it dropped. CONNECTIONQUALITY field 4 ("disable upstream audio") is not honoured yet (optional per S-019 4.4).
- ANSWERED: K1. Client-sent unknown keyboard fields are zeros (0x0023 offsets 8..31) and the console accepts that; 0x000D is sent as given; unknown console fields are ignored (S-020 K1). PSSTream already did this.
- TODO(spec): K2. What the 28 unknown bytes in 0x0021 mean (likely keyboard kind, max length, flags) and offsets 4, 12, 16..32 of 0x0024. Capture: open the console keyboard from a password field, a numeric PIN, search and a length-limited field, and diff the decrypted 0x0021 payloads. Until then PSSTream uses a plain text field. Whether 0x0024 is only an echo of our 0x0023 or also the console's own edits: PSSTream mirrors it unless the text is one it sent recently.
- TODO(spec): B3. "Packets lost" in the congestion report counts video units (transport.md 8). For a frame that never arrived at all, its unit count is unknown; PSSTream estimates it with the previous frame's unit count.
