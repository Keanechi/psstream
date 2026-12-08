#!/usr/bin/env bash
# Lint the Swift lines changed since a base ref with Apple's bundled swift-format (strict, house
# style in .swift-format). Older code predates the linter, so only added/changed lines count.
# Usage: scripts/lint.sh [base-ref]   (default: origin/m18-grace)
set -euo pipefail
cd "$(dirname "$0")/.."
base="${1:-origin/m18-grace}"
status=0
for file in $(git diff --name-only --diff-filter=AM "$base" -- '*.swift'; git ls-files --others --exclude-standard -- '*.swift'); do
  # Changed line numbers in the working tree version of the file.
  if git cat-file -e "$base:$file" 2>/dev/null; then
    lines=$(git diff -U0 "$base" -- "$file" | sed -nE 's/^@@ .*\+([0-9]+)(,([0-9]+))? @@.*/\1 \3/p' \
      | awk '{ n = ($2 == "" ? 1 : $2); for (i = 0; i < n; i++) print $1 + i }')
  else
    lines=$(seq 1 "$(wc -l < "$file")")
  fi
  out=$(xcrun swift-format lint --strict --configuration .swift-format "$file" 2>&1 || true)
  hits=$(printf '%s\n' "$out" | awk -F: -v keep="$(echo $lines)" '
    BEGIN { split(keep, a, " "); for (i in a) ok[a[i]] = 1 }
    /: (error|warning):/ && ok[$2] { print }')
  if [ -n "$hits" ]; then printf '%s\n' "$hits"; status=1; fi
done
[ $status -eq 0 ] && echo "lint: clean"
exit $status
