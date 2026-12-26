#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# По умолчанию сборка подписывается ad-hoc: DMG распространяется через GitHub Releases и
# обновляется встроенным апдейтером, нотаризация и Developer ID не требуются.
# MELON_SIGN_IDENTITY переопределяет подпись (например, Apple Development или
# Developer ID Application).
SIGN_IDENTITY="${MELON_SIGN_IDENTITY:--}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="-"
fi

DERIVED_DATA="${DERIVED_DATA:-$ROOT/.build}"
xcodegen generate
SWIFT_FLAGS_ARG=()
if [[ -n "${SWIFT_FLAGS:-}" ]]; then
  SWIFT_FLAGS_ARG=(OTHER_SWIFT_FLAGS="$SWIFT_FLAGS")
fi
xcodebuild \
  -project MelonHarnessV2.xcodeproj \
  -scheme MelonHarnessV2 \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  "${SWIFT_FLAGS_ARG[@]}" \
  build

APP_SRC="$DERIVED_DATA/Build/Products/Release/Melon Harness.app"
APP_DEST="$ROOT/dist/Melon Harness.app"

mkdir -p "$ROOT/dist"
rm -rf "$APP_DEST"
cp -R "$APP_SRC" "$APP_DEST"

# exFAT leaves AppleDouble sidecars that codesign mistakes for nested bundles.
find "$APP_DEST" -name '._*' -delete 2>/dev/null || true
xattr -cr "$APP_DEST" 2>/dev/null || true

ARCHS_FOUND="$(lipo -archs "$APP_DEST/Contents/MacOS/Melon Harness")"
for ARCH in arm64 x86_64; do
  case " $ARCHS_FOUND " in
    *" $ARCH "*) ;;
    *)
      echo "В приложении нет архитектуры $ARCH (найдено: $ARCHS_FOUND)" >&2
      exit 1
      ;;
  esac
done
echo "Архитектуры: $ARCHS_FOUND"

if [[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]]; then
  codesign --force --options runtime --timestamp \
    --entitlements "$ROOT/MelonHarnessV2/Support/MelonHarnessV2.entitlements" \
    --sign "$SIGN_IDENTITY" "$APP_DEST"
else
  codesign --force --options runtime --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT/MelonHarnessV2/Support/MelonHarnessV2.entitlements" \
    --timestamp=none "$APP_DEST"
fi
codesign --verify --deep --strict "$APP_DEST"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DEST/Contents/Info.plist")"
"$ROOT/Scripts/make-dmg.sh" "$APP_DEST" "$ROOT/dist/MelonHarness-$VERSION.dmg"

echo "Подпись: $SIGN_IDENTITY"
echo "Готово: $APP_DEST"
