# Setup: Options+, permissions, haptics

Three things have to be true before the button does anything: Options+ must send
a keystroke, Hammerspoon must be allowed to see it, and (optionally) the Haptic
Web plugin must be running for the mouse to buzz.

## 1. Map the thumb button

Logitech calls it the **Haptic Sense Panel**. Out of the box it opens the
**Actions Ring** and buzzes. "Show Actions Ring" is just an action assigned to a
customisable button, so it can be replaced with anything else - including a
plain keystroke.

1. Open **Logi Options+**.
2. Pick your **MX Master 4**.
3. Click the thumb panel in the picture of the mouse.
4. Change its action to **Keystroke assignment**.
5. Record **control + option + command + shift + F13**.
6. Apply.

Four modifiers make a collision with an app shortcut essentially impossible, and
`smart_thumb` consumes the keystroke, so no app ever sees it.

**Press sensitivity** (Light / Medium / Hard / Firm) is a separate Options+
setting on the same page. Whatever feels right is fine; it does not affect
anything here.

### If your keyboard cannot produce F13

The Options+ recorder captures a real key press, so you can only record keys
your keyboard can actually emit. Apple full-size keyboards have F13–F19; most
Logitech and laptop keyboards stop at F12.

Record anything you never use, then:

```bash
tools/capture_trigger.sh
```

Press the thumb button while it runs. It prints exactly what Options+ sent and
the `M.trigger = { ... }` line to paste into `hammerspoon/config.lua`. Then:

```bash
tools/reload.sh
```

A good alternative is Hyper + a letter you never press: `⌃⌥⌘⇧+P`.

### Does a *hold* survive the trip?

Unknown until measured on your machine, and it decides which gesture pastes
plain text. `tools/capture_trigger.sh` answers it: hold the button for a full
second while it records.

* **Autorepeat events, or a down/up pair more than ~120ms apart** → hold works.
  Keep `M.gestures.pastePlain = 'hold'`.
* **A single down/up pair a few milliseconds apart, no matter how long you
  hold** → Options+ sends one instantaneous keystroke and hold cannot be
  detected. Set `M.gestures.pastePlain = 'triple'` in `hammerspoon/config.lua`
  and use three quick presses for plain paste.

The menubar shows the same verdict once you have pressed a few times
("hold detectable" / "hold not seen yet").

## 2. Permissions

Hammerspoon needs **Accessibility**, and macOS may also ask for **Input
Monitoring**.

System Settings → Privacy & Security → **Accessibility** → enable Hammerspoon.
Then System Settings → Privacy & Security → **Input Monitoring** → enable
Hammerspoon if it appears there.

Check it:

```bash
hs -c "hs.accessibilityState()"     # must print true
```

`false` means the event taps are dead and nothing will work. Without
Accessibility, `smart_thumb` still loads and the menubar still appears, which
makes this an easy thing to miss.

After granting it, run `./install.sh` again (or `tools/reload.sh`).

## 3. Haptics (optional)

Logitech's public route to the motor is a plugin loaded by Options+, not an API
for standalone programs. The **Haptic Web** plugin bridges the gap: it runs a
local HTTPS server that anything on the machine can POST to.

1. Options+ → **Marketplace** → search **Haptic Web** → install.
2. Check it:

```bash
curl -sk https://local.jmw.nz:41443/waveforms
```

That hostname resolves to 127.0.0.1; the request never leaves the machine. The
plugin caches its TLS certificate locally and refreshes it daily.

`smart_thumb` health-checks the server at startup and every five minutes, and
falls back to an on-screen tag near the pointer when it is not there. Nothing
breaks and nothing complains.

Which waveform means what is in `hammerspoon/config.lua`:

```lua
copy        = 'sharp_state_change'
paste       = 'completed'
paste_plain = 'damp_collision'
none        = 'knock'
flip        = 'damp_state_change'
```

The plugin's own list: `sharp_collision`, `sharp_state_change`, `knock`,
`damp_collision`, `mad`, `ringing`, `subtle_collision`, `completed`, `jingle`,
`damp_state_change`, `firework`, `happy_alert`, `wave`, `angry_alert`, `square`.
Once the server is up, the menubar reports how many it actually offers, and
`hs -c "hs.json.encode(smartThumb.status().feedback)"` shows the live state.

## 4. Check it works

```bash
tools/press.sh          # fires a tap without touching the mouse
tools/why.sh            # what it decided, and why
tools/tail_log.sh       # follow presses live
```

Then the real test: select some text, press the button, click into a field
somewhere else, press again.

## Troubleshooting

**Nothing happens at all.** `hs -c "hs.accessibilityState()"` - if false, that is
your answer. If true, `tools/capture_trigger.sh` and check the button is
actually sending the keystroke in `config.lua`.

**The keystroke reaches other apps.** The trigger tap consumes it, so this means
the tap is not matching. Compare `capture_trigger.sh` output against
`M.trigger`, especially the modifier list.

**It copies when it should paste in one specific app.** Correct it with a
double-press a few times. After 8 firings the misfiring rule drops below trust
0.7 and switches itself off there. `tools/why.sh` shows which rule is
responsible; `hs -c "hs.json.encode(smartThumb.report())"` shows the per-rule
scoreboard.

**It copies a whole line instead of pasting** in an editor. That app needs
`noProbe = true` in `config.lua`. Add its bundle id (`osascript -e 'id of app
"Name"'`) and reload.

**Everything went quiet after a slow moment.** macOS disables event taps whose
callback runs long. The watchdog re-enables them within 5 seconds; the
Hammerspoon console logs it when it happens.
