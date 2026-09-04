-- Each rung of the ladder in isolation.
local H = require('helpers')
local engine, rules = H.engine, H.rules

T.suiteName('rules')

local function decide(o) return engine.decide(H.ctx(o)) end

-- R1 ------------------------------------------------------------------------
T.test('R1 fires when the clipboard is empty', function()
  local d = decide({ clipboard = { empty = true, types = {} } })
  T.eq(d.rule, 'R1'); T.eq(d.action, 'copy')
end)

T.test('R1 outranks a selection: an empty clipboard means copy either way', function()
  local d = decide({ clipboard = { empty = true, types = {} },
                     ax = { ok = true, role = 'AXTextArea', editable = true, selectionLength = 9 } })
  T.eq(d.rule, 'R1')
end)

-- R2 ------------------------------------------------------------------------
T.test('R2 pastes into a secure field', function()
  local d = decide({ ax = { ok = true, role = 'AXTextField', subrole = 'AXSecureTextField',
                            secure = true, editable = true, selectionLength = 0 } })
  T.eq(d.rule, 'R2'); T.eq(d.action, 'paste')
end)

T.test('R8 refuses to probe a secure field even if R2 were switched off', function()
  local ctx = H.ctx({ ax = { ok = true, secure = true, editable = false } })
  ctx.settings.disabledRules = { R2 = true }
  local d = engine.decide(ctx)
  T.ok(d.rule ~= 'R8', 'the probe must never run in a password field')
end)

-- R3 ------------------------------------------------------------------------
T.test('R3 copies when AX reports a selection', function()
  local d = decide({ ax = { ok = true, role = 'AXTextArea', editable = true, selectionLength = 12 } })
  T.eq(d.rule, 'R3'); T.eq(d.action, 'copy')
end)

T.test('R3 ignores a zero-length selection', function()
  local d = decide({ ax = { ok = true, role = 'AXStaticText', editable = false, selectionLength = 0 } })
  T.ok(d.rule ~= 'R3')
end)

T.test('R3 does not trust AX when ax.ok is false', function()
  local d = decide({ ax = { ok = false, selectionLength = 40 } })
  T.ok(d.rule ~= 'R3', 'selectionLength must be ignored when the snapshot failed')
end)

-- R3, spreadsheets ----------------------------------------------------------
T.test('R3 defers on a single selected cell in a spreadsheet', function()
  local settings = H.settings('com.apple.iWork.Numbers')
  local d = engine.decide(H.ctx({ settings = settings,
    ax = { ok = true, role = 'AXTable', editable = false,
           selectionLength = 6, selectedCellCount = 1 } }))
  T.ok(d.rule ~= 'R3', 'one selected cell is not a copy signal')
end)

T.test('R3 copies a multi-cell range in a spreadsheet', function()
  local settings = H.settings('com.apple.iWork.Numbers')
  local d = engine.decide(H.ctx({ settings = settings,
    ax = { ok = true, role = 'AXTable', editable = false,
           selectionLength = 20, selectedCellCount = 6 } }))
  T.eq(d.rule, 'R3'); T.eq(d.action, 'copy')
end)

T.test('R3 defers when the cell count is unknown in a spreadsheet', function()
  local settings = H.settings('com.apple.iWork.Numbers')
  local d = engine.decide(H.ctx({ settings = settings,
    ax = { ok = true, role = 'AXTable', editable = false, selectionLength = 6 } }))
  T.ok(d.rule ~= 'R3')
end)

-- R4 ------------------------------------------------------------------------
T.test('R4 copies after a recent drag select', function()
  local d = decide({ gestures = { sinceSelectionMs = 900, selectionKind = 'drag' } })
  T.eq(d.rule, 'R4'); T.eq(d.action, 'copy')
end)

T.test('R4 expires outside the window', function()
  local d = decide({ gestures = { sinceSelectionMs = 9000, selectionKind = 'drag' } })
  T.ok(d.rule ~= 'R4')
end)

T.test('R4 is cancelled by a click after the selection', function()
  local d = decide({ gestures = { sinceSelectionMs = 900, selectionKind = 'drag',
                                  clickAfterSelection = true } })
  T.ok(d.rule ~= 'R4', 'a plain click deselects')
end)

T.test('R4 is cancelled by typing after the selection', function()
  local d = decide({ gestures = { sinceSelectionMs = 900, selectionKind = 'drag',
                                  typingAfterSelection = true } })
  T.ok(d.rule ~= 'R4')
end)

T.test('R4 honours a widened learned window', function()
  local ctx = H.ctx({ gestures = { sinceSelectionMs = 6000, selectionKind = 'drag' } })
  ctx.settings.selectionWindowMs = 7000
  T.eq(engine.decide(ctx).rule, 'R4')
end)

-- R5 ------------------------------------------------------------------------
T.test('R5 pastes into an editable element with no selection', function()
  local d = decide({ ax = { ok = true, role = 'AXTextField', editable = true, selectionLength = 0 } })
  T.eq(d.rule, 'R5'); T.eq(d.action, 'paste')
end)

T.test('R5 does not fire on a web area (the AXWebArea trap)', function()
  local d = decide({ ax = { ok = true, role = 'AXWebArea', editable = false, selectionLength = 0 } })
  T.ok(d.rule ~= 'R5', 'a page you are merely reading is not a paste target')
end)

T.test('R5 does not fire when the selection length is unknown', function()
  local d = decide({ ax = { ok = true, role = 'AXTextField', editable = true } })
  T.ok(d.rule ~= 'R5')
end)

-- R6 ------------------------------------------------------------------------
T.test('R6 pastes after recent typing', function()
  local d = decide({ gestures = { sinceTypingMs = 500 } })
  T.eq(d.rule, 'R6'); T.eq(d.action, 'paste')
end)

