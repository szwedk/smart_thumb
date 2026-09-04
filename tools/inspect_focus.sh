#!/usr/bin/env bash
# Dump the focused element and the full Context smart_thumb would decide on.
#
#   tools/inspect_focus.sh
#   tools/inspect_focus.sh --raw
#   tools/inspect_focus.sh --fixture vscode --case "caret in the editor" \
#                          --expect paste --rule R5
#
# Focus the app you want to inspect; this waits DELAY seconds (default 4) first.
set -euo pipefail
# hs has a 4s default timeout and fails silently when it expires.
HS="hs -t 15"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DELAY="${DELAY:-4}"
echo "focus the app / field you want to inspect -- capturing in ${DELAY}s..." >&2
sleep "$DELAY"
$HS -c "hs.json.encode(smartThumb.inspect())" \
  | python3 "$ROOT/tools/_format_context.py" --root "$ROOT" "$@"
