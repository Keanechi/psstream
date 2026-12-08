# Contributing to PSSTream

Thanks for helping out. A few rules first.

## Clean room

PSSTream is written from scratch from the prose spec in `docs/protocol/`. Never read, copy or paste code from chiaki, chiaki-ng, chiaki4deck or any other GPL/AGPL Remote Play client, and don't submit code derived from them. Full rules are in [CLAUDE.md](CLAUDE.md).

## No secrets

Never commit registration keys, PSN tokens, account IDs or packet captures. If you spot one, report it privately instead of opening a public issue.

## Contribution terms

By sending a pull request you agree that:

1. Your contribution is your own work and you have the right to submit it.
2. Your contribution is licensed to everyone under the project's [PolyForm Noncommercial License 1.0.0](LICENSE).
3. You also grant the project owner (Keanechi) a perpetual, worldwide, royalty-free license to use, modify and distribute your contribution under any terms, including in TestFlight and App Store releases of PSSTream.

## Before opening a PR

```bash
scripts/test.sh
```

Keep PRs small and focused, and describe what you tested on a real device.
