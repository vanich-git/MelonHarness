#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Melon Harness.app"

if [[ ! -d "$APP" ]]; then
  "$ROOT/Scripts/build.sh"
fi

open "$APP"
