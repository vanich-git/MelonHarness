#!/bin/zsh
# Headless CI check: build, run the headless self-test against the local mock
# Melon API and the browser self-test, then install the app.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DERIVED_DATA="${DERIVED_DATA:-/tmp/melon-harness-v2-ci-build}"
DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
MACROS_LIB="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
if [[ -n "$DEVELOPER_DIR" && -f "$MACROS_LIB" ]]; then
  DEFAULT_SWIFT_FLAGS="\$(inherited) -load-plugin-library $MACROS_LIB"
else
  DEFAULT_SWIFT_FLAGS="\$(inherited)"
fi
SWIFT_FLAGS="${SWIFT_FLAGS:-$DEFAULT_SWIFT_FLAGS}"
PORT="${MELON_MOCK_PORT:-8765}"

DERIVED_DATA="$DERIVED_DATA" SWIFT_FLAGS="$SWIFT_FLAGS" ./Scripts/build.sh

python3 -u Scripts/mock_melon_server.py "$PORT" >/tmp/melon-ci-mock.log 2>&1 &
MOCK_PID=$!
trap 'kill $MOCK_PID 2>/dev/null || true' EXIT
sleep 1

rm -rf /tmp/melon-ci-project /tmp/melon-ci-store /tmp/melon-browser-selftest-store
mkdir -p /tmp/melon-ci-project /tmp/melon-ci-store /tmp/melon-browser-selftest-store

"dist/Melon Harness.app/Contents/MacOS/Melon Harness" \
  --self-test --self-test-base-url "http://127.0.0.1:$PORT/v1" \
  --project-path /tmp/melon-ci-project --store-dir /tmp/melon-ci-store \
  > /tmp/melon-ci-selftest.log 2>&1 || { cat /tmp/melon-ci-selftest.log; exit 1; }
tail -1 /tmp/melon-ci-selftest.log

"dist/Melon Harness.app/Contents/MacOS/Melon Harness" \
  --browser-self-test --skip-api-probe --store-dir /tmp/melon-browser-selftest-store \
  > /tmp/melon-ci-browser.log 2>&1 || { cat /tmp/melon-ci-browser.log; exit 1; }
tail -1 /tmp/melon-ci-browser.log

echo "CI passed"
