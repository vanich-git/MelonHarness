#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/dist/Melon Harness.app"
DEST="/Applications/Melon Harness.app"

if [[ ! -d "$SRC" ]]; then
  "$ROOT/Scripts/build.sh"
fi

if pgrep -x "Melon Harness" >/dev/null 2>&1; then
  pkill -x "Melon Harness" >/dev/null 2>&1 || true
  sleep 1
fi
rm -rf "/Applications/Melon Harness V2.app"

SIGN_IDENTITY="${MELON_SIGN_IDENTITY:--}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="-"
fi

rm -rf "$DEST"
/usr/bin/ditto "$SRC" "$DEST"
find "$DEST" -name '._*' -delete 2>/dev/null || true
xattr -cr "$DEST" 2>/dev/null || true
# Keep the signature build.sh already applied (byte-identical copy, ad-hoc).
# Re-sign only when the bundle is unsigned or its signature is invalid.
if ! codesign --verify --deep --strict "$DEST" >/dev/null 2>&1; then
  codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT/MelonHarnessV2/Support/MelonHarnessV2.entitlements" \
    --timestamp=none "$DEST"
  codesign --verify --deep --strict "$DEST"
fi

echo "Подпись: $(codesign -d --verbose=2 "$DEST" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)"
echo "Установлено: $DEST"
open "$DEST"
