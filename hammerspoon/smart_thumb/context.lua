-- Builds one Context snapshot. Budget: under 30ms.
-- Cheap signals first, Accessibility last.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local ax        = sibling('ax')
local clipboard = sibling('clipboard')
local gestures  = sibling('gestures')
local learner   = sibling('learner')

local M = {}

local function now_ms() return hs.timer.absoluteTime() / 1e6 end

-- Per-app profile: config entry, then window-title refinement for browsers,
-- which is the only way to tell a Sheets tab from a Docs tab.
function M.appProfile(cfg, bundleID, appName, title)
  local base = cfg.apps[bundleID] or {}
  -- cfg.defaultApp supplies the baseline for apps with no entry of their own,
  -- so "treat everything I have not listed as no-probe" is one line of config.
  local d = cfg.defaultApp or {}
  local function pick(key)
    if base[key] ~= nil then return base[key] end
    if d[key] ~= nil then return d[key] end
    return false
  end
  local p = {
    bundleID    = bundleID or 'unknown',
    name        = base.name or appName or 'unknown',
    noProbe     = pick('noProbe'),
    spreadsheet = pick('spreadsheet'),
    axBlind     = pick('axBlind'),
    pastePlain  = pick('pastePlain'),
    browser     = pick('browser'),
    disableRules= base.disableRules or d.disableRules,
    titleRule   = nil,
  }
  if p.browser and type(title) == 'string' and title ~= '' then
    for _, r in ipairs(cfg.titleRules or {}) do
      if title:find(r.pattern, 1, true) then
        if r.spreadsheet then p.spreadsheet = true end
        if r.axBlind then p.axBlind = true end
        if r.noProbe then p.noProbe = true end
        p.titleRule = r.reason
        break
      end
    end
  end
  return p
end

-- settingsFor(cfg, profile, overlay) -> ctx.settings
-- PURE: no hs.* calls. Merges the shipped defaults, the learner's overlay and
-- the permanent per-app disables. Tests drive this directly.
function M.settingsFor(cfg, prof, overlay)
  overlay = overlay or {}
  local disabled = {}
  for k, v in pairs(overlay.disabledRules or {}) do disabled[k] = v end
  for _, id in ipairs(prof.disableRules or {}) do disabled[id] = true end
  return {
    selectionWindowMs = overlay.selectionWindowMs or cfg.timing.selectionWindowMs,
    typingWindowMs    = cfg.timing.typingWindowMs,
    probeTimeoutMs    = overlay.probeTimeoutMs or cfg.timing.probeTimeoutMs,
    probeAllowed      = not prof.noProbe,
    isSpreadsheet     = prof.spreadsheet,
    disabledRules     = disabled,
    learned           = overlay.learned,
  }
end

-- build(cfg, opts) -> ctx
--   opts.history       controller's view of what we did last
--   opts.learnerState  learned.json, or nil
function M.build(cfg, opts)
  opts = opts or {}
  local t0 = now_ms()

  local app = hs.application.frontmostApplication()
  local bundleID = app and app:bundleID() or nil
  local appName  = app and app:name() or nil

  local title
  local base = bundleID and cfg.apps[bundleID]
  if base and base.browser then
    pcall(function()
      local w = app:focusedWindow()
      if w then title = w:title() end
    end)
  end

  local prof = M.appProfile(cfg, bundleID, appName, title)
  local clip = clipboard.snapshot()
  local g    = gestures.snapshot()
  local axs  = ax.snapshot({
    timeoutS    = cfg.timing.axTimeoutS,
    spreadsheet = prof.spreadsheet,
    axBlind     = prof.axBlind,
  })

  -- Learned overlay, then permanent per-app disables on top of it.
  local overlay = learner.settingsFor(opts.learnerState, prof.bundleID, {
    minFirings = cfg.learning.minFirings,
    trustFloor = cfg.learning.trustFloor,
    minSamples = cfg.learning.minSamples,
    selectionWindowMs = cfg.timing.selectionWindowMs,
    probeTimeoutMs = cfg.timing.probeTimeoutMs,
    selectionClamp = cfg.learning.selectionClamp,
    probeClamp = cfg.learning.probeClamp,
    probeBumpMs = cfg.learning.probeBumpMs,
    probeBumpCapMs = cfg.learning.probeBumpCapMs,
  })
  if not cfg.learning.enabled then
    overlay = {
      disabledRules = {},
      selectionWindowMs = cfg.timing.selectionWindowMs,
      probeTimeoutMs = cfg.timing.probeTimeoutMs,
      learned = { selectionWindow = false, probeTimeout = false, disabled = {} },
    }
  end
  local settings = M.settingsFor(cfg, prof, overlay)

  local h = opts.history or {}
  local history = {
    lastAction            = h.lastAction,
    sinceLastActionMs     = h.lastActionT and (now_ms() - h.lastActionT) or nil,
    clipboardChangedSince = h.clipCountAtAction ~= nil
                              and (clip.changeCount ~= h.clipCountAtAction) or false,
    interactionSince      = false,
  }
  if history.sinceLastActionMs then
    local since = history.sinceLastActionMs
    history.interactionSince =
      (g.sinceClickMs ~= nil and g.sinceClickMs < since) or
      (g.sinceFocusChangeMs ~= nil and g.sinceFocusChangeMs < since)
  end

  local ctx = {
    app = { bundleID = prof.bundleID, name = prof.name, title = title },
    profile = prof,
    ax = axs,
    clipboard = clip,
    gestures = g,
    history = history,
    settings = settings,
  }
  ctx.buildMs = now_ms() - t0
  return ctx
end

return M
