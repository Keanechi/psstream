#!/usr/bin/env bash
# Build the app for the iOS simulator or macOS. Usage: scripts/build.sh ios|mac
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "xcodegen missing: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

# Pretty output if xcbeautify is installed, plain otherwise. pipefail keeps xcodebuild's exit code.
xcbeautify_or_cat() { if command -v xcbeautify >/dev/null; then xcbeautify; else cat; fi; }

case "${1:-}" in
  ios)
    xcodebuild -project PSSTream.xcodeproj -scheme PSSTream-iOS \
      -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath build/DerivedData \
      CODE_SIGNING_ALLOWED=NO build | xcbeautify_or_cat
    ;;
  mac)
    xcodebuild -project PSSTream.xcodeproj -scheme PSSTream-macOS \
      -destination 'platform=macOS' \
      -derivedDataPath build/DerivedData \
      CODE_SIGNING_ALLOWED=NO build | xcbeautify_or_cat
    ;;
  *)
    echo "Usage: scripts/build.sh ios|mac"; exit 2
    ;;
esac
