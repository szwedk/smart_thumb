#!/usr/bin/env python3
"""Render the keystroke capture so we can see what Options+ really sends."""
import sys, json

blob = sys.stdin.read().strip()
if blob.startswith('"'):
    blob = json.loads(blob)
try:
    rows = json.loads(blob) if blob else []
except Exception as e:
    sys.exit(f"could not parse capture output: {e}\n{blob[:400]}")

if not rows:
    print("\nNOTHING WAS CAPTURED.")
    print("  * Is the thumb button mapped to a Keystroke in Logi Options+ yet?")
    print("  * Does Hammerspoon have Accessibility AND Input Monitoring permission?")
    print("    System Settings > Privacy & Security > Accessibility / Input Monitoring")
    sys.exit(1)

print(f"\n{len(rows)} keystrokes:\n")
base = rows[0]["atMs"]
for r in rows:
    mods = "+".join(r.get("mods") or []) or "(none)"
    rep = "  [autorepeat]" if r.get("autorepeat") else ""
    print(f'  {r["atMs"] - base:8.0f}ms  {mods:<28} {r["key"]}  (keycode {r["keyCode"]}){rep}')

combos = sorted({(tuple(r.get("mods") or []), r["key"]) for r in rows},
                key=lambda x: -len(x[0]))
print("\nput this in hammerspoon/config.lua:")
for mods, key in combos:
    ml = ", ".join(f"'{m}'" for m in mods)
    print(f"  M.trigger = {{ mods = {{ {ml} }}, key = '{key}' }}")

if any(r.get("autorepeat") for r in rows):
    print("\nOptions+ sends autorepeat while the button is held -> hold IS detectable.")
    print("Keep M.gestures.pastePlain = 'hold'.")
else:
    print("\nNo autorepeat was seen. If your long hold produced only a single")
    print("down/up pair a few milliseconds apart, hold is NOT detectable. Set")
    print("    M.gestures.pastePlain = 'triple'")
    print("in config.lua and use three quick presses for plain paste.")
