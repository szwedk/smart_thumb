# smart_thumb

Makes the thumb button on the Logitech MX Master 4 copy or paste, depending on
what you're doing.

Select some text, press it, it copies. Click into a text box, press it, it
pastes. Get it wrong and press twice to flip it.

macOS only. Runs on Hammerspoon.

## Setup

```bash
git clone https://github.com/szwedk/smart_thumb.git
cd smart_thumb
./install.sh
```

Then:

1. Give Hammerspoon accessibility permission when it asks (System Settings >
   Privacy & Security > Accessibility), then run `./install.sh` again.
2. Open Logi Options+, click the thumb button on the mouse, set it to
   **Keystroke assignment** and record `ctrl + option + cmd + shift + F13`.
3. Press the button.

No F13 on your keyboard? Record any combo you never use, run
`tools/capture_trigger.sh`, and paste what it prints into
`hammerspoon/config.lua`.

Optional: install the Haptic Web plugin from the Options+ marketplace and the
mouse buzzes to confirm what it did. Without it you get a small label next to
the cursor.

## Using it

| | |
|---|---|
| press | copy or paste |
| press twice fast | wrong - undo it and do the other one |
| hold | paste as plain text |

## When it gets it wrong

Press twice. It undoes the paste (or puts your old clipboard back) and does the
other thing.

It remembers. If a rule keeps being wrong in one app it switches that rule off
for that app only, and falls through to something that works. Hitting cmd+Z
right after a bad paste counts as a correction too.

## How it decides

First match wins:

1. Clipboard is empty → copy
2. Password field → paste
3. Accessibility reports a selection → copy
4. You dragged, double-clicked or hit cmd+A in the last few seconds → copy
5. Cursor is in a text field with nothing selected → paste
6. You were typing a moment ago → paste
7. We copied, and you've clicked or switched windows since → paste
8. Still unsure → send cmd+C and watch the clipboard for ~220ms. If it changed
   there was a selection and the copy is done. If not, paste instead.
9. Give up, alternate with whatever it did last in this app

Step 8 is off in VS Code, Cursor, JetBrains, Sublime, Zed and Xcode. Those copy
the whole current line when nothing is selected, so probing there would wipe
your clipboard instead of pasting.

## Why did it do that

```bash
tools/why.sh
```

Prints the rule that fired and what it saw. Same thing under the menubar icon.

```bash
tools/tail_log.sh    # watch decisions live
tools/replay.lua     # score the current rules against your history
tools/test.sh        # run the tests
```

## Privacy

It never reads or saves what's on your clipboard. The log has type names,
lengths and true/false, nothing else. The only network call is to 127.0.0.1 to
buzz the mouse.

## Uninstall

```bash
./install.sh --uninstall
```

Your log and learned settings stay in
`~/Library/Application Support/smart_thumb/`. Delete that folder for a clean
slate.

## More

- [docs/SETUP_OPTIONS_PLUS.md](docs/SETUP_OPTIONS_PLUS.md) - setup detail and troubleshooting
- [docs/APP_QUIRKS.md](docs/APP_QUIRKS.md) - what each app exposes and how it's handled
- [docs/DESIGN.md](docs/DESIGN.md) - how it works inside
