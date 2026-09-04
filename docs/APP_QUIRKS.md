# App quirks

What each app exposes, what we do about it, and which rules are switched off.
Bundle ids verified on this machine with `osascript -e 'id of app "Name"'`.

Rows marked **assumed** come from documented behaviour, not from a live
capture. To confirm one:

```bash
tools/inspect_focus.sh --fixture vscode --case "caret in the editor" \
                       --expect paste --rule R5
```

That writes a real Context snapshot into `tests/fixtures/` and clears the
fixture's `_synthetic` flag.

## Editors that copy the current line

`editor.emptySelectionClipboard` (VS Code, default true) and its equivalents
make Cmd+C with no selection copy the whole line. The probe would read that as
"there was a selection", silently replace your clipboard, and never paste. So
R8 is off in all of them and the ladder falls through to R9.

| app | bundle id | status |
|---|---|---|
| VS Code | `com.microsoft.VSCode` | `noProbe` - **assumed** |
| Cursor | `com.todesktop.230313mzl4w4u92` | `noProbe` - **assumed** |
| Sublime Text | `com.sublimetext.4` / `.3` | `noProbe` - not installed here |
| IntelliJ / PyCharm / WebStorm / CLion | `com.jetbrains.*` | `noProbe` - not installed here |
| Zed | `dev.zed.Zed` | `noProbe` - **assumed** |
| Xcode | `com.apple.dt.Xcode` | `noProbe` - **assumed** |

These lean on R3 (AX reports the selection) and R5 (editable, nothing selected),
both of which VS Code answers well through `AXTextArea`.

## Spreadsheets

There is always a selected cell, so a selection is not a copy signal. R3 only
fires on a genuine multi-cell range, and defers entirely when the cell count
cannot be read - deferring costs one probe, guessing costs your clipboard.

| app | bundle id | status |
|---|---|---|
| Numbers | `com.apple.iWork.Numbers` | `spreadsheet` - **assumed** |
| Excel | `com.microsoft.Excel` | `spreadsheet` - **assumed** |
| Google Sheets | any browser, by window title | `spreadsheet` via title rule |

**Known limitation.** With exactly one cell selected and no recent gesture, the
ladder reaches R8 and the probe copies that cell. So a bare press on a single
selected cell always copies. Select a range, or use the flip.

`ax.lua` looks for `AXSelectedCells`, then `AXSelectedRows`, then
`AXSelectedChildren`. Which of those Numbers actually answers is still to be
confirmed; if none do, R3 defers and the probe decides.

## Canvas editors

No text selection through Accessibility at all - the document is drawn, not laid
out as UI elements. Marked `axBlind`, so R3 and R5 are skipped and the gesture
layer (R4/R6) carries the whole load. This is the case that justifies the
gesture tap existing.

Detected by window title, since they are browser tabs:

| title contains | effect |
|---|---|
| `Google Docs` | `axBlind` |
| `Google Slides` | `axBlind` |
| `Figma` | `axBlind` |
| `Google Sheets` | `spreadsheet` |
| `Excel` | `spreadsheet` |

Title rules only apply to apps marked `browser`, so a TextEdit document called
"notes - Google Docs" is unaffected.

## Browsers

Chromium and WebKit expose partial and inconsistent Accessibility trees: the
same page may or may not answer `AXSelectedText`, and the focused element is
often `AXWebArea`.

The important trap: **`AXWebArea` answers `AXSelectedTextRange`**. Treating
"answers the range" as "is editable" would make R5 fire PASTE on any page you
are reading. `ax.lua` keeps `AXWebArea` in `NEVER_EDITABLE` and prefers
`isAttributeSettable("AXValue")`.

| app | bundle id | status |
|---|---|---|
| Safari | `com.apple.Safari` | `browser` - **assumed** |
| Chrome | `com.google.Chrome` | `browser` - **assumed** |
| Brave / Edge / Arc | see `config.lua` | `browser` - not installed here |

