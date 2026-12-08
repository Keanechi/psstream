# 0001: Clean-room rewrite, not a fork

Date: 2026-11-24
Status: accepted

## Context

Open-source Remote Play clients exist, but the mature ones are GPL/AGPL. Forking or porting one would
make PSSTream a derivative work under the same licence. That rules out shipping on the App Store on our
own terms, and makes any future licensing choice impossible.

## Decision

Write PSSTream from scratch in Swift. Protocol knowledge comes only from:

- `docs/protocol/` in this repo,
- packet captures and notes the owner takes of their own console (`research/`, git-ignored),
- permissive (MIT/BSD/Apache) or public sources, logged in `docs/protocol/SOURCES.md`.

Nobody working on this repo reads, searches or pastes code from chiaki, chiaki-ng, chiaki4deck or any
other GPL/AGPL Remote Play client, including snippets quoted in issues or blog posts.

## Consequences

- Slower at first: M1 is a research milestone before any protocol code.
- Some details need captures from the owner. We say exactly which ones instead of guessing.
- The code is ours to license, ship on TestFlight and possibly the App Store.
