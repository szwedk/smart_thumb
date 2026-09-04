# Design

## The problem

The press carries no information. The same physical gesture has to mean "copy"
in one moment and "paste" in the next, and the tool has to work out which
without asking. So everything here is about reading the situation *around* the
press.

The obvious version, "send Cmd+C and see whether the clipboard changed", is
rung 8. It fails in enough places that it cannot be rung 1:

* **VS Code, Cursor, JetBrains, Sublime, Zed, Xcode** copy the whole current
  line when nothing is selected (`editor.emptySelectionClipboard`, default
  true). The probe would report "something was copied" and silently replace
  your clipboard instead of pasting into the line you meant to paste into.
* **Spreadsheets** always have a selected cell, so "there is a selection" is
  never a copy signal in Numbers, Excel or Google Sheets.
* **Canvas editors** - Google Docs, Slides, Figma - expose no text selection
  through Accessibility at all.
* **Chromium and Electron** expose partial Accessibility trees; the same page
  may or may not answer `AXSelectedText`.
* **Password fields** must never be probed.

So the design is a ladder of signals, most trustworthy first, and each rung can
be switched off per app when it turns out to be wrong there.

## Signals, and what they cost

| signal | source | cost | trust |
|---|---|---|---|
| what you just did | listen-only event tap | free (already recorded) | high |
| focused element | `hs.axuielement` | 1–20ms, time-boxed to 30ms | high where it answers |
| our own history | in memory | free | high |
| clipboard emptiness | `hs.pasteboard.typesAvailable` | <1ms | absolute |
| the probe | Cmd+C + change counter | up to T (120–400ms) | measures reality |

The gesture tap costs nothing at press time because the information is already
recorded, and it is the only signal that survives in Google Docs, Terminal and
Electron transcripts.

## The ladder

R1 empty clipboard → COPY. Outranks everything: nothing could be pasted.
R2 secure field → PASTE. Never probe, never copy out of a password field.
R3 AX reports a selection → COPY. In a spreadsheet only a multi-cell range counts.
R4 selection gesture within W and nothing deselected since → COPY.
R5 editable element with a zero-length selection → PASTE.
R6 typed within the typing window → PASTE.
R7 we copied, clipboard unchanged, you clicked or switched → PASTE.
R8 probe within T → COPY or PASTE.
R9 alternate with the last action in this app → COPY/PASTE.

Two details worth knowing:

**R5 and the AXWebArea trap.** The obvious reading of "editable" is "anything
that answers `AXSelectedTextRange`". But `AXWebArea` answers it, so that reading
makes R5 fire PASTE on any web page you are merely reading. `ax.lua` keeps a
`NEVER_EDITABLE` set (`AXWebArea`, `AXStaticText`, `AXGroup`, `AXScrollArea`,
tables, rows, cells, windows) and prefers `isAttributeSettable("AXValue")`.
`ax.editableSource` records how it decided, so Why? can show it.

**R3 and spreadsheets.** When the app is a spreadsheet and the selected-cell
count is *unknown*, R3 defers rather than guessing. Deferring costs one probe;
guessing costs a wrong clipboard.

## Gesture layer

Handled in `trigger.lua`, before the ladder:

* **tap** on key release, so a hold is distinguishable.
* **double press** (second within 400ms) flips the previous decision. After a
  paste: Cmd+Z, then copy. After a copy: restore the clipboard that was there
  before, then paste. Recorded as a strong correction.
* **triple press** flips back and pastes plain, when configured that way.
* **hold** (500ms) pastes as plain text - "Paste and Match Style" from the app's
  Edit menu when it has it, otherwise a temporary plain-text pasteboard swap.

Modifiers are not used as overrides. The Options+ recorder
captures whatever you press, so a modifier held as an override could become part
of the trigger itself; and any modifier still held when we post Cmd+C has to be
dealt with anyway.

## Two hardware gotchas

