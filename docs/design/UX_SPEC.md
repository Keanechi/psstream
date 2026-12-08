# PSSTream UX spec

This is the source of truth for how PSSTream looks, moves and behaves. Code must match it. If the code and this doc disagree, either fix the code or change this doc in the same PR.

Interactive design canvas: https://claude.ai/artifact/6M3DeC75NqM6tYaBnf74F3 (private to the owner). It is the flow reference for every screen below. Press Play on an artboard to click through the flow.

Liquid Glass redesign (Dec 2026): https://claude.ai/artifact/VGR1bPU88VX4AWTsV8Dh2o (private to the owner). It is the visual reference for colour, glass and the iPhone hero-first home. Where it differs from the older canvas, it wins.

## 1. Product principles

1. **One tap to play.** The common path is: open app, tap your console, play. Waking, connecting and starting the stream happen behind that one tap.
2. **The game owns the screen.** During a stream nothing is drawn over the video unless the player asks for it or something is wrong.
3. **Say what happened and what to do next.** Every error names the cause in plain words and offers one action.
4. **Never trap the player.** Cancel is always reachable while connecting. The stream menu is always one gesture away.
5. **Quiet brand.** "Psst" is a whisper: calm surfaces, one accent colour, no noise. Nothing that looks like Sony.

## 2. Information architecture

```
Consoles (home)
├── Console card ─ tap ─▶ Connect flow ─▶ Stream
│                └ long press / ⋯ ─▶ Console actions (Rename, Wake, Forget)
├── + Add console ─▶ Add by address sheet
├── Pair sheet (shown when an unpaired console is tapped)
└── Settings (toolbar button)
    ├── Stream: Quality, Frame rate, Codec, Scaling
    ├── Controls: Touch controls, Haptics, Menu shortcut
    ├── Network: VPN mode default
    └── About (with the Sony disclaimer)
```

- iPhone: single `NavigationStack`. Settings is a sheet.
- iPad and Mac: same stack, wider grid. Settings is a sheet on iPad and the standard Settings window (`Settings` scene, ⌘,) on Mac.
- No tab bar. There are only two places (Consoles, Settings), so a tab bar would cost screen space for nothing.

## 3. Screens

### 3.1 First launch

One screen, shown once.

- Title: "Play from anywhere in your home." Body: one sentence on what the app does, and "Works with PS5 and PS4 consoles."
- Primary button: **Find my console**. Tapping it is what triggers the iOS Local Network permission prompt. We never show the system prompt cold.
- Secondary link: "Add by address instead" (opens Add by address, skips the prompt for Tailscale-only users).
- If permission is denied later, the Consoles screen shows an inline banner: "PSSTream can't see your network. Turn on Local Network in Settings." with an **Open Settings** button.

### 3.2 Consoles (home)

Layout depends on width (decided Dec 2026: "hero-first on iPhone, grid on iPad/Mac"):

