# PSSTream brand

Picked by the owner on 2026-12-07 after 8 rounds of options (previews live in the project files under `psstream/logo-redesign/`).

## Icon: "Whoosh"

A trail of small glass frames rushing up into one big frame: a stream arriving, quiet to loud.

- `icon-whoosh.svg` is the source of truth (dark). `icon-whoosh-light.svg` is the pearl variant for light contexts.
- `scripts/make_icon.py` redraws the same geometry with Pillow and writes every size into `AppIcon.appiconset`. If you change the SVG, update `FRAMES` in the script to match.
- Palette is monochrome "frost": background `#24262C` to `#050608`, front frame white 92% to `#B9BDC8` 75%, back frames white 55% to `#8D93A3` 40%. No saturated colour, no mint.
- Never a lone outlined square, and no triangle, circle or cross shapes (CLAUDE.md). The frames are filled, offset and different sizes for this reason.
- Later: rebuild as an Icon Composer `.icon` (one layer per frame) so iOS/macOS 26 can add live Liquid Glass, tinted and clear modes. That needs Icon Composer on the Mac.

## Wordmark: "psstream", wink level

- `wordmark-wink.svg` (white) and `wordmark-wink-light.svg` (ink `#111216`): crisp "ps", three s's that blur out, then "stream" back in focus. Use it big: splash, About screen header, website, TestFlight art.
- `wordmark-plain.svg` / `wordmark-plain-light.svg`: plain "psstream". Use it below about 40 pt tall, where the blur turns to mush.
- Always lowercase, always one word. Never write or style it as "PS Stream" or with "PS" in caps (Sony's mark). The "ps" wink must stay this subtle.
- Letters are Inter Bold (SIL Open Font License 1.1), converted to outlines, so no font ships with the app. OFL allows logos made from the font's outlines.
