#!/usr/bin/env bash
# Reload Hammerspoon so code changes take effect.
#
# Two gotchas:
#   1. hs.reload() kills the IPC socket the `hs` CLI is waiting on, so calling
#      it directly hangs the terminal. Schedule it and return first.
#   2. The hs CLI has a 4s timeout and fails silently when it expires (empty
#      output, exit 0). Hence -t 15.
set -euo pipefail
HS="hs -t 15"

$HS -c "hs.timer.doAfter(0.2, function() hs.reload() end)" >/dev/null 2>&1 || true
sleep 2
$HS -c 'smartThumb and "smart_thumb reloaded and running" or "smart_thumb is NOT loaded -- open the Hammerspoon console"' 2>&1 | tail -1
