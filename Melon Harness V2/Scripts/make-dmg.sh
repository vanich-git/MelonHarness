#!/bin/zsh
# Builds the distribution DMG from an already signed app bundle.
set -euo pipefail

usage() {
  echo "usage: $0 <path/to/Melon Harness.app> <output.dmg>" >&2
  exit 64
}

APP_SRC="${1:-}"
OUT_DMG="${2:-}"
if [[ -z "$APP_SRC" || ! -d "$APP_SRC" ]]; then
  echo "error: app bundle not found: ${APP_SRC:-<empty>}" >&2
  usage
fi
if [[ -z "$OUT_DMG" || "${OUT_DMG##*.}" != "dmg" ]]; then
  echo "error: the output path must end in .dmg: ${OUT_DMG:-<empty>}" >&2
  usage
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/melon-harness-dmg.XXXXXX")"
cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

/usr/bin/ditto "$APP_SRC" "$STAGE/Melon Harness.app"
find "$STAGE/Melon Harness.app" -name '._*' -delete 2>/dev/null || true
xattr -cr "$STAGE/Melon Harness.app" 2>/dev/null || true
/usr/bin/codesign --verify --deep --strict "$STAGE/Melon Harness.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$(dirname "$OUT_DMG")"
rm -f "$OUT_DMG"
/usr/bin/hdiutil create \
  -volname "Melon Harness" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$OUT_DMG" >/dev/null
echo "DMG: $OUT_DMG"