**Options+ sends a chord.** The trigger arrives as ⌃⌥⌘⇧+F13, and those four
modifiers may still be physically down when our handler runs. macOS merges live
modifier state into posted events, so a naive Cmd+C becomes ⌃⌥⌘⇧+C. Every send
goes through `actions.whenModifiersClear()`, which polls every 10ms for up to
250ms and warns if they never lift.

**Our own keystrokes must not feed back.** Every event we post is stamped with
`gestures.TAG` on `eventSourceUserData`, and the gesture tap skips tagged
events. Without this, the probe's Cmd+C would be recorded as "you typed", R6
would fire on the next press, and the tool would teach itself nonsense.

## Learning

Deterministic, per app, and readable. It only ever does three things:

1. **Switches a rule off.** Trust is `1 − (wrong+1)/(fired+2)` (add-one
   smoothing). Below 0.7 after at least 8 firings, the rule is disabled *for
   that app* and the ladder falls through. A flip-back removes the penalty
   again, so an accidental double-press does not poison a rule.
2. **Learns W**, the selection window, from the observed delay between a
   selection gesture and a press on uncorrected decisions: p90 + 500ms, clamped
   to 1.5–8s. A sample only counts once the decision has survived the correction
   window without being flipped.
3. **Learns T**, the probe timeout, from observed copy latencies: p95 + 40ms,
   clamped to 120–400ms, plus 60ms per late-copy anomaly (capped at +200ms).

A "late copy" is a clipboard change within 300ms *after* we decided to paste -
the probe's Cmd+C landed after the timeout. It is logged as an anomaly and
raises T for that app.

Learned state overlays config; it never replaces it. Delete `learned.json` and
you are back to the shipped behaviour exactly.

Rolling windows cap at 60 samples per app, so old habits fade.

There is no model. A per-app logistic regression over the same features is a
possible later phase, but it only takes over from the ladder once it has 50+
labelled samples and beats it in replay.

## Replay

`decisions.jsonl` records enough to rebuild the Context and re-run the ladder.
`tools/replay.lua` scores every record against today's rules and reports
accuracy per app and per rule. Ground truth is the correction when one exists,
otherwise the action we took.

Records that now fall through to the probe are counted separately rather than
scored: the probe measures reality, so it cannot be "wrong" about whether there
was a selection - only about how long it waited.

`replay_test.lua` round-trips every fixture through encode → log line →
rebuild → decide and asserts the rule and action survive, so the log format
stays usable as the feature set changes.

## Latency budget

Target: under 30ms from press to action, excluding the probe.

| step | typical | cap |
|---|---|---|
| frontmost app + bundle id | <1ms | - |
| window title (browsers only) | 1–3ms | - |
| clipboard types + change count | <1ms | - |
| gesture snapshot | <0.1ms | - |
| Accessibility snapshot | 1–20ms | 30ms, enforced by `setTimeout` |
| ladder walk | <0.1ms | - |
| probe, when reached | - | T, 120–400ms |

Every press logs `contextMs` and `totalMs`, so the budget is measured rather
than assumed. Nothing blocks: the probe and the modifier wait both poll on
`hs.timer`, never on a sleep, so the event taps keep running.

macOS disables an event tap whose callback runs long. A watchdog re-enables both
taps every 5 seconds.

## Why Hammerspoon

It already exposes every primitive this needs - Accessibility, the pasteboard
change counter, listen-only event taps, synthetic keystrokes, menubar, HTTP -
it reloads in place, and its `hs` command line lets you inspect the live system
while a different app is focused. That last one turns the hardest part, learning
each app's quirks, into a fast loop: focus the app, run
`tools/inspect_focus.sh`, and read what AX actually says.

The decision logic is pure Lua with no Hammerspoon dependency, so it is
unit-testable with plain `lua` and replayable against the log. A Swift menu bar
app would only make sense to ship this to other people.
