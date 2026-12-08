# 0003: Two-team clean room for the encrypted protocol

Date: 2026-11-25
Status: accepted (owner chose this on 2026-11-25)

## Context

The owner's captures (docs/protocol S-008 to S-010) fully cover discovery and the wake message. Everything
after that is encrypted: pairing, session setup, the control channel, video, audio and input. Captures can't
reveal key exchange or ciphers, and no permissive written description was found (docs/protocol/README.md,
Risk). ADR 0001 forbids implementers from reading GPL/AGPL client code.

## Decision

Use a two-team clean room:

- **Spec writer:** a separate Claude session in its own project thread. It may read any public material,
  including GPL/AGPL Remote Play clients, to understand the protocol. It writes prose and tables only:
  no code, no pseudo-code transliterated from a source, no copied comments or identifiers. Protocol facts
  (field order, sizes, constants, algorithm names, message strings) are stated precisely. It never sees the
  PSSTream repository or code. Each section lists the sources it used.
- **Implementers:** everyone who writes PSSTream code, as before. They read only the spec writer's prose,
  `docs/protocol/`, and the owner's captures. ADR 0001's rule still applies to them in full.

The spec writer's output arrives in the shared project folder (kept private, not in this repo). An implementer reviews it,
copies the needed facts into `docs/protocol/*.md` in their own words, and cites it in `SOURCES.md` as
"clean-room spec, <file>, <date>", never the underlying sources.

## Consequences

- Real streaming becomes possible without making PSSTream a derivative work of GPL/AGPL code.
- Slower than reading code directly, and spec errors need a round trip to the spec writer.
- Not legal advice. Reverse engineering for interoperability is generally permitted, but Sony's terms and
  anti-circumvention laws vary by country. Get a quick legal check before a public TestFlight or App Store release.
