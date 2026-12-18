#!/bin/bash
set -euo pipefail
APP="$1"
BIN="$APP/Contents/MacOS/FunCity"
test -x "$BIN"
test -f "$APP/Contents/Frameworks/Sparkle.framework/Versions/Current/Sparkle"
otool -l "$BIN" | grep -F '@executable_path/../Frameworks' >/dev/null
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
ditto "$APP" "$TEMP/FunCity.app"
LOG="$TEMP/launch.log"
env -u DYLD_FRAMEWORK_PATH -u DYLD_LIBRARY_PATH "$TEMP/FunCity.app/Contents/MacOS/FunCity" >"$LOG" 2>&1 &
PID=$!
sleep 5
if ! kill -0 "$PID" 2>/dev/null; then
  cat "$LOG"
  echo "::error::Standalone launcher exited during startup"
  exit 1
fi
kill "$PID"
wait "$PID" || true
echo "PASS: standalone launcher survived startup outside DerivedData"
