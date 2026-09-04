-- The regression check for rule edits.
local H = require('helpers')
local replay = require('smart_thumb.replay')
local json = require('json')

T.suiteName('replay')

local function record(o)
  local r = {
    kind = 'decision', id = o.id or 'x-1', app = o.app or 'com.apple.TextEdit',
    appName = o.appName or 'TextEdit', rule = o.rule or 'R3', action = o.action or 'copy',
    features = o.features or {}, settings = o.settings or {
      selectionWindowMs = 4000, probeTimeoutMs = 220, probeAllowed = true, spreadsheet = false },
  }
  if o.correction then r.correction = o.correction end
  return r
end

T.test('a recorded context round-trips back into a Context', function()
  local ctx = replay.rebuildContext(record({
    features = { ax_ok = true, ax_role = 'AXTextArea', ax_editable = true,
                 ax_selection_length = 12, clip_empty = false },
  }))
  T.eq(ctx.ax.role, 'AXTextArea')
  T.eq(ctx.ax.selectionLength, 12)
  T.eq(ctx.settings.probeTimeoutMs, 220)
end)

T.test('a decision the ladder still agrees with scores as agree', function()
  local rep = replay.run({ record({
    action = 'copy',
    features = { ax_ok = true, ax_role = 'AXTextArea', ax_editable = true,
                 ax_selection_length = 12, clip_empty = false },
  }) })
  T.eq(rep.agree, 1); T.eq(rep.disagree, 0)
  T.near(rep.accuracy, 1.0, 1e-9)
end)

T.test('a correction becomes the ground truth', function()
  -- We pasted; you flipped it to copy. The ladder now says copy, so it agrees
  -- with your correction, not with what we originally did.
  local rep = replay.run({ record({
    action = 'paste', rule = 'R6',
    correction = { label = 'copy' },
    features = { ax_ok = true, ax_role = 'AXTextArea', ax_editable = true,
                 ax_selection_length = 30, clip_empty = false, since_typing_ms = 300 },
  }) })
  T.eq(rep.agree, 1, 'the ladder now reaches R3 and copies, matching the correction')
end)

T.test('a correction logged as a separate line is joined by ref', function()
  local d = record({ id = 'join-1', action = 'paste', rule = 'R6',
    features = { ax_ok = true, ax_role = 'AXTextArea', ax_editable = true,
                 ax_selection_length = 30, clip_empty = false, since_typing_ms = 300 } })
  local c = { kind = 'correction', ref = 'join-1', label = 'copy', source = 'double-press' }
  local rep = replay.run({ d, c })
  T.eq(rep.agree, 1)
end)

T.test('a record the ladder now decides differently is a disagreement', function()
  local rep = replay.run({ record({
    action = 'copy', rule = 'R4',
    features = { ax_ok = true, ax_role = 'AXTextField', ax_editable = true,
                 ax_selection_length = 0, clip_empty = false },
  }) })
  T.eq(rep.disagree, 1)
  T.eq(rep.disagreements[1].nowAction, 'paste')
  T.eq(rep.disagreements[1].nowRule, 'R5')
end)

T.test('records that now fall through to the probe are counted separately', function()
  local rep = replay.run({ record({ action = 'copy', rule = 'R8', features = { clip_empty = false } }) })
  T.eq(rep.deferred, 1)
  T.eq(rep.agree, 0); T.eq(rep.disagree, 0)
  T.isNil(rep.accuracy, 'a probe-only log has no decidable records')
end)

T.test('paste_plain, none and flips are skipped, not scored', function()
  local rep = replay.run({
    record({ action = 'paste_plain', rule = 'R0h' }),
    record({ action = 'none', rule = 'R1' }),
  })
  T.eq(rep.skipped, 2); T.eq(rep.total, 0)
end)

T.test('per-app and per-rule buckets add up', function()
  local rep = replay.run({
    record({ id='a1', appName = 'TextEdit', action = 'copy',
             features = { ax_ok = true, ax_role='AXTextArea', ax_editable=true,
                          ax_selection_length = 5, clip_empty=false } }),
    record({ id='a2', appName = 'TextEdit', action = 'paste',
             features = { ax_ok = true, ax_role='AXTextField', ax_editable=true,
                          ax_selection_length = 0, clip_empty=false } }),
    record({ id='b1', appName = 'Safari', action = 'copy',
             features = { clip_empty = true } }),
  })
  T.eq(rep.byApp.TextEdit.total, 2)
  T.eq(rep.byApp.TextEdit.agree, 2)
  T.eq(rep.byApp.Safari.agree, 1)
  T.eq(rep.byRule.R3.total, 1)
  T.eq(rep.byRule.R5.total, 1)
  T.eq(rep.byRule.R1.total, 1)
end)

T.test('format() produces a readable report', function()
  local rep = replay.run({ record({ action = 'copy',
    features = { ax_ok=true, ax_role='AXTextArea', ax_editable=true,
                 ax_selection_length=5, clip_empty=false } }) })
  local s = replay.format(rep)
  T.ok(s:find('accuracy'), 'accuracy line present')
  T.ok(s:find('by app'), 'per-app section present')
end)

T.test('an empty log does not divide by zero', function()
  local rep = replay.run({})
  T.eq(rep.total, 0); T.isNil(rep.accuracy)
  T.ok(replay.format(rep):find('n/a'))
end)

-- Every fixture case, encoded as a log line and replayed, must survive the trip.
T.test('every fixture case survives an encode -> log -> replay round trip', function()
  local engine = H.engine
  for _, name in ipairs(T.fixtureNames()) do
    local doc = T.fixture(name)
    for _, case in ipairs(doc.cases) do
      local ctx = H.ctxFromCase(doc, case)
      local d = engine.decide(ctx)
      local line = json.decode(json.encode({
        kind = 'decision', id = name .. '-' .. case.name, app = doc.app.bundleID,
        appName = doc.app.name, rule = d.rule, action = d.action,
        features = d.features,
        settings = { selectionWindowMs = ctx.settings.selectionWindowMs,
                     probeTimeoutMs = ctx.settings.probeTimeoutMs,
                     probeAllowed = ctx.settings.probeAllowed,
                     spreadsheet = ctx.settings.isSpreadsheet },
      }))
      local again = engine.decide(replay.rebuildContext(line))
      T.eq(again.rule, d.rule,
        ('%s / %s changed rule across the round trip: %s -> %s')
          :format(name, case.name, d.rule, again.rule))
      T.eq(again.action, d.action,
        ('%s / %s changed action across the round trip'):format(name, case.name))
    end
  end
end)
