# Sources

Every constant, key, port or magic value in code cites an ID from this table.
Only permissive or public sources and the owner's own captures. Never GPL/AGPL client code.

| ID | Source | Licence / type | Used for |
|---|---|---|---|
| S-001 | RFC 6598 (100.64.0.0/10 shared address space) and Tailscale's public docs on its IP range and MagicDNS `.ts.net` names | IETF RFC; public docs | `HostAddress.isLikelyTailscale` |
| S-002 | RFC 5737 (192.0.2.0/24 TEST-NET-1 documentation range) | IETF RFC | M0 fake-session failure hook in `StreamSession` |
| S-003 | Sony, "How to troubleshoot Remote Play connection issues": https://www.playstation.com/en-us/support/games/ps4-remote-play-connection-troubleshooting/ (read 2026-11-24) | Vendor support page | UDP 8572 mention, 5 / 15 Mb/s guidance, NAT type 3 warning, "keep connected in rest mode" |
| S-004 | psdevwiki, "PlayStation 4 Discovery and Wake-up Utility": https://psdevwiki.com/ps4/PlayStation_4_Discovery_and_Wake-up_Utility (read 2026-11-24) | Public wiki, licence not stated; facts only, no code copied | PS4 wake needs standby + remote wake enabled; a "user-credential" value is involved; UDP 987 on PS4 |
| S-005 | dhleong/ps4-waker README: https://github.com/dhleong/ps4-waker (read 2026-11-24) | MIT (per repo) | PS4 registration via the console's "add device" PIN; credentials stored after a TCP handshake; UDP 987 on PS4 |
| S-006 | Apple TN3179 "Understanding local network privacy" and `dns_sd.h` (`kDNSServiceErr_PolicyDenied` = -65570) | Apple developer docs / SDK header | `LocalNetworkProbe` |
| S-007 | ITU-T Rec. H.264 (Annex B byte stream format, Table 7-1 NAL unit types) and Apple's VideoToolbox / CoreMedia docs (`CMVideoFormatDescriptionCreateFromH264ParameterSets`, AVCC 4-byte lengths) | Public standard; Apple developer docs | `NALUnits.swift`, `H264Decoder`, `TestPatternEncoder` |
| S-008 | Owner capture C0, 2026-11-25 06:09–06:25 UTC (`research/2026-11-25_c0_first_search.*`): official Mac app's first search, PIN pairing, ~3 min session, disconnect | Owner's own data | `discovery.md` (pairing-time probe), `session.md` |
| S-009 | Owner capture C1, 2026-11-25 06:29 UTC (`research/2026-11-25_c1_discovery_on.*`): app relaunch with the PS5 on | Owner's own data | `discovery.md` (no search until Connect) |
| S-010 | Owner capture C2+C3, 2026-11-25 06:30–06:33 UTC (`research/2026-11-25_c3_wake_and_session.*`): search in rest mode, wake, 60 s session, disconnect | Owner's own data | `discovery.md`, `session.md`, `DiscoveryMessage` (port 9302, message texts), `LANDiscovery` |
| S-011 | Clean-room spec draft 1, 2026-11-25, by the separate spec-writer session (ADR 0003): kept private, incl. `live-test-answers.md` (2026-11-25: launch spec mtu 1454 / rtt 1, InvalidSessionId fallback, 0x0041 no reply) | Prose written for this project | Pairing, wake credential, session, RP crypt, stream crypt, transport, media, input |
| S-013 | Clean-room spec `psn-login.md` (draft 1, 2026-11-25), kept private | Prose written for this project (ADR 0003) | `PSNAccountID` (8-byte little-endian base64 account ID form) |
| S-014 | bitcoin-core/secp256k1 v0.8.0, commit 6e2c8bc4, https://github.com/bitcoin-core/secp256k1 (vendored, ADR 0004) and SEC 2 v2 (secp256k1 domain parameters) | MIT; public standard | `CSecp256k1`, `Secp256k1` in `StreamCrypt.swift`; generator X in the ECDH known-answer test |
| S-015 | NIST SP 800-38D (GCM/GMAC), sections 6.3-7.1 | US Government work | `GMAC` in `StreamCrypt.swift` (16-byte IV → J0 via GHASH) |
| S-016 | ITU-T Rec. H.265 (Table 7-1 NAL unit types: VPS 32, SPS 33, PPS 34, AUD 35) and Apple CoreMedia docs (`CMVideoFormatDescriptionCreateFromHEVCParameterSets`) | Public standard; Apple developer docs | `HEVCNALType`, HEVC path in `H264Decoder`; `HEVCNALType.isMain10` (7.3.2.2, 7.3.3 profile_tier_level, A.3.3 Main 10 = profile_idc 2); VUI colour description (Annex E, Tables E.3/E.4: BT.2020 primaries 9, PQ transfer 16) read via the CoreMedia format description in `H264Decoder.isPQ` |
| S-017 | ITU-R BT.601-7, BT.709-6 and BT.2020-2 (luma coefficients Kr/Kb 0.299/0.114, 0.2126/0.0722 and 0.2627/0.0593; 8-bit video range Y 16-235, Cb/Cr 16-240) | ITU recommendations, public | `RenderMath.YUVConversion` and the shader in `VideoShaders` (ADR 0005). |
| S-018 | Apple developer documentation: CADisplayLink/`preferredFrameRateRange`, `CADisableMinimumFrameDurationOnPhone`, MetalFX `MTLFXSpatialScaler`, `CVMetalTextureCache`; EDR: `CAMetalLayer.wantsExtendedDynamicRangeContent`, `CGColorSpace.itur_2100_PQ`, `UIScreen.potentialEDRHeadroom`, `NSScreen.maximumPotentialExtendedDynamicRangeColorComponentValue`; `kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange` | Apple docs | Metal renderer, 120 Hz pacing and upscaling (ADR 0005). |
| S-019 | Clean-room spec `next-phase-answers.md` (kept private) (2026-12-06) and the matching `session.md` update | Prose written for this project (ADR 0003) | Dynamic bitrate via congestion-report loss and CONNECTIONQUALITY field 1 (1.1-1.2); HDR request (RP-StreamingType 3, `dynamicRange` "HDR", 2.1); adaptive trigger data type 11 and the 0x05 clear (3); mic ctrl 0x0030/0x0036, Opus 40-byte CBR frames and the type 3 mic packet layout incl. 0x00022821 (4); keyboard ctrl 0x000D/0x0020/0x0021/0x0022/0x0023/0x0025 and their payloads (5) |
| S-020 | Clean-room spec `followups-2.md` (kept private) (2026-12-06) | Prose written for this project (ADR 0003) | Trigger effect decoding in `TriggerEffect.mode`: zone types 0x21 feedback, 0x25 weapon, 0x26 vibration (10-bit position mask in P0..P1, 3-bit value-1 per position in P2..P5, frequency at P8), 0x05 off, older 0x01 best effort (T-AT1); mic mute polarity 01 = muted (M-MIC1); CONNECTIONQUALITY bitrate probably kbps (B2); HDR read from the parameter sets (H1); zeros in unknown keyboard fields (K1) |
| S-021 | Permissive sources cited by S-020 for the DualSense trigger block, recorded here; PSSTream was built from S-020's prose only, not from these: Dagor Engine commit 9639942d `prog/engine/drv/hid_dspad_pc/dsPadProtocol.cpp` (https://github.com/GaijinEntertainment/DagorEngine); SDL 2.30 `test/testgamecontroller.c` (https://github.com/libsdl-org/SDL); pydualsense commit 01445f5e `pydualsense/enums.py` (https://github.com/flok/pydualsense); Apple `GCDualSenseAdaptiveTrigger` docs and SDK header | BSD-3-Clause; zlib; MIT; Apple docs | Trigger effect types and layout (via S-020); `ControllerManager` mapping onto `setModeFeedback(resistiveStrengths:)`, `setModeWeaponWithStartPosition(_:endPosition:resistiveStrength:)`, `setModeVibration(amplitudes:frequency:)`, `setModeOff()` (names checked against the iOS 26 SDK header) |
| S-022 | IETF RFC 6716 (Opus), section 2: sample rates 8-48 kHz, frames up to 120 ms | IETF RFC | `AudioHeader` sanity limits (channels 1-8, 8,000-48,000 Hz, 1-5,760 samples per frame) |
| C-xxx | Owner's captures in `research/` (git-ignored). Each capture gets an ID when it is analysed. | Owner's own data | See `CAPTURE_PLAN.md` |

## Looked at and rejected

| Source | Why not used |
|---|---|
| orbitplay.dev guides | The project is AGPL-3.0 / GPL-3.0 and its port list is attributed to chiaki-ng docs. |
| pyps4-2ndscreen docs | Licence could not be confirmed; page is an API stub anyway. |
| pyremoteplay, chiaki, chiaki-ng, chiaki4deck | GPL/AGPL Remote Play clients. Never read (CLAUDE.md). |
