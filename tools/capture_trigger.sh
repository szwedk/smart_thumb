#!/usr/bin/env bash
# Find out what Logi Options+ actually sends when you press the thumb button.
# Run this, then press the Haptic Sense Panel: two quick taps, then one long hold.
set -euo pipefail
# hs has a 4s default timeout and fails silently when it expires.
HS="hs -t 15"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SECS="${1:-8}"
echo "recording every keystroke for ${SECS}s."
echo "press the thumb button now: two quick taps, then hold it for a full second."
$HS -c "smartThumb.capture($SECS)" >/dev/null
sleep "$((SECS + 1))"
$HS -c "hs.json.encode(smartThumb.lastCapture() or {})" \
  | python3 "$ROOT/tools/_format_capture.py"
