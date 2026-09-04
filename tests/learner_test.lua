-- The adaptation loop. Deterministic, so these are exact.
local H = require('helpers')
local learner = H.learner

T.suiteName('learner')

local function fire(state, app, rule, n)
  for _ = 1, n do learner.observe(state, { app = app, rule = rule, action = 'copy' }) end
end

T.test('a fresh rule is fully trusted', function()
  T.eq(learner.trust({ fired = 0, wrong = 0 }), 1.0)
end)

T.test('trust uses add-one smoothing', function()
  T.near(learner.trust({ fired = 8, wrong = 0 }), 1 - 1/10, 1e-9)
  T.near(learner.trust({ fired = 8, wrong = 3 }), 1 - 4/10, 1e-9)
end)

T.test('a rule survives below the firing threshold no matter how wrong', function()
  local s = learner.newState()
  fire(s, 'a', 'R4', 3)
  for _ = 1, 3 do learner.correct(s, { app = 'a', rule = 'R4' }, 1.0) end
  T.isNil(learner.settingsFor(s, 'a', {}).disabledRules.R4,
    'fewer than 8 firings is not enough evidence to switch a rule off')
end)

T.test('a rule is disabled once trust drops below the floor', function()
  local s = learner.newState()
  fire(s, 'a', 'R4', 10)
  for _ = 1, 4 do learner.correct(s, { app = 'a', rule = 'R4' }, 1.0) end
  T.eq(learner.settingsFor(s, 'a', {}).disabledRules.R4, true)
end)

T.test('trust exactly at the floor keeps the rule', function()
  local s = learner.newState()
  fire(s, 'a', 'R4', 8)
  for _ = 1, 2 do learner.correct(s, { app = 'a', rule = 'R4' }, 1.0) end
  T.near(learner.trust(s.apps.a.rules.R4), 0.7, 1e-9)
  T.isNil(learner.settingsFor(s, 'a', {}).disabledRules.R4)
end)

T.test('disabling is per app, never global', function()
  local s = learner.newState()
  fire(s, 'a', 'R4', 10)
  for _ = 1, 4 do learner.correct(s, { app = 'a', rule = 'R4' }, 1.0) end
  T.eq(learner.settingsFor(s, 'a', {}).disabledRules.R4, true)
  T.isNil(learner.settingsFor(s, 'b', {}).disabledRules.R4)
end)

T.test('a flip-back takes the penalty away again', function()
  local s = learner.newState()
  fire(s, 'a', 'R4', 10)
  for _ = 1, 4 do learner.correct(s, { app = 'a', rule = 'R4' }, 1.0) end
  T.eq(learner.settingsFor(s, 'a', {}).disabledRules.R4, true)
  for _ = 1, 4 do learner.correct(s, { app = 'a', rule = 'R4' }, -1.0) end
  T.isNil(learner.settingsFor(s, 'a', {}).disabledRules.R4)
end)

T.test('a weak Cmd+Z correction counts half', function()
  local s = learner.newState()
  fire(s, 'a', 'R5', 10)
  learner.correct(s, { app = 'a', rule = 'R5' }, 0.5)
  T.eq(s.apps.a.rules.R5.wrong, 0.5)
end)

T.test('correcting a rule that never fired still records it', function()
  local s = learner.newState()
  learner.correct(s, { app = 'a', rule = 'R7' }, 1.0)
  T.eq(s.apps.a.rules.R7.fired, 1)
end)

-- windows -------------------------------------------------------------------

T.test('percentile is nearest-rank and does not mutate the input', function()
  local l = { 5, 1, 4, 2, 3 }
  T.eq(learner.percentile(l, 0.5), 3)
  T.eq(learner.percentile(l, 1.0), 5)
  T.eq(learner.percentile(l, 0.01), 1)
  T.eq(l[1], 5, 'the caller\'s list must be untouched')
end)

