# 0002: UX foundations

Date: 2026-11-24
Status: accepted

The full spec is `docs/design/UX_SPEC.md`. The choices that shape everything else:

1. **One tap to play.** A resting console is woken and connected by the same tap. No separate wake step.
2. **No tab bar.** There are only two places (Consoles, Settings). A toolbar gear is enough.
3. **Nothing over the game.** The menu opens by two-finger tap, an auto-hiding top grabber, Esc / ⌃⌘M,
   or a controller chord. The game keeps running behind it.
4. **End session is one tap, no confirm.** Ending is reversible (reconnect), so a dialog would only slow people down.
   "Forget console" does confirm, because it deletes the pairing.
5. **Stream and connect screens are always dark;** everything else follows the system appearance.
6. **Mint on near-black, whisper-bubble icon.** Far from Sony blue and PlayStation shapes.
7. **Scaling names follow AVFoundation:** Fit = letterbox, Fill = stretch, Zoom = crop.