T.test('R6 expires after the typing window', function()
  local d = decide({ gestures = { sinceTypingMs = 5000 } })
  T.ok(d.rule ~= 'R6')
end)

-- R7 ------------------------------------------------------------------------
T.test('R7 pastes after our copy plus a click', function()
  local d = decide({ history = { lastAction = 'copy', sinceLastActionMs = 2000,
                                 clipboardChangedSince = false, interactionSince = true } })
  T.eq(d.rule, 'R7'); T.eq(d.action, 'paste')
end)

T.test('R7 stands down when the clipboard changed since our copy', function()
  local d = decide({ history = { lastAction = 'copy', clipboardChangedSince = true,
                                 interactionSince = true } })
  T.ok(d.rule ~= 'R7')
end)

T.test('R7 stands down when you have not moved since the copy', function()
  local d = decide({ history = { lastAction = 'copy', clipboardChangedSince = false,
                                 interactionSince = false } })
  T.ok(d.rule ~= 'R7')
end)

-- R8 ------------------------------------------------------------------------
T.test('R8 probes when nothing else knows', function()
  local d = decide({})
  T.eq(d.rule, 'R8'); T.eq(d.action, 'probe')
end)

T.test('R8 is skipped in a no-probe app', function()
  local settings = H.settings('com.microsoft.VSCode')
  T.eq(settings.probeAllowed, false)
  local d = engine.decide(H.ctx({ settings = settings }))
  T.ok(d.rule ~= 'R8', 'VS Code copies the current line on an empty selection')
end)

-- R9 ------------------------------------------------------------------------
T.test('R9 starts with copy', function()
  local settings = H.settings('com.microsoft.VSCode')
  local d = engine.decide(H.ctx({ settings = settings, history = {} }))
  T.eq(d.rule, 'R9'); T.eq(d.action, 'copy')
end)

T.test('R9 alternates away from the last action', function()
  local settings = H.settings('com.microsoft.VSCode')
  local d = engine.decide(H.ctx({ settings = settings, history = { lastAction = 'copy' } }))
  T.eq(d.rule, 'R9'); T.eq(d.action, 'paste')
end)

-- ordering ------------------------------------------------------------------
T.test('the ladder is in the documented order', function()
  local ids = {}
  for _, r in ipairs(rules.ladder) do ids[#ids + 1] = r.id end
  T.eq(table.concat(ids, ','), 'R1,R2,R3,R4,R5,R6,R7,R8,R9')
end)

T.test('every rule has an id, a name and a describe', function()
  for _, r in ipairs(rules.ladder) do
    T.ok(r.id and r.name and r.describe and r.check, 'rule is incomplete: ' .. tostring(r.id))
  end
end)

-- Cross-app gestures ---------------------------------------------------------
-- A gesture in one app must not count in the next. Select in Safari, switch to
-- Slack, press: without this R4 copies instead of pasting.

T.test('R4 ignores a selection gesture made in another app', function()
  local ctx = H.ctx({
    app = { bundleID = 'com.tinyspeck.slackmacgap', name = 'Slack' },
    gestures = { sinceSelectionMs = 2000, selectionKind = 'drag',
                 selectionApp = 'com.apple.Safari' },
  })
  local d = engine.decide(ctx)
  T.ok(d.rule ~= 'R4', 'a Safari selection is not a copy signal in Slack')
  local r4
  for _, t in ipairs(d.trace) do if t.rule == 'R4' then r4 = t end end
  T.ok(r4.why and r4.why:find('another app'), 'the reason should say so: ' .. tostring(r4.why))
end)

T.test('R4 still fires for a selection made in the SAME app', function()
  local d = engine.decide(H.ctx({
    app = { bundleID = 'com.apple.Safari', name = 'Safari' },
    gestures = { sinceSelectionMs = 2000, selectionKind = 'drag',
                 selectionApp = 'com.apple.Safari' },
  }))
  T.eq(d.rule, 'R4'); T.eq(d.action, 'copy')
end)

T.test('R4 still fires when the gesture app is unknown', function()
  -- Backwards compatible: old log records carry no selectionApp.
  local d = engine.decide(H.ctx({
    app = { bundleID = 'com.apple.Safari', name = 'Safari' },
    gestures = { sinceSelectionMs = 2000, selectionKind = 'drag' },
  }))
  T.eq(d.rule, 'R4')
end)

T.test('R6 ignores typing that happened in another app', function()
  local d = engine.decide(H.ctx({
    app = { bundleID = 'com.tinyspeck.slackmacgap', name = 'Slack' },
    gestures = { sinceTypingMs = 500, typingApp = 'com.apple.Terminal' },
  }))
  T.ok(d.rule ~= 'R6')
end)

T.test('the full journey: select in Safari, switch to Slack, press', function()
  -- Exactly acceptance test 3. Before the app-scope guard this returned COPY.
  local settings = H.settings('com.tinyspeck.slackmacgap')
  local d = engine.decide({
    app = { bundleID = 'com.tinyspeck.slackmacgap', name = 'Slack' },
    profile = { bundleID = 'com.tinyspeck.slackmacgap' },
    ax = { ok = true, role = 'AXTextArea', editable = true, selectionLength = 0 },
    clipboard = { empty = false, types = { 'string' } },
    gestures = { sinceSelectionMs = 2400, selectionKind = 'drag',
                 selectionApp = 'com.apple.Safari' },
    history = { lastAction = 'copy', clipboardChangedSince = false, interactionSince = true },
    settings = settings,
  })
  T.eq(d.action, 'paste', 'it must paste into the Slack composer, not re-copy')
end)
