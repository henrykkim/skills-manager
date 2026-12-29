#!/bin/zsh
# Asserts every program inside a built Skills Manager.app runs on both Apple
# silicon and Intel Macs. Usage: scripts/check-architectures.sh <App.app>
set -euo pipefail
APP="$1"
[[ -d "$APP/Contents/MacOS" ]] || { echo "✗ not an app: $APP"; exit 1; }
COUNT=0; BAD=0
while IFS= read -r f; do
  ARCHS="$(lipo -archs "$f" 2>/dev/null)" || continue   # not a program
  COUNT=$((COUNT + 1))
  for want in arm64 x86_64; do
    [[ " $ARCHS " == *" $want "* ]] || { echo "✗ ${f#$APP/} is missing $want (has: $ARCHS)"; BAD=1; }
  done
done < <(find "$APP" -type f)
(( COUNT > 0 )) || { echo "✗ no programs found in $APP"; exit 1; }
(( BAD == 0 )) || exit 1
echo "✓ $COUNT programs run on Apple silicon and Intel"
