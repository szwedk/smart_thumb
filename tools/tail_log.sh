#!/usr/bin/env bash
# Follow the decision log as one readable line per press.
#   tools/tail_log.sh          human-readable
#   tools/tail_log.sh --raw    the JSONL as written
set -euo pipefail
LOG="$HOME/Library/Application Support/smart_thumb/decisions.jsonl"
[ -f "$LOG" ] || { echo "no log yet at $LOG -- press the button once"; exit 0; }
if [ "${1:-}" = "--raw" ]; then exec tail -f "$LOG"; fi
tail -f -n 20 "$LOG" | python3 -u -c '
import sys, json
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    try: r = json.loads(line)
    except Exception: print(line); continue
    k = r.get("kind")
    if k == "correction":
        print(f"  ~ CORRECTION {r.get(\"ref\",\"?\")}: {r.get(\"was\")} -> {r.get(\"label\")} "
              f"({r.get(\"source\")}, weight {r.get(\"weight\")}) on {r.get(\"rule\")}")
    elif k == "anomaly":
        print(f"  ! ANOMALY {r.get(\"kind\")} ref={r.get(\"ref\")} after {r.get(\"afterMs\",0):.0f}ms "
              f"(T was {r.get(\"probeTimeoutMs\")}ms)")
    else:
        f = r.get("features") or {}
        probe = f" probe={r.get(\"probeMs\",0):.0f}ms" if r.get("probed") or r.get("probeMs") else ""
        print(f"{r.get(\"action\",\"?\").upper():<11} {r.get(\"rule\",\"?\"):<4} "
              f"{(r.get(\"appName\") or \"?\")[:16]:<16} "
              f"ctx={r.get(\"contextMs\",0):.0f}ms tot={r.get(\"totalMs\",0):.0f}ms{probe}  "
              f"{r.get(\"reason\",\"\")}")
'
