-- Ladder mechanics, plus every app fixture.
local H = require('helpers')
local engine = H.engine

T.suiteName('engine')

T.test('a decision always carries a rule, a reason and a trace', function()
  local d = engine.decide(H.ctx({}))
  T.ok(d.action and d.rule and d.reason and d.trace and d.features)
  T.ok(#d.trace > 0)
end)

T.test('the trace records every rung it walked past', function()
  local d = engine.decide(H.ctx({ gestures = { sinceTypingMs = 300 } }))
  T.eq(d.rule, 'R6')
  local seen = {}
  for _, t in ipairs(d.trace) do seen[t.rule] = t.result end
  T.eq(seen.R1, 'pass'); T.eq(seen.R5, 'pass'); T.eq(seen.R6, 'paste')
  T.isNil(seen.R7, 'the walk must stop at the rule that fired')
end)

T.test('a disabled rule is skipped and marked as such', function()
  local ctx = H.ctx({ ax = { ok = true, role = 'AXTextArea', editable = true, selectionLength = 5 } })
  ctx.settings.disabledRules = { R3 = true }
  local d = engine.decide(ctx)
  T.ok(d.rule ~= 'R3')
  local r3
  for _, t in ipairs(d.trace) do if t.rule == 'R3' then r3 = t end end
  T.eq(r3.result, 'disabled')
end)

T.test('disabling every rule still yields an action rather than nothing', function()
  local ctx = H.ctx({})
  ctx.settings.disabledRules = { R1=true,R2=true,R3=true,R4=true,R5=true,R6=true,R7=true,R8=true,R9=true }
  local d = engine.decide(ctx)
  T.eq(d.action, 'copy'); T.eq(d.rule, 'R0'); T.ok(d.confidence < 0.2)
end)

T.test('a rule that throws is trapped and the ladder carries on', function()
  local ladder = {
    { id = 'BOOM', name = 'explodes', describe = 'x', check = function() error('kaboom') end },
    { id = 'R9', name = 'alternate', describe = 'x', check = function() return 'copy', 'ok', 0.4 end },
  }
  local d = engine.decide(H.ctx({}), ladder)
  T.eq(d.rule, 'R9')
  T.eq(d.trace[1].result, 'error')
end)

T.test('features never carry clipboard contents', function()
  local d = engine.decide(H.ctx({ clipboard = { empty = false, types = { 'string', 'URL' } } }))
  local blob = require('json').encode(d.features)
  T.ok(blob:find('string', 1, true), 'type names are fine')
  for k in pairs(d.features) do
    T.ok(not tostring(k):find('content'), 'no content field may exist: ' .. k)
    T.ok(not tostring(k):find('text') or k == 'ax_selection_length', 'no raw text field: ' .. k)
  end
end)

T.test('explain() renders the full walk', function()
  local s = engine.explain(engine.decide(H.ctx({})))
  T.ok(s:find('PROBE'), 'action shown')
  T.ok(s:find('R1'), 'walked rules shown')
end)

-- ------------------------------------------------------------- fixtures ---

T.suiteName('fixtures (nine apps)')

local names = T.fixtureNames()
T.test('all nine app fixtures are present', function()
  T.eq(#names, 9, 'expected nine fixture files, found ' .. #names .. ': ' .. table.concat(names, ','))
end)

for _, name in ipairs(names) do
  local doc = T.fixture(name)
  for _, case in ipairs(doc.cases) do
    T.test(('%s / %s'):format(name, case.name), function()
      local ctx = H.ctxFromCase(doc, case)
      local d = engine.decide(ctx)
      T.eq(d.action, case.expect,
        ('%s / %s expected %s but the ladder said %s via %s (%s)')
          :format(name, case.name, case.expect, d.action, d.rule, d.reason))
      T.eq(d.rule, case.expectRule,
        ('%s / %s expected rule %s but %s fired (%s)')
          :format(name, case.name, case.expectRule, d.rule, d.reason))
    end)
  end
end

T.suiteName('app profiles')

T.test('VS Code is a no-probe app', function()
  local s = H.settings('com.microsoft.VSCode')
  T.eq(s.probeAllowed, false)
end)

T.test('Numbers is a spreadsheet', function()
  T.eq(H.settings('com.apple.iWork.Numbers').isSpreadsheet, true)
end)

T.test('a Google Sheets tab in Chrome becomes a spreadsheet', function()
  local s, p = H.settings('com.google.Chrome', 'Q3 model - Google Sheets')
  T.eq(s.isSpreadsheet, true)
  T.ok(p.titleRule, 'the reason should be recorded for Why?')
end)

T.test('a Google Docs tab in Chrome becomes AX-blind', function()
  local _, p = H.settings('com.google.Chrome', 'Notes - Google Docs')
  T.eq(p.axBlind, true)
end)

T.test('a plain Chrome tab is neither', function()
  local s, p = H.settings('com.google.Chrome', 'Hacker News')
  T.eq(s.isSpreadsheet, false); T.eq(p.axBlind, false); T.eq(s.probeAllowed, true)
end)

T.test('title rules do not apply to non-browsers', function()
  local _, p = H.settings('com.apple.TextEdit', 'shopping list - Google Docs')
  T.eq(p.axBlind, false, 'a TextEdit document merely named that is not a canvas editor')
end)

T.test('an unknown app gets safe defaults', function()
  local s = H.settings('com.example.whatever')
  T.eq(s.probeAllowed, true); T.eq(s.isSpreadsheet, false)
end)

-- Real timings are floats (absoluteTime()/1e6). Lua 5.4's "%d" is fine with
-- 900.0 but throws on 900.4, and engine.decide pcalls each rule, so that crash
-- turns into a silent "pass" and the wrong action. Replay every fixture with
-- fractional timings so it can't come back.

T.suiteName('fractional timings (the floats production actually supplies)')

local FRACTION = 0.37
local TIMING_KEYS = {
  'sinceSelectionMs', 'sinceClickMs', 'sinceTypingMs', 'sinceFocusChangeMs',
  'sinceLastActionMs',
}

local function fractionalise(tbl)
  if type(tbl) ~= 'table' then return tbl end
  local out = {}
  for k, v in pairs(tbl) do out[k] = v end
  for _, key in ipairs(TIMING_KEYS) do
    if type(out[key]) == 'number' then out[key] = out[key] + FRACTION end
  end
  return out
end

for _, name in ipairs(T.fixtureNames()) do
  local doc = T.fixture(name)
  for _, case in ipairs(doc.cases) do
    T.test(('%s / %s survives fractional timings'):format(name, case.name), function()
      local ctx = H.ctxFromCase(doc, case)
      ctx.gestures = fractionalise(ctx.gestures)
      ctx.history  = fractionalise(ctx.history)
      ctx.settings.selectionWindowMs = ctx.settings.selectionWindowMs + FRACTION
      ctx.settings.probeTimeoutMs    = ctx.settings.probeTimeoutMs + FRACTION
      local d = engine.decide(ctx)
      T.isNil(d.ruleError, ('a rule threw on fractional input: %s'):format(tostring(d.ruleError)))
      T.eq(d.action, case.expect, ('%s / %s: fractional timings changed the action')
        :format(name, case.name))
      T.eq(d.rule, case.expectRule, ('%s / %s: fractional timings changed the rule')
        :format(name, case.name))
    end)
  end
end

T.test('every rule can render its reason from fractional values', function()
  -- Force each rung to fire in turn and build its reason string.
  local cases = {
    { rule = 'R1', ctx = { clipboard = { empty = true, types = {} } } },
    { rule = 'R2', ctx = { ax = { ok = true, secure = true } } },
    { rule = 'R3', ctx = { ax = { ok = true, role = 'AXTextArea', editable = true,
                                  selectionLength = 12.6 } } },
    { rule = 'R4', ctx = { gestures = { sinceSelectionMs = 900.41, selectionKind = 'drag' } } },
    { rule = 'R5', ctx = { ax = { ok = true, role = 'AXTextField', editable = true,
                                  selectionLength = 0 } } },
    { rule = 'R6', ctx = { gestures = { sinceTypingMs = 512.83 } } },
    { rule = 'R7', ctx = { history = { lastAction = 'copy', sinceLastActionMs = 1200.5,
                                       clipboardChangedSince = false, interactionSince = true } } },
    { rule = 'R8', ctx = {} },
  }
  for _, c in ipairs(cases) do
    local ctx = H.ctx(c.ctx)
    ctx.settings.selectionWindowMs = 4000.7
    ctx.settings.probeTimeoutMs = 220.9
    local d = engine.decide(ctx)
    T.isNil(d.ruleError, ('%s threw while rendering its reason: %s')
      :format(c.rule, tostring(d.ruleError)))
    T.eq(d.rule, c.rule, ('expected %s to fire'):format(c.rule))
    T.ok(type(d.reason) == 'string' and #d.reason > 0, c.rule .. ' produced no reason')
  end
end)

T.test('R4 rejecting a stale gesture also renders from fractional values', function()
  -- The rejection path has its own format string, on a different line.
  local ctx = H.ctx({ gestures = { sinceSelectionMs = 9000.44, selectionKind = 'drag' } })
  ctx.settings.selectionWindowMs = 4000.7
  local d = engine.decide(ctx)
  T.isNil(d.ruleError)
  local r4
  for _, t in ipairs(d.trace) do if t.rule == 'R4' then r4 = t end end
  T.eq(r4.result, 'pass')
  T.ok(r4.why and r4.why:find('9000'), 'the rejection reason should say how stale it was')
end)

T.test('a spreadsheet range renders its cell count from a float', function()
  local settings = H.settings('com.apple.iWork.Numbers')
  local d = engine.decide(H.ctx({ settings = settings,
    ax = { ok = true, role = 'AXTable', selectionLength = 20.5, selectedCellCount = 6.0 } }))
  T.isNil(d.ruleError)
  T.eq(d.rule, 'R3')
end)

T.suiteName('config defaults')

T.test('cfg.defaultApp is the baseline for an app with no entry', function()
  local cfg = {}
  for k, v in pairs(H.config) do cfg[k] = v end
  cfg.defaultApp = { noProbe = true }
  local s = H.settings('com.example.unlisted', nil, nil, cfg)
  T.eq(s.probeAllowed, false, 'defaultApp must actually be consulted')
end)

T.test('cfg.defaultApp fills in keys a listed app does not set', function()
  -- Key-level, not entry-level: this is what makes "do not probe anywhere
  -- unless I say otherwise" a one-line change. TextEdit is listed, but only
  -- for its name, so it inherits noProbe from the default.
  local cfg = {}
  for k, v in pairs(H.config) do cfg[k] = v end
  cfg.defaultApp = { noProbe = true }
  T.eq(H.settings('com.apple.TextEdit', nil, nil, cfg).probeAllowed, false)
end)

T.test('an app that sets a key explicitly wins over cfg.defaultApp', function()
  local cfg = {}
  for k, v in pairs(H.config) do cfg[k] = v end
  cfg.defaultApp = { noProbe = true }
  cfg.apps = { ['com.example.probeme'] = { name = 'ProbeMe', noProbe = false } }
  T.eq(H.settings('com.example.probeme', nil, nil, cfg).probeAllowed, true,
    'an explicit false must beat the default true')
end)

T.test('the shipped defaultApp changes nothing (all false)', function()
  T.eq(H.settings('com.example.unlisted').probeAllowed, true)
  T.eq(H.settings('com.example.unlisted').isSpreadsheet, false)
end)

T.test('an AX-blind app reports secure as false, not nil', function()
  -- R8 reads ctx.ax.secure to refuse probing a password field. A nil there
  -- leaves that guard unreachable in every canvas-editor app.
  local ax = require('smart_thumb.ax')
  local snap = ax.snapshot({ axBlind = true })
  T.eq(snap.ok, false)
  T.eq(snap.secure, false, 'must be an explicit false')
end)
