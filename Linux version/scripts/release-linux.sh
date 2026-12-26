#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="${MELON_LINUX_OUT:-$ROOT/dist}"
VERSION="$(node -p "require('./package.json').version")"
GITHUB_REPO="${MELON_GITHUB_REPO:-vanich-git/MelonHarness}"
BASE_URL="${MELON_UPDATE_BASE_URL:-https://github.com/$GITHUB_REPO/releases/download/v$VERSION}"

if [[ "${MELON_SKIP_BUILD:-0}" != "1" ]]; then
  MELON_LINUX_OUT="$OUT" ./scripts/build-linux.sh
fi

node "$ROOT/scripts/make-linux-manifest.js" "$OUT" "$VERSION" "$BASE_URL"

if [[ "${MELON_SKIP_UNIVERSAL:-0}" != "1" ]]; then
  node "$ROOT/scripts/build-universal-installer.js" "$OUT" "$VERSION" "$BASE_URL"
fi

echo ""
echo "Релиз Linux готов: Melon Harness $VERSION"
echo "Загрузите содержимое $OUT в GitHub Releases ($GITHUB_REPO, тег v$VERSION): latest-linux.json, MelonHarness-$VERSION-linux-* и универсальный установщик"
