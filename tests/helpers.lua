-- Shared test scaffolding. Builds a Context the same way context.build() does,
-- but from a fixture instead of a live Mac.
local H = {}

H.config  = require('config')
H.context = require('smart_thumb.context')
H.learner = require('smart_thumb.learner')
H.engine  = require('smart_thumb.engine')
H.rules   = require('smart_thumb.rules')

function H.learnerOpts(cfg)
  return {
    minFirings = cfg.learning.minFirings,
    trustFloor = cfg.learning.trustFloor,
    minSamples = cfg.learning.minSamples,
    selectionWindowMs = cfg.timing.selectionWindowMs,
    probeTimeoutMs = cfg.timing.probeTimeoutMs,
    selectionClamp = cfg.learning.selectionClamp,
    probeClamp = cfg.learning.probeClamp,
    probeBumpMs = cfg.learning.probeBumpMs,
    probeBumpCapMs = cfg.learning.probeBumpCapMs,
  }
end

-- settings for a bundle id, exactly as the live path assembles them
function H.settings(bundleID, title, learnerState, cfg)
  cfg = cfg or H.config
  local prof = H.context.appProfile(cfg, bundleID, nil, title)
  local overlay = H.learner.settingsFor(learnerState, bundleID, H.learnerOpts(cfg))
  return H.context.settingsFor(cfg, prof, overlay), prof
end

-- ctx(overrides) -- a minimal, sane Context for unit tests.
function H.ctx(o)
  o = o or {}
  local settings = o.settings
  if not settings then
    settings = H.context.settingsFor(H.config,
      { noProbe = false, spreadsheet = false, disableRules = nil }, {})
  end
  return {
    app = o.app or { bundleID = 'test.app', name = 'TestApp' },
    profile = o.profile or { bundleID = 'test.app', name = 'TestApp' },
    ax = o.ax or { ok = false, unknown = true },
    clipboard = o.clipboard or { empty = false, types = { 'string' }, changeCount = 1 },
    gestures = o.gestures or {},
    history = o.history or {},
    settings = settings,
  }
end

-- Build a Context from a fixture document + one of its cases.
function H.ctxFromCase(doc, case, cfg)
  cfg = cfg or H.config
  local settings, prof = H.settings(doc.app.bundleID, doc.title, nil, cfg)
  return {
    app = { bundleID = doc.app.bundleID, name = doc.app.name, title = doc.title },
    profile = prof,
    ax = case.ax or { ok = false, unknown = true },
    clipboard = case.clipboard or { empty = false, types = { 'string' }, changeCount = 1 },
    gestures = case.gestures or {},
    history = case.history or {},
    settings = settings,
  }
end

return H
