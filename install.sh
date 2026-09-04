#!/usr/bin/env bash
# smart_thumb installer. Idempotent: run it as often as you like.
#
#   ./install.sh            install / repair
#   ./install.sh --uninstall  remove the symlinks and the init.lua block
#
# It installs Hammerspoon and lua (via Homebrew), symlinks this repo into
# ~/.hammerspoon, and adds a marked block to ~/.hammerspoon/init.lua.
# It never touches a macOS setting on its own -- it only opens the panes you
# have to click yourself.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HSDIR="$HOME/.hammerspoon"
INIT="$HSDIR/init.lua"
BEGIN="-- >>> smart_thumb >>>"
END="-- <<< smart_thumb <<<"

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m  ! %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m  ok\033[0m %s\n' "$*"; }

if [ "${1:-}" = "--uninstall" ]; then
  say "removing smart_thumb from ~/.hammerspoon"
  rm -f "$HSDIR/smart_thumb" "$HSDIR/smart_thumb_config.lua"
  if [ -f "$INIT" ]; then
    python3 - "$INIT" "$BEGIN" "$END" <<'PY'
import sys, re, pathlib
p, b, e = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
s = p.read_text()
s = re.sub(re.escape(b) + r".*?" + re.escape(e) + r"\n?", "", s, flags=re.S)
p.write_text(s)
PY
    ok "init.lua block removed"
  fi
  echo
  echo "Your decision log and learned state are untouched, in"
  echo "  ~/Library/Application Support/smart_thumb/"
  echo "Delete that folder if you want a clean slate."
  exit 0
fi

# ------------------------------------------------------------- dependencies --
say "checking dependencies"
if ! command -v brew >/dev/null 2>&1; then
  warn "Homebrew is not installed. Get it from https://brew.sh and run this again."
  exit 1
fi
ok "homebrew $(brew --version | head -1 | awk '{print $2}')"

if [ ! -d /Applications/Hammerspoon.app ]; then
  say "installing Hammerspoon"
  brew install --cask hammerspoon
else
  ok "Hammerspoon $(defaults read /Applications/Hammerspoon.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null || echo present)"
fi

if ! command -v lua >/dev/null 2>&1; then
  say "installing lua (for the test suite)"
  brew install lua
else
  ok "$(lua -v 2>&1 | head -1)"
fi

if [ ! -d /Applications/logioptionsplus.app ]; then
  warn "Logi Options+ is not installed. smart_thumb needs it to turn the thumb"
  warn "button into a keystroke. https://www.logitech.com/software/logi-options-plus.html"
fi

# ------------------------------------------------------------------ symlinks --
say "linking the repo into ~/.hammerspoon"
mkdir -p "$HSDIR"
ln -sfn "$ROOT/hammerspoon/smart_thumb" "$HSDIR/smart_thumb"
ln -sfn "$ROOT/hammerspoon/config.lua"  "$HSDIR/smart_thumb_config.lua"
ok "~/.hammerspoon/smart_thumb            -> $ROOT/hammerspoon/smart_thumb"
ok "~/.hammerspoon/smart_thumb_config.lua -> $ROOT/hammerspoon/config.lua"

# ------------------------------------------------------------------ init.lua --
say "wiring up init.lua"
touch "$INIT"
python3 - "$INIT" "$ROOT/hammerspoon/init_snippet.lua" "$BEGIN" "$END" <<'PY'
import sys, re, pathlib
init, snippet, begin, end = (pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]),
                            sys.argv[3], sys.argv[4])
src = snippet.read_text()
m = re.search(re.escape(begin) + r".*?" + re.escape(end), src, flags=re.S)
block = m.group(0) if m else (begin + "\nsmartThumb = require('smart_thumb')\n"
                              "smartThumb.start(require('smart_thumb_config'))\n" + end)
s = init.read_text()
if re.search(re.escape(begin) + r".*?" + re.escape(end), s, flags=re.S):
    s = re.sub(re.escape(begin) + r".*?" + re.escape(end), block, s, flags=re.S)
    print("  ok existing block updated")
else:
    if s and not s.endswith("\n"):
        s += "\n"
    s += "\n" + block + "\n"
    print("  ok block appended")
init.write_text(s)
PY

# ------------------------------------------------------------------- launch --
say "starting Hammerspoon"
open -g -a Hammerspoon
sleep 3

# --------------------------------------------------------------- hs command --
if ! command -v hs >/dev/null 2>&1; then
  say "installing the hs command line"
  BIN="/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs"
  PREFIX="$(brew --prefix)"
  if [ -x "$BIN" ] && [ -w "$PREFIX/bin" ]; then
    ln -sf "$BIN" "$PREFIX/bin/hs"
    ok "hs -> $PREFIX/bin/hs"
  else
    warn "could not link hs automatically. In the Hammerspoon console run:"
    warn "    hs.ipc.cliInstall('$PREFIX')"
  fi
else
  ok "hs $(command -v hs)"
fi

# -------------------------------------------------------------- permissions --
say "checking permissions"
if command -v hs >/dev/null 2>&1 && hs -t 15 -c "hs.accessibilityState()" 2>/dev/null | grep -qi true; then
  ok "Accessibility granted"
else
  warn "Hammerspoon does NOT have Accessibility permission yet."
  warn "Opening the pane -- tick Hammerspoon, then run ./install.sh again."
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" || true
fi

# ---------------------------------------------------------------- verifying --
say "verifying"
if command -v hs >/dev/null 2>&1; then
  # Scheduled and alarm-bounded: hs.reload() kills the socket the CLI waits
  # on, so an unguarded call hangs forever.
  # Scheduled, because hs.reload() kills the socket the CLI waits on; -t
  # because the CLI's 4s default fails silently when Hammerspoon is busy.
  hs -t 15 -c "hs.timer.doAfter(0.2, function() hs.reload() end)" >/dev/null 2>&1 || true
  sleep 3
  if hs -t 15 -c "smartThumb ~= nil" 2>/dev/null | grep -qi true; then
    ok "smart_thumb is loaded"
    hs -t 15 -c "hs.json.encode(smartThumb.status().trigger)" 2>/dev/null || true
  else
    warn "smart_thumb did not load. Open the Hammerspoon console for the error."
  fi
fi

cat <<'NEXT'

--------------------------------------------------------------------------
Next, the one step that cannot be scripted:

  1. Open Logi Options+ > your MX Master 4 > the thumb button
     (Logitech calls it the Haptic Sense Panel).
  2. Change its action from "Actions Ring" to "Keystroke assignment".
  3. Record:  control + option + command + shift + F13
     If your keyboard cannot produce F13, record anything unused, then run
       tools/capture_trigger.sh
     and paste what it prints into hammerspoon/config.lua.
  4. Press the button. Then:  tools/why.sh

Optional, for haptics in the mouse itself:
  Options+ > Marketplace > install "Haptic Web". smart_thumb finds it on its
  own within five minutes, or immediately on the next reload.

Full walkthrough: docs/SETUP_OPTIONS_PLUS.md
--------------------------------------------------------------------------
NEXT
