#!/bin/zsh
# UI smoke: launches the built app in demo mode with the model picker open and
# checks that the process stays alive for a few seconds (no crash on launch).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Melon Harness.app/Contents/MacOS/Melon Harness"
STORE="$(mktemp -d /tmp/melon-ui-smoke.XXXXXX)"

"$APP" --demo --demo-agents --open-model-picker --store-dir "$STORE" > /tmp/melon-ui-smoke.log 2>&1 &
PID=$!
sleep 6
if kill -0 "$PID" 2>/dev/null; then
  kill "$PID" 2>/dev/null || true
  echo "UI smoke passed: app is running"
  exit 0
fi
echo "UI smoke failed: app exited early"
cat /tmp/melon-ui-smoke.log
exit 1