## Electron

Partial trees again. The composer usually answers as `AXTextArea` (so R5 works),
the message transcript usually answers nothing (so R4 or the probe decides).

| app | bundle id | status |
|---|---|---|
| Slack | `com.tinyspeck.slackmacgap` | probe allowed - **assumed** |
| Claude | `com.anthropic.claudefordesktop` | probe allowed - **assumed** |

## Terminals

Almost nothing through AX. The probe is reliable here because a terminal with no
selection copies nothing, and a drag select is caught by R4 anyway.

| app | bundle id | status |
|---|---|---|
| Terminal | `com.apple.Terminal` | probe allowed - **assumed** |
| iTerm2 | `com.googlecode.iterm2` | probe allowed - **assumed** |

## Finder

The interesting case. Selecting a file **is a plain click**, which the gesture
layer records as a *deselect*, and AX reports no text selection. So R4 never
fires and R3 never fires - the ladder reaches R8, Cmd+C copies the file, the
change counter moves, and it reports COPY. Exactly what the probe is for.

| app | bundle id | status |
|---|---|---|
| Finder | `com.apple.finder` | probe allowed - **assumed** |

## Verified on macOS 26.2 / Hammerspoon 1.1.1

* Every Hammerspoon API this code calls exists (checked by reflection).
* Posted events keep their `eventSourceUserData` tag through to a listening
  tap, so our own Cmd+C is reliably ignored by `gestures.lua`.
* The pasteboard change counter increments on every write and never goes
  backwards. The probe depends on this.
* `saveAll` / `restoreAll` round-trips a 30k-character styled clipboard intact,
  keeping both the `string` and `styledText` flavours.
* `isEmpty()` is correct straight after `hs.pasteboard.clearContents()`.
* Context build is 0.2-7ms with Accessibility live, ~17ms on the first build
  after a reload. The first call into `hs.axuielement` costs ~60ms while the
  extension loads, which is why `controller.start` warms it 0.5s after launch.

Two Hammerspoon gotchas:

* `hs -c` has a 4 second default timeout and fails silently when it expires:
  empty output, exit status 0. Every tool here passes `hs -t 15`.
* `hs -c "hs.reload()"` hangs the terminal, because reload tears down the
  socket the CLI is waiting on. `tools/reload.sh` schedules it instead.

## Open questions

Things that still need a human at the keyboard. Each becomes a captured fixture.

1. **Does Options+ deliver a detectable hold?** Decides whether plain paste is
   `hold` or `triple`. Run `tools/capture_trigger.sh` once the button is mapped.
2. **Does a synthetic Cmd+C arrive clean** while Options+'s four modifiers are
   lifting? `actions.whenModifiersClear` waits up to 250ms and warns in the
   console if they never do. Watch for that warning in the first session.
3. **What does Numbers answer for selected cells?** If it answers none of the
   three attributes we try, R3 always defers there.
4. **Does VS Code report `AXTextArea` with a real selection length?** If it
   does, R3 covers it and the missing probe is never noticed.
5. **Google Docs with a selection** - confirm AX really reports nothing, so
   `axBlind` is doing useful work rather than throwing away a live signal.
6. **Does the Haptic Web plugin's TLS certificate validate** under `hs.http`, or
   does it need the curl transport? `feedback.lua` tries HTTP first and falls
   back automatically; `smartThumb.status().feedback.transport` says which won.

## Adding an app

```bash
osascript -e 'id of app "Whatever"'      # get the bundle id
```

Add it to `M.apps` in `hammerspoon/config.lua`:

```lua
['com.example.whatever'] = { name = 'Whatever', noProbe = true },
```

Keys: `noProbe`, `spreadsheet`, `axBlind`, `pastePlain`, `browser`,
`disableRules = { 'R4' }`. Then `tools/reload.sh`, capture a fixture, and add a
row above.
