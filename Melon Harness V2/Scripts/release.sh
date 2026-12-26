#!/bin/zsh
# Release pipeline for Melon Harness: universal arm64 + x86_64 build,
# ad-hoc signing (no Developer ID or notarization required), DMG, SHA-256 and
# the GitHub Releases update manifest (`dist/release/latest-macos.json`).
#
# Optional:
#   MELON_SKIP_BUILD      1 = reuse dist/Melon Harness.app from build.sh
#   MELON_GITHUB_REPO     GitHub repository (default vanich-git/MelonHarness)
#   MELON_UPDATE_BASE_URL base URL for downloadURL (default GitHub release v<version>)
#   MELON_RELEASE_NOTES   release notes written into latest-macos.json
#   MELON_SIGN_IDENTITY   explicit signing identity; unset keeps build.sh ad-hoc
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP="$ROOT/dist/Melon Harness.app"
ENTITLEMENTS="$ROOT/MelonHarnessV2/Support/MelonHarnessV2.entitlements"
RELEASE_DIR="$ROOT/dist/release"

if [[ "${MELON_SKIP_BUILD:-0}" != "1" ]]; then
  ./Scripts/build.sh
fi
[[ -d "$APP" ]] || { echo "error: app not found: $APP" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
GITHUB_REPO="${MELON_GITHUB_REPO:-vanich-git/MelonHarness}"
TAG="v$VERSION"
BASE_URL="${MELON_UPDATE_BASE_URL:-https://github.com/$GITHUB_REPO/releases/download/$TAG}"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
echo "==> Melon Harness $VERSION"

IDENTITY="${APPLE_SIGN_IDENTITY:-${MELON_SIGN_IDENTITY:-}}"

missing=()
[[ -n "${APPLE_ID:-}" ]] || missing+=("APPLE_ID")
[[ -n "${APPLE_TEAM_ID:-}" ]] || missing+=("APPLE_TEAM_ID")
[[ -n "${APPLE_APP_PASSWORD:-}" ]] || missing+=("APPLE_APP_PASSWORD")

SIGNED=0
NOTARIZED=0
NOTARY_PROFILE="melon-harness-notary-$$"
NOTARY_READY=0
cleanup() {
  if [[ "$NOTARY_READY" == "1" ]]; then
    xcrun notarytool delete-credentials "$NOTARY_PROFILE" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

notarize() {
  local target="$1" output id
  echo "==> submitting $target to Apple"
  output="$(xcrun notarytool submit "$target" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || { printf '%s\n' "$output"; return 1; }
  printf '%s\n' "$output"
  if ! printf '%s\n' "$output" | grep -q 'status: Accepted'; then
    id="$(printf '%s\n' "$output" | sed -n 's/^ *id: *//p' | head -1)"
    echo "error: notarization was not accepted" >&2
    if [[ -n "$id" ]]; then
      xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    fi
    return 1
  fi
}

if [[ -n "$IDENTITY" ]]; then
  if [[ "${#missing[@]}" -gt 0 ]]; then
    echo "SIGNING: Developer ID найден ($IDENTITY), но для notarization не заданы: ${missing[*]}"
    if [[ "${REQUIRE_SIGNING:-0}" == "1" ]]; then
      echo "error: REQUIRE_SIGNING=1 but notarization secrets are missing." >&2
      exit 1
    fi
  fi

  echo "==> signing $APP"
  echo "    identity: $IDENTITY"
  sign_path() {
    /usr/bin/codesign --force --options runtime --timestamp --sign "$IDENTITY" "$1"
  }
  is_macho() {
    [[ -f "$1" && ! -L "$1" ]] && /usr/bin/file -b "$1" | grep -q 'Mach-O'
  }
  # Sign nested Mach-O files first (there are none today; keeps future helpers
  # safe), then the main executable and the bundle with entitlements.
  while IFS= read -r -d '' candidate; do
    is_macho "$candidate" || continue
    [[ "$candidate" == "$APP/Contents/MacOS/Melon Harness" ]] && continue
    sign_path "$candidate"
  done < <(find "$APP/Contents" -type f -print0)
  sign_path "$APP/Contents/MacOS/Melon Harness"
  /usr/bin/codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
  if ! /usr/bin/codesign -dv --verbose=4 "$APP" 2>&1 | grep -q 'Authority=Developer ID Application'; then
    echo "error: app is not signed with Developer ID Application" >&2
    exit 1
  fi
  SIGNED=1

  if [[ "${#missing[@]}" -eq 0 ]]; then
    xcrun notarytool store-credentials "$NOTARY_PROFILE" \
      --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD" >/dev/null
    NOTARY_READY=1
    ZIP="$(mktemp "${TMPDIR:-/tmp}/melon-harness-notary.XXXXXX.zip")"
    /usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"
    notarize "$ZIP"
    rm -f "$ZIP"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    echo "==> app notarized and stapled"
    NOTARIZED=1
  fi
else
  if [[ "${REQUIRE_SIGNING:-0}" == "1" ]]; then
    echo "error: REQUIRE_SIGNING=1 but no Developer ID Application identity was found." >&2
    exit 1
  fi
  echo "СБОРКА AD-HOC: без Developer ID и без нотаризации (подпись ad-hoc, как требуется для melon.su)."
fi

rm -rf "$RELEASE_DIR"
mkdir -p "$RELEASE_DIR"
DMG_NAME="MelonHarness-$VERSION.dmg"
DMG="$RELEASE_DIR/$DMG_NAME"
./Scripts/make-dmg.sh "$APP" "$DMG"

if [[ "$NOTARY_READY" == "1" ]]; then
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  echo "==> DMG notarized and stapled"
  NOTARIZED=1
fi

(cd "$RELEASE_DIR" && /usr/bin/shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")
SHA="$(/usr/bin/shasum -a 256 "$DMG" | awk '{print $1}')"
SIZE="$(/usr/bin/stat -f %z "$DMG")"
NOTES="${MELON_RELEASE_NOTES:-Melon Harness $VERSION}"
PUBLISHED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

MANIFEST_VERSION="$VERSION" MANIFEST_NOTES="$NOTES" MANIFEST_URL="$BASE_URL/$DMG_NAME" \
MANIFEST_SHA="$SHA" MANIFEST_SIZE="$SIZE" MANIFEST_MIN_OS="$MIN_OS" MANIFEST_PUBLISHED="$PUBLISHED_AT" \
python3 - "$RELEASE_DIR/latest-macos.json" <<'PY'
import json, os, sys
manifest = {
    "schema": 1,
    "version": os.environ["MANIFEST_VERSION"],
    "notes": os.environ["MANIFEST_NOTES"],
    "publishedAt": os.environ["MANIFEST_PUBLISHED"],
    "downloadURL": os.environ["MANIFEST_URL"],
    "downloadSHA256": os.environ["MANIFEST_SHA"],
    "downloadSize": int(os.environ["MANIFEST_SIZE"]),
    "minSystemVersion": os.environ["MANIFEST_MIN_OS"],
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

# exFAT leaves AppleDouble sidecars next to the release files; never upload them.
find "$RELEASE_DIR" -name '._*' -delete 2>/dev/null || true
find "$RELEASE_DIR" -name '.DS_Store' -delete 2>/dev/null || true

ARCHS="$(/usr/bin/lipo -archs "$APP/Contents/MacOS/Melon Harness")"
echo ""
echo "Релиз готов: Melon Harness $VERSION · архитектуры: $ARCHS · Developer ID: $([[ $SIGNED == 1 ]] && echo да || echo нет) · notarized: $([[ $NOTARIZED == 1 ]] && echo да || echo нет)"
echo "Файлы для загрузки в GitHub Releases ($GITHUB_REPO, тег $TAG):"
echo "  $RELEASE_DIR/latest-macos.json"
echo "  $RELEASE_DIR/$DMG_NAME"
echo "  $RELEASE_DIR/$DMG_NAME.sha256"
echo "SHA-256: $SHA"
echo "Загрузка: gh release create $TAG --repo $GITHUB_REPO --title \"Melon Harness $VERSION\" --notes-file RELEASE_NOTES.md $RELEASE_DIR/*"