T.test('the selection window stays at the default until there are enough samples', function()
  local s = learner.newState()
  for _ = 1, 4 do learner.observe(s, { app = 'a', selectionDelayMs = 6000 }) end
  T.eq(learner.settingsFor(s, 'a', {}).selectionWindowMs, 4000)
end)

T.test('the selection window widens for a slow app', function()
  local s = learner.newState()
  for _ = 1, 10 do learner.observe(s, { app = 'a', selectionDelayMs = 6000 }) end
  local out = learner.settingsFor(s, 'a', {})
  T.eq(out.selectionWindowMs, 6500)
  T.eq(out.learned.selectionWindow, true)
end)

T.test('the selection window is clamped at both ends', function()
  local s = learner.newState()
  for _ = 1, 10 do learner.observe(s, { app = 'slow', selectionDelayMs = 60000 }) end
  T.eq(learner.settingsFor(s, 'slow', {}).selectionWindowMs, 8000)
  for _ = 1, 10 do learner.observe(s, { app = 'fast', selectionDelayMs = 100 }) end
  T.eq(learner.settingsFor(s, 'fast', {}).selectionWindowMs, 1500)
end)

T.test('the probe timeout follows the 95th percentile of observed copy latency', function()
  local s = learner.newState()
  for _ = 1, 10 do learner.observe(s, { app = 'a', copyLatencyMs = 110 }) end
  T.eq(learner.settingsFor(s, 'a', {}).probeTimeoutMs, 150)
end)

T.test('the probe timeout is clamped to 120..400ms', function()
  local s = learner.newState()
  for _ = 1, 10 do learner.observe(s, { app = 'quick', copyLatencyMs = 10 }) end
  T.eq(learner.settingsFor(s, 'quick', {}).probeTimeoutMs, 120)
  for _ = 1, 10 do learner.observe(s, { app = 'slow', copyLatencyMs = 900 }) end
  T.eq(learner.settingsFor(s, 'slow', {}).probeTimeoutMs, 400)
end)

T.test('a late-copy anomaly raises the probe timeout even without samples', function()
  local s = learner.newState()
  local before = learner.settingsFor(s, 'a', {}).probeTimeoutMs
  learner.observe(s, { app = 'a', lateCopy = true })
  local after = learner.settingsFor(s, 'a', {}).probeTimeoutMs
  T.eq(after, before + 60)
end)

T.test('the late-copy bump is capped', function()
  local s = learner.newState()
  for _ = 1, 20 do learner.observe(s, { app = 'a', lateCopy = true }) end
  T.eq(s.apps.a.probeBumpMs, 200)
  T.eq(learner.settingsFor(s, 'a', {}).probeTimeoutMs, 400)
end)

T.test('samples roll over at the cap so old habits fade', function()
  local s = learner.newState()
  for i = 1, 100 do learner.observe(s, { app = 'a', selectionDelayMs = i }) end
  T.eq(#s.apps.a.selectionDelays, 60)
  T.eq(s.apps.a.selectionDelays[1], 41, 'the oldest samples are dropped')
end)

T.test('the alternating fallback remembers the last action per app', function()
  local s = learner.newState()
  learner.observe(s, { app = 'a', rule = 'R9', action = 'copy' })
  T.eq(learner.settingsFor(s, 'a', {}).lastAction, 'copy')
end)

T.test('learned state only ever overlays the defaults', function()
  local out = learner.settingsFor(nil, 'never.seen', {})
  T.eq(out.selectionWindowMs, 4000)
  T.eq(out.probeTimeoutMs, 220)
  T.eq(next(out.disabledRules), nil)
end)

T.test('report() is sorted and complete', function()
  local s = learner.newState()
  fire(s, 'zeta', 'R4', 2); fire(s, 'alpha', 'R8', 3); fire(s, 'alpha', 'R3', 1)
  local rows = learner.report(s)
  T.eq(#rows, 3)
  T.eq(rows[1].app, 'alpha'); T.eq(rows[1].rule, 'R3')
  T.eq(rows[3].app, 'zeta')
end)