- **iPhone (compact width): hero-first.**
  - Inline title "Consoles". **+** (add), **Search again** and the gear sit in the system glass bottom bar, at thumb reach.
  - The last-played console fills the top: "LAST PLAYED · PS5", the console name in large bold type, its status pill, then a glass **Play** button (accent tint) and a round glass **⋯** button with the console actions. A soft glow in the chosen glow colour (Settings > Appearance, default Dusk) drifts behind it.
  - The Play label follows the tap action: "Play", "Wake and play" or "Pair".
  - Other consoles are a solid grouped list under "Other consoles" (or "Consoles" when there's no hero). Each row: name, model line, status pill.
- **Wide (width ≥ 720 pt: open Duo, iPad, Mac): split.** Changed Dec 2026 from a grid, because the grid left the open Duo looking empty and different from the phone.
  - Left: the same hero as iPhone (big name, status, glass Play, ⋯), vertically centred, with glass chips for quality, frame rate and codec under it.
  - Right: "Consoles", the full solid list (about 40% of the width, max 400 pt). The hero's console is highlighted in it.
  - Toolbar: **+** and the gear at the top trailing edge. Inline title.
- **Every layout** has the drifting glow behind it, so phone, Duo, iPad and Mac look like one app.
- While the first scan runs and nothing is found yet, show a skeleton of the screen (hero and rows, or hero and grid) with a soft shimmer instead of a blank page. Still with Reduce Motion.
- A small footnote under the grid while scanning: "Looking for consoles on this network…" with a spinner. It stops after 10 s and becomes "Don't see yours? Add by address."

Console card contents:
- Console name (user-editable, defaults to the name it broadcasts).
- Model line: "PS5" or "PS4" in secondary text (compatibility wording is allowed in body text).
- Status pill, one of:

| State | Pill | Dot colour | Tap does |
|---|---|---|---|
| Ready | "Ready" | `good` (green) | Connect flow |
| Resting | "Resting" | amber | Wake, then connect flow (one tap) |
| Not paired | "Pair" | none, outlined | Pair sheet |
| Unreachable | "Offline" | grey | Shows why + retry ("We last saw it 2 h ago") |
| Remote (manual address) | "Remote" + VPN glyph | blue-grey | Connect flow |

- Card press: scale 0.97 on touch-down (see Motion). Long press or the ⋯ button opens: Rename, Wake only, Edit address (manual only), Forget.
- Forget is destructive: it removes the pairing key. It uses a confirmation dialog. Nothing else on this screen asks for confirmation.

Empty state (no consoles found, scan finished): the app mark in grey, "No consoles yet", body "Make sure your console is on and on the same Wi-Fi.", buttons **Search again** and **Add by address**.

### 3.3 Add by address (sheet)

- Medium detent sheet on iPhone, form sheet on iPad, sheet on Mac.
- Fields: **Address** (IP or hostname, keyboard `.URL`, no autocorrect), **Name** (optional).
- Inline validation as you type, not on submit. Invalid shows a one-line hint under the field ("That doesn't look like an address. Try 192.168.1.20.").
- If the address is in the Tailscale range (100.64.0.0/10) or ends with `.ts.net`, a note appears: "Looks like Tailscale. VPN mode is on for this console." with the VPN mode toggle visible and on. Otherwise the toggle is hidden under "Advanced".
- Primary button **Add** is disabled until the address is valid. After Add, the sheet closes and the new card animates into the grid; we immediately probe it and set its status.

### 3.4 Pair (sheet)

Shown when tapping a Not paired console.

- Title: "Pair with <name>".
- Steps, numbered, short: 1. On your console, open Settings > System > Remote Play. 2. Choose Pair Device. 3. Enter the 8-digit code below.
- Code entry: 8 single-digit boxes in two groups of 4, numeric keypad, paste supported, auto-advance. When the 8th digit is entered we submit automatically (no button press).
- States: entering → pairing (boxes dim, spinner in the title) → success (checkmark, success haptic, sheet closes and goes straight into the connect flow) or error (boxes shake 2× horizontally, error haptic, message under the boxes, digits cleared, focus back to first box).
- Errors: "That code didn't work. Codes expire after 5 minutes, so get a fresh one." / "Couldn't reach the console. Check it's on."
- Credentials are stored in the Keychain with iCloud sync, so pairing once covers all your devices. The sheet says so in a footnote.

### 3.5 Connect flow

A full-screen dark view (it becomes the stream view, so there is no jump to black later).

- Background: the drifting glow under a dark gradient scrim.
- Top: "CONNECTING TO", the console name in large bold type, and its model.
- Centre: a glass disc with a sweeping arc and "2/3" plus the current step's name. Below it, the step list: **Waking** (only if resting) → **Connecting** → **Starting stream**. Finished steps get a green check, the current step pulses.
- Above Cancel: glass chips with what we asked for (quality, frame rate, codec).
- **Cancel** is always visible at the bottom, as a glass capsule.
- Typical timings: wake up to 20 s, connect under 2 s. Timeouts: waking 20 s, connecting 5 s, starting stream 10 s. If any step passes its timeout we show the error state in place: icon, one-line cause, one action (**Try again** or **Edit address**), and **Back**.
- When the first video frame decodes, the progress fades out and the video fades in (crossfade 250 ms).
- Reduce Motion: the arc and the glow hold still.
- Later: show the console's last frame, blurred, behind the disc (needs the video pipeline to save a thumbnail at session end).

### 3.6 Stream

Default: edge-to-edge video, status bar and home indicator hidden (`persistentSystemOverlays(.hidden)`), idle timer disabled.

**Opening the stream menu** (any of these):
- Touch: two-finger tap anywhere, or tap the small grabber pill at the top centre. The pill shows for 3 s at stream start, then fades to 0 opacity but stays tappable.
- Controller: hold **Options + Create** together for 0.6 s (configurable in Settings). A ring fills around the menu icon while holding so the player knows it's working.
- Keyboard (iPad/Mac): Esc on iPad. On Mac, ⌃⌘M (Esc is passed to the game on Mac).
- The menu opens as a translucent panel: top sheet on iPhone portrait, a panel pinned to the top-trailing corner on landscape, iPad and Mac.
- On Mac the window title and toolbar are removed while streaming, so only the traffic lights sit over the video. The game keeps running behind it (no pause, there is no pause in remote play).

**Stream menu contents:**
1. Header: console name and a **connection quality badge** (Good / Okay / Poor with dot colour) and the current resolution + fps ("1080p · 60").
2. **Scaling**: segmented Fit / Fill / Zoom. Fit shows the whole picture (letterboxed), Fill stretches to the window edges, Zoom crops to fill while keeping the aspect ratio.
3. **Stats overlay**: toggle.
4. **Touch controls**: toggle (only when touch is available).
5. **Microphone**: toggle (later milestone, hidden until supported).
6. **End session**: red text button at the bottom. One tap ends it. It is reversible (just reconnect), so no confirmation dialog.

Closing the menu: tap outside, swipe it back the way it came, the same controller chord, or Esc.

**Stats overlay** (off by default, toggled in the menu, and the choice is remembered for next time):
- Top leading corner, inside the safe area, 12pt from the edges. Compact translucent material chip, monospaced digits.
- Four rows, fixed order: `RTT 6 ms`, `Decode 3.1 ms`, `Dropped 0`, `Bitrate 24.8 Mb/s`.
- A value turns amber or red when it crosses a threshold: RTT over 40 / 80 ms, decode over 8 / 16 ms, dropped frames in the last 2 s at 1+ / 6+.
- The quality badge in the menu is the worst of the three: any red is Poor, any amber is Okay, otherwise Good.
- Updates at 2 Hz. No animation on number change (it changes too often).

**Connection problems during a stream:**
- Quality drops to Poor for more than 3 s: a small toast slides in from the top: "Connection is weak" with a **Lower quality** action. Auto-dismiss after 4 s. Swipe up to dismiss.
- Connection lost: keep the last frame on screen, dimmed to 40%, with "Reconnecting…" and a spinner. Retry silently for 10 s. If it comes back, fade the dim out. If not, show the error state with **Reconnect** and **Back to consoles**.

**Controller events:**
- Controller connects mid-stream: toast "Controller connected" with its name, 2 s. If touch controls were showing, they hide.
- Controller disconnects: toast "Controller disconnected". If on touch devices, offer **Show touch controls**.

### 3.7 Touch controls

- Only shown when no controller is connected and the player turns them on (we ask once at first stream with no controller).
- Translucent glyphs (we do not draw PlayStation face-button shapes; buttons are labelled **A B X Y**-style neutral positions shown as filled circles with small direction marks, and the mapping is positional: top/right/bottom/left).
- Layout: left stick + d-pad bottom-left, face buttons bottom-right, shoulders at top corners, Options/Create small at the top centre.
- Sticks are floating: they appear where your thumb lands inside the left/right halves.
- Press feedback: highlight on touch-down, light haptic.

### 3.8 Settings

Grouped list.

- **Stream**
  - Quality: Auto (default), 720p, 1080p, 1440p, 4K (4K/1440p only on iPad/Mac and only when the console supports it). Auto picks the screen's native class.
  - Frame rate: 60 (default), 30.
  - Codec: Automatic (prefers HEVC), H.264.
  - Default scaling: Fit (default), Fill, Zoom.
- **Controls**
  - Touch controls: Ask, Always, Never.
  - Haptics and rumble: on/off.
  - Menu shortcut: Options + Create (default), Hold touchpad.
- **Network**
  - VPN mode for new remote consoles: on (default).
  - Footnote: "VPN mode keeps packets small so they fit through Tailscale and other VPNs."
- **Appearance**
  - Background glow: swatches for Dusk (default, muted violet), Purple, Ocean, Jade, Ember and Off. It colours the drifting glow behind the home hero and first launch. Stored on the device (`appearance.glowColor`), not synced with stream settings.
- **About**: version, build, acknowledgements, and the line "Not affiliated with or endorsed by Sony Interactive Entertainment."

## 4. Device layouts

| Device / state | Consoles | Stream |
|---|---|---|
| iPhone portrait | Hero-first header + console list | Video letterboxed, menu as top sheet |
| iPhone landscape | Hero-first, or split when 720 pt or wider | Full screen, menu as trailing panel |
| iPhone Duo unfolded (~1.4:1) | Split: hero left, console list right | Full inner screen; stream requested at inner-screen resolution |
| iPhone Duo cover screen | Hero-first header + console list | Same as iPhone portrait |
| iPhone Duo half-folded | Normal | Video on top half, touch controls on bottom half (or a mini stats + menu row if a controller is connected) |
| iPad full / Stage Manager / Split View | Split when 720 pt or wider, hero-first below that | Video fits the window; menu as trailing panel |
| Mac | Window, min 640×400 | Window or full screen (⌃⌘F); menu as trailing panel |

Fold and unfold, Stage Manager resizes and Mac window resizes change only the display layer size and scaling. They never restart the session. A resize must not flash black.

## 5. Visual system

### 5.1 Colour

"Graphite and frost" (v2, Dec 2026, after the owner found saturated purple cheap). The stream and connect screens are always dark. Everything else follows the system appearance.

| Token | Dark | Light | Use |
|---|---|---|---|
| `bg` | `#0A0A0C` | `#F5F5F7` | App background |
| `surface` | `#141417` | `#FFFFFF` | Cards, console list |
| `surfaceRaised` | `#1C1C20` | `#FFFFFF` + shadow | Hero card, reduced-transparency fallback for glass |
| `textPrimary` | `#F5F5F7` | `#111114` | Titles, values |
| `textSecondary` | `#8E8E96` | `#5E5E66` | Model line, footnotes |
| `accent` | `#F5F5F7` (frost) | `#111114` (ink) | Prominent glass buttons (Play), links |
| `onAccent` | `#0A0A0C` | `#FFFFFF` | Text on accent |
| `good` | `#9FDDBC` | `#1E8E50` | Ready, Good quality, switches, finished steps |
| `warning` | `#E3BE7E` | `#A86F12` | Resting, Okay quality |
| `danger` | `#F08A8A` | `#D64545` | Errors, End session, Poor quality |
| `remote` | `#A9B6CF` | `#4D6185` | Remote pill |
| `hairline` | `white 6%` | `black 6%` | Card borders |

- The brand is monochrome. Colour comes from the background glow (Settings › Appearance, default **Dusk**, a muted violet) and from status.
- Status colours are pastel and never the accent, so nothing shouts.
- Mint and saturated purple are retired.

### 5.2 Type

System font (SF Pro / SF Mono) with Dynamic Type. No custom fonts.

| Style | SwiftUI | Weight | Notes |
|---|---|---|---|
| Screen title | `.largeTitle` | bold | system tracking |
| Hero console name | `.title2` | semibold | |
| Card console name | `.headline` | semibold | 1 line, truncates tail |
| Card model / footnotes | `.subheadline` / `.footnote` | regular | `textSecondary` |
| Status pill | `.caption` | semibold | slight positive tracking (+0.2) |
| Stats overlay | `.caption` monospaced digits | medium | `.monospacedDigit()` |
| PIN digits | `.title` monospaced | semibold | |

### 5.3 Shape and spacing

- 4 pt grid. Screen margins 20 pt (iPhone), 24 pt (iPad/Mac).
- Corner radius: cards 22, hero card 28, glass panels (stream menu) 30, stats chip 14. Buttons and pills are capsules. Use `.continuous` corners.
- Card: `surface` + 1 pt `hairline` stroke. Hero card: `surfaceRaised`.
- Minimum touch target 44×44 pt.

### 5.4 Liquid Glass

Glass goes on the **control layer only**: things that float above content. Content stays solid.

| Glass | Solid |
|---|---|
| Toolbars and the iPhone bottom bar (system) | Console cards and the console list |
| Play button (accent tint), ⋯ button, Cancel on the connect screen | Hero card body |
| Sheets at partial heights (system: don't set a sheet background) | Settings list rows |
| Stream menu, stats chip, toasts, Away badge, input-paused pill, text entry bar | Banners (local network, moved console) |

- Use `.glassPanel(in:overVideo:tint:interactive:)` from `Design/Glass.swift`, never raw materials. It wraps SwiftUI's `glassEffect`.
- Over video, pass `overVideo: true`: the glass is tinted black 35% so text stays readable over bright, moving frames.
- `interactive: true` only on things you tap (Play, ⋯, Cancel).
- Reduced transparency: `glassPanel` falls back to `surfaceRaised` at 97% (or the tint colour).
- Never stack glass on glass. Group nearby glass controls so they merge, rather than nesting them.

### 5.5 Icon and wordmark

Final (Dec 2026): **Whoosh**, four frost-glass rounded frames growing toward the top right, monochrome on graphite. The wordmark is lowercase "psstream". Geometry, files and usage rules are in [`docs/design/brand/README.md`](brand/README.md). In the app, `AppMark` in `Components.swift` draws the same frames. No triangle, circle, cross or square motifs, and no speech bubble.

## 6. Motion

All motion is short, interruptible and starts from the current on-screen value. SwiftUI springs are interruptible by default; use them for anything the user can touch.

| Element | Animation | Values |
|---|---|---|
| Press on cards and buttons | scale to 0.97 on touch-down, back on release | `.spring(response: 0.25, dampingFraction: 1)` down, same up |
| Card insert/remove in grid | opacity + scale 0.96 → 1 | `.spring(response: 0.35, dampingFraction: 1)` |
| Status pill change | crossfade text + dot colour | `.easeOut(duration: 0.2)` |
| Sheets (Add, Pair, Settings) | system sheet | system |
| Stream menu (touch) | slides from its edge + fade, exits the same way | `.spring(response: 0.3, dampingFraction: 0.85)` |
| Stream menu (controller / keyboard) | fade only | `.easeOut(duration: 0.12)` (used often, keep it near instant) |
| Toast | slides from top + fade, exits up | in `.spring(response: 0.35, dampingFraction: 1)`, out `.easeOut(0.2)` |
| Connect → first frame | crossfade | `.easeOut(duration: 0.25)` |
| Reconnecting dim | opacity to 0.4 | `.easeOut(duration: 0.2)` |
| PIN error shake | 2 shakes, ±8 pt | 0.3 s linear driving a sine offset |
| Connect step pulse | opacity 0.5 ↔ 1 | 1.2 s ease-in-out, repeats |
| Scaling change (Fit/Fill/Zoom) | video frame resizes | `.spring(response: 0.35, dampingFraction: 1)` |
| Grabber pill auto-hide | opacity to 0 after 3 s | `.easeOut(duration: 0.4)` |
| Ambient glow (home screen, first launch; full background) | three soft blobs in the chosen glow colour wander the whole screen without a visible loop: each axis is three sines with unrelated periods (15 s to 62 s), and size and brightness breathe ±15% | `TimelineView` at 30 fps; still with Reduce Motion |

Rules:
- Never animate stats values or anything that updates every frame.
- Exits are faster than entrances.
- Reduce Motion: replace slides and scales with opacity fades of 0.2 s, drop the PIN shake (use the error colour only), stop the step pulse.
- Never block input during an animation.

## 7. Haptics

Only for meaningful moments:
- Pair success: `.success`. Pair failure: `.error`.
- Stream starts (first frame): `.soft` impact.
- Menu chord recognised: `.rigid` light impact.
- Touch control press: `.light` impact (can be turned off with the Haptics setting).

## 8. Copy rules

- Plain words. "Console", not "host". "Pair", not "register". "Resting", not "standby".
- Errors: what happened + what to do. No error codes in the main text (put them in a "Details" disclosure).
- Never write "PS Stream" or "PS-Stream". The name is always **PSSTream**.

## 9. Accessibility

- Every control has a VoiceOver label. Console cards read as "<name>, <model>, <status>. Double-tap to play."
- Status is never colour-only: the pill always has text.
- Dynamic Type up to AX sizes: the grid drops to 1 column and the hero card stacks vertically.
- Contrast: all text on surfaces ≥ 4.5:1; pills ≥ 3:1 for the dot plus text label.

## 10. Milestone mapping

| Milestone | Screens and states that must match this spec |
|---|---|
| M0 | 3.1 (static), 3.2 with mock consoles and all five states, 3.3, 3.6 with test pattern + stats overlay + menu, 3.8 (static), §5 tokens, §6 motion |
| M2 | 3.1 permission flow, 3.2 live discovery, scanning footnote, empty state |
| M3 | 3.4 Pair |
| M4 | 3.5 Connect flow, real stats, reconnecting |
| M5 | 3.7 Touch controls, controller toasts, haptics |
| M6 | §4 device layouts |
| M7 | VPN mode, quality badge, weak connection toast |
| M8 | About, icon |
