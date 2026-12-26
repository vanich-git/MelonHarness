#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Default build: Linux x64 (x86_64), arm64 (aarch64) and armv7l (32-bit ARM)
# in portable tar.gz, AppImage and .deb formats.
TARGETS_STRING="${MELON_LINUX_TARGETS:-tar.gz AppImage deb}"
ARCHS_STRING="${MELON_LINUX_ARCHS:-x64 arm64 armv7l}"
OUT="${MELON_LINUX_OUT:-$ROOT/dist}"
CACHE_NPM="${MELON_NPM_CACHE:-}"
if [[ -n "$CACHE_NPM" ]]; then
  export npm_config_cache="$CACHE_NPM"
fi

if [[ "${MELON_LINUX_SKIP_INSTALL:-0}" != "1" && ! -d "node_modules/electron" ]]; then
  echo "==> npm install"
  npm install --no-audit --no-fund
fi

# AppleDouble/DS_Store files from exFAT volumes must never land in a Linux package.
find . -path ./node_modules -prune -o -name '._*' -delete -o -name '.DS_Store' -delete 2>/dev/null || true

TARGET_ARGS=()
for target in $TARGETS_STRING; do TARGET_ARGS+=("$target"); done

ARCH_ARGS=()
for arch in $ARCHS_STRING; do
  case "$arch" in
    x64|x86_64|amd64) ARCH_ARGS+=(--x64) ;;
    arm64|aarch64) ARCH_ARGS+=(--arm64) ;;
    armv7l|armhf|arm) ARCH_ARGS+=(--armv7l) ;;
    ia32|x86) echo "Electron 42 не поддерживает Linux ia32 (x86): используйте x64, arm64 или armv7l." >&2; exit 1 ;;
    *) echo "Неизвестная архитектура: $arch" >&2; exit 1 ;;
  esac
done
if [[ "${#ARCH_ARGS[@]}" -eq 0 ]]; then
  echo "Не выбрана ни одна архитектура" >&2
  exit 1
fi

mkdir -p "$OUT"
echo "==> electron-builder: targets=${TARGETS_STRING} archs=${ARCHS_STRING} out=${OUT}"
ELECTRON_BUILDER="${ELECTRON_BUILDER:-$ROOT/node_modules/.bin/electron-builder}"
"$ELECTRON_BUILDER" --linux "${TARGET_ARGS[@]}" "${ARCH_ARGS[@]}" -c.directories.output="$OUT"

# Drop temporary unpacked directories and AppleDouble sidecars so the output
# folder contains only distributable files.
rm -rf "$OUT"/linux-unpacked "$OUT"/linux-*-unpacked 2>/dev/null || true
find "$OUT" -name '._*' -delete -o -name '.DS_Store' -delete 2>/dev/null || true
rm -f "$OUT/builder-debug.yml" "$OUT/builder-effective-config.yaml" 2>/dev/null || true

echo "==> Готово: $OUT"
ls -lh "$OUT"
