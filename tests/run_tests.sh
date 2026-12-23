#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mktemp "${TMPDIR:-/tmp}/menucenter_tests.XXXXXX")"
trap 'rm -f "$OUT"' EXIT

clang -O2 -Wall -Wextra -Werror -fobjc-arc \
  -I"$ROOT/src" \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework CoreGraphics \
  "$ROOT/tests/test_core.m" "$ROOT/src/MCCommon.m" "$ROOT/src/MCModels.m" "$ROOT/src/MCPreferences.m" \
  -o "$OUT"

"$OUT"
