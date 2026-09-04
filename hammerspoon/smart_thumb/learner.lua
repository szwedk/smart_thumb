-- Per-app adaptation from corrections.
-- PURE: no hs.*, no I/O, no clocks.
--
-- It only ever switches a rule off or moves two numbers, and settingsFor()
-- overlays that on config rather than replacing it, so deleting learned.json
-- puts you back to the shipped behaviour.

local M = {}

M.DEFAULTS = {
  minFirings        = 8,     -- before a rule can be disabled at all
  trustFloor        = 0.7,   -- disable below this
  minSamples        = 5,     -- before a learned window/timeout is used
  selectionWindowMs = 4000,
  selectionClamp    = { 1500, 8000 },
  probeTimeoutMs    = 220,
  probeClamp        = { 120, 400 },
  probeBumpMs       = 60,    -- added per late-copy anomaly
  probeBumpCapMs    = 200,
  sampleCap         = 60,    -- rolling window per app
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end
M.clamp = clamp

-- Nearest-rank percentile on a copy of the list. p is 0..1.
function M.percentile(list, p)
  local n = #list
  if n == 0 then return nil end
  local s = {}
  for i = 1, n do s[i] = list[i] end
  table.sort(s)
  local idx = math.ceil(p * n)
  return s[clamp(idx, 1, n)]
end

-- trust = 1 - (wrong+1)/(fired+2)   (add-one / Laplace smoothing)
function M.trust(rec)
  if not rec or (rec.fired or 0) <= 0 then return 1.0 end
  return 1.0 - ((rec.wrong or 0) + 1) / ((rec.fired or 0) + 2)
end

function M.newState()
  return { version = 1, apps = {} }
end

local function appState(state, app)
  state.apps = state.apps or {}
  local a = state.apps[app]
  if not a then
    a = { rules = {}, selectionDelays = {}, copyLatencies = {},
          lateCopies = 0, probeBumpMs = 0, lastAction = nil }
    state.apps[app] = a
  end
  a.rules = a.rules or {}
  a.selectionDelays = a.selectionDelays or {}
  a.copyLatencies = a.copyLatencies or {}
  return a
end
M.appState = appState

local function push(list, v, cap)
  if type(v) ~= 'number' then return end
  list[#list + 1] = v
  while #list > cap do table.remove(list, 1) end
end

-- observe(state, rec) -- one press happened.
-- rec = { app, rule, action, selectionDelayMs?, copyLatencyMs?, lateCopy? }
function M.observe(state, rec, cfg)
  cfg = cfg or M.DEFAULTS
  local a = appState(state, rec.app)
  if rec.rule then
    local r = a.rules[rec.rule] or { fired = 0, wrong = 0 }
    r.fired = (r.fired or 0) + 1
    a.rules[rec.rule] = r
  end
  if rec.action == 'copy' or rec.action == 'paste' then a.lastAction = rec.action end
  push(a.selectionDelays, rec.selectionDelayMs, cfg.sampleCap or M.DEFAULTS.sampleCap)
  push(a.copyLatencies, rec.copyLatencyMs, cfg.sampleCap or M.DEFAULTS.sampleCap)
  if rec.lateCopy then
    a.lateCopies = (a.lateCopies or 0) + 1
    a.probeBumpMs = clamp((a.probeBumpMs or 0) + (cfg.probeBumpMs or M.DEFAULTS.probeBumpMs),
                          0, cfg.probeBumpCapMs or M.DEFAULTS.probeBumpCapMs)
  end
  return state
end

-- correct(state, rec, weight) -- the decision recorded by observe() was wrong.
-- weight 1.0 for a double-press flip, 0.5 for a Cmd+Z shortly after our paste,
-- and -1.0 for a flip-back (you flipped, then flipped again, so the original
-- decision was right after all). Never drops below zero.
function M.correct(state, rec, weight)
  local a = appState(state, rec.app)
  if not rec.rule then return state end
  local r = a.rules[rec.rule] or { fired = 0, wrong = 0 }
  -- A correction always implies the rule fired, even when replaying a log that
  -- never called observe() for it.
  if (r.fired or 0) == 0 then r.fired = 1 end
  r.wrong = math.max(0, (r.wrong or 0) + (weight or 1.0))
  a.rules[rec.rule] = r
  return state
end

-- settingsFor(state, app, cfg) -> overlay merged onto config by the caller.
function M.settingsFor(state, app, cfg)
  cfg = cfg or {}
  local d = M.DEFAULTS
  local minFirings  = cfg.minFirings or d.minFirings
  local trustFloor  = cfg.trustFloor or d.trustFloor
  local minSamples  = cfg.minSamples or d.minSamples
  local selDefault  = cfg.selectionWindowMs or d.selectionWindowMs
  local probeDefault= cfg.probeTimeoutMs or d.probeTimeoutMs
  local selLo, selHi = (cfg.selectionClamp or d.selectionClamp)[1], (cfg.selectionClamp or d.selectionClamp)[2]
  local prLo, prHi   = (cfg.probeClamp or d.probeClamp)[1], (cfg.probeClamp or d.probeClamp)[2]

  local out = {
    disabledRules = {},
    selectionWindowMs = selDefault,
    probeTimeoutMs = clamp(probeDefault, prLo, prHi),
    lastAction = nil,
    learned = { selectionWindow = false, probeTimeout = false, disabled = {} },
  }

  local a = state and state.apps and state.apps[app]
  if not a then return out end

  for id, r in pairs(a.rules or {}) do
    if (r.fired or 0) >= minFirings and M.trust(r) < trustFloor then
      out.disabledRules[id] = true
      out.learned.disabled[#out.learned.disabled + 1] = id
    end
  end
  table.sort(out.learned.disabled)

  if #(a.selectionDelays or {}) >= minSamples then
    local p90 = M.percentile(a.selectionDelays, 0.90)
    out.selectionWindowMs = clamp(p90 + 500, selLo, selHi)
    out.learned.selectionWindow = true
  end

  local bump = a.probeBumpMs or 0
  if #(a.copyLatencies or {}) >= minSamples then
    local p95 = M.percentile(a.copyLatencies, 0.95)
    out.probeTimeoutMs = clamp(p95 + 40 + bump, prLo, prHi)
    out.learned.probeTimeout = true
  elseif bump > 0 then
    out.probeTimeoutMs = clamp(probeDefault + bump, prLo, prHi)
    out.learned.probeTimeout = true
  end

  out.lastAction = a.lastAction
  return out
end

-- report(state) -> flat, sorted rows for the menubar and tools/replay.lua.
function M.report(state)
  local rows = {}
  for app, a in pairs((state or {}).apps or {}) do
    for id, r in pairs(a.rules or {}) do
      rows[#rows + 1] = {
        app = app, rule = id, fired = r.fired or 0, wrong = r.wrong or 0,
        trust = M.trust(r),
      }
    end
  end
  table.sort(rows, function(x, y)
    if x.app ~= y.app then return x.app < y.app end
    return x.rule < y.rule
  end)
  return rows
end

return M
