#!/usr/bin/env bash
# Run RemotePlayKit's unit tests, then build both apps. This is the "done" bar from CLAUDE.md.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> swift test (RemotePlayKit)"
swift test --package-path Packages/RemotePlayKit

echo "==> build iOS"
scripts/build.sh ios

echo "==> build macOS"
scripts/build.sh mac

echo "All green."
