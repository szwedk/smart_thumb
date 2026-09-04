#!/usr/bin/env bash
# Print the full trace of the last decision.
set -euo pipefail
# hs has a 4s default timeout and fails silently when it expires.
HS="hs -t 15"
$HS -c "smartThumb.why()"
