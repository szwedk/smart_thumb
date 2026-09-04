#!/usr/bin/env bash
# Fire the trigger from the terminal, without touching the mouse.
#   tools/press.sh            one tap
#   tools/press.sh double     the flip gesture
#   tools/press.sh hold       paste as plain text
# Focus the app you want to test first; this waits so you can.
set -euo pipefail
# hs has a 4s default timeout and fails silently when it expires.
HS="hs -t 15"
G="${1:-tap}"
DELAY="${DELAY:-3}"
echo "focus the target app -- pressing '$G' in ${DELAY}s..."
sleep "$DELAY"
$HS -c "smartThumb.press('$G')" >/dev/null
sleep 0.6
$HS -c "smartThumb.why()"
