-- controller.lua -- press in, action out. Owns history, corrections and the
-- learning loop; delegates every decision to the pure engine.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local log       = sibling('log')
local engine    = sibling('engine')
local learner   = sibling('learner')
local context   = sibling('context')
local actions   = sibling('actions')
local clipboard = sibling('clipboard')
local gestures  = sibling('gestures')
local trigger   = sibling('trigger')
local feedback  = sibling('feedback')
local store     = sibling('store')
local ax        = sibling('ax')

local M = {}

local cfg
local L                    -- learner state
local paused   = false
local busy     = false
local saveTimer, confirmTimer, lateWatch, watchdog
-- A correction arriving while the previous press is still finishing has to be
-- held, not dropped. A natural double press lands ~150ms after the first
-- key-up, well inside the probe's 220ms budget.
local pendingGesture = nil

local history = {
  lastAction = nil, lastActionT = nil, lastDecision = nil,
  clipCountAtAction = nil,
}

-- The clipboard snapshot a flip-after-copy needs to put things back. It is
-- deliberately NOT stored on the decision record: records are written to disk,
-- and this holds the user's actual clipboard.
local savedClipboard = nil
local stats = { presses = 0, copies = 0, pastes = 0, nothings = 0, flips = 0,
                undoCorrections = 0, anomalies = 0 }

local function now_ms() return hs.timer.absoluteTime() / 1e6 end

-- ------------------------------------------------------------ persistence ---

local function scheduleSave()
  if saveTimer then saveTimer:stop() end
  saveTimer = hs.timer.doAfter(2, function() store.saveLearned(L) end)
end

-- ------------------------------------------------------------------ record --

-- Build the log line. Clipboard contents never appear here; features carry
-- only type names, lengths and booleans.
local function newRecord(ctx, decision, gesture)
  return {
    id        = store.nextId(),
    app       = ctx.app.bundleID,
    appName   = ctx.app.name,
    gesture   = gesture,
    rule      = decision.rule,
    ruleName  = decision.ruleName,
    reason    = decision.reason,
    confidence= decision.confidence,
    action    = decision.action,
    features  = decision.features,
    settings  = {
      selectionWindowMs = ctx.settings.selectionWindowMs,
      probeTimeoutMs    = ctx.settings.probeTimeoutMs,
      probeAllowed      = ctx.settings.probeAllowed,
      spreadsheet       = ctx.settings.isSpreadsheet,
      titleRule         = ctx.profile.titleRule,
    },
    contextMs = ctx.buildMs,
    correction= nil,
  }
end

-- After undoCorrectionMs with no correction, the decision is presumed right and
-- its selection-delay sample is allowed to shape the learned window W.
local function scheduleConfirm(rec)
  if confirmTimer then confirmTimer:stop() end
  local delay = rec.features and rec.features.since_selection_ms
  if not (cfg.learning.enabled and delay and rec.action == 'copy') then return end
  confirmTimer = hs.timer.doAfter(cfg.timing.undoCorrectionMs / 1000, function()
    if history.lastDecision and history.lastDecision.id == rec.id
       and not history.lastDecision.correction then
      learner.observe(L, { app = rec.app, selectionDelayMs = delay }, cfg.learning)
      scheduleSave()
    end
  end)
end

local function finish(rec, action, extra)
  rec.action  = action
  rec.totalMs = now_ms() - (rec._t0 or now_ms())
  for k, v in pairs(extra or {}) do rec[k] = v end
  rec._t0 = nil

  history.lastAction        = (action == 'copy') and 'copy' or 'paste'
  history.lastActionT       = now_ms()
  history.clipCountAtAction = clipboard.changeCount()
  history.lastDecision      = rec

  stats.presses = stats.presses + 1
  if action == 'copy' then stats.copies = stats.copies + 1
  elseif action == 'none' then stats.nothings = stats.nothings + 1
  else stats.pastes = stats.pastes + 1 end

  if cfg.learning.enabled then
    learner.observe(L, {
      app = rec.app, rule = rec.rule,
      action = (action == 'none') and 'copy' or action,
      copyLatencyMs = rec.probeMs,
    }, cfg.learning)
    scheduleSave()
  end

  store.appendDecision(rec)
  scheduleConfirm(rec)

  feedback.signal(action == 'none' and 'none' or action)
  log.d(('%s  %s/%s  %s  (%.0fms ctx, %.0fms total)')
    :format(rec.appName or '?', rec.rule, rec.ruleName or '?', action,
            rec.contextMs or 0, rec.totalMs or 0))
  busy = false

  if pendingGesture then
    local g = pendingGesture
    pendingGesture = nil
    hs.timer.doAfter(0, function() M.onGesture(g) end)
  end
end

-- A clipboard change shortly AFTER we decided to paste means the probe's Cmd+C
-- landed late: the app was slower than T. Log it so the learner raises T.
-- Cancel any in-flight late-copy watch. Anything WE do to the pasteboard next
-- (a flip's Cmd+C, a paste-plain swap, a restore) also bumps the change
-- counter, and crediting that to the app would permanently inflate its
-- learned probe timeout.
local function cancelLateWatch()
  if lateWatch then lateWatch:stop(); lateWatch = nil end
end

local function watchForLateCopy(rec)
  if lateWatch then lateWatch:stop() end
  local before = clipboard.changeCount()
  local started = now_ms()
  lateWatch = hs.timer.doEvery(0.02, function()
    if now_ms() - started >= cfg.timing.lateCopyMs then lateWatch:stop(); lateWatch = nil; return end
    if clipboard.changeCount() ~= before then
      lateWatch:stop(); lateWatch = nil
      stats.anomalies = stats.anomalies + 1
      store.appendAnomaly({ ref = rec.id, app = rec.app, kind = 'late-copy',
                            afterMs = now_ms() - started,
                            probeTimeoutMs = rec.settings and rec.settings.probeTimeoutMs })
      if cfg.learning.enabled then
        learner.observe(L, { app = rec.app, lateCopy = true }, cfg.learning)
        scheduleSave()
      end
      log.w(('late copy in %s: the clipboard changed %.0fms after we pasted; raising T')
        :format(rec.appName or rec.app, now_ms() - started))
    end
  end)
end

-- ------------------------------------------------------------------ press ---

local function doCopy(rec, ctx)
  -- Snapshot first: a flip after a copy has to put the old clipboard back.
  -- Held in a module local, never on rec -- rec goes to disk.
  savedClipboard = clipboard.saveAll()
  -- "Copy and watch" is exactly the probe, so we reuse it: if the counter never
  -- moves there was nothing to copy, and we say so instead of lying.
  actions.probe(ctx.settings.probeTimeoutMs, function(copied, elapsed)
    if copied then finish(rec, 'copy', { probeMs = elapsed, verified = true })
    else finish(rec, 'none', { probeMs = elapsed, verified = false }) end
  end)
end

local function doPaste(rec)
  actions.paste(function(clean, waited)
    finish(rec, 'paste', { modifierWaitMs = waited, modifiersClean = clean })
  end)
end

local function doProbe(rec, ctx)
  savedClipboard = clipboard.saveAll()
  actions.probe(ctx.settings.probeTimeoutMs, function(copied, elapsed)
    if copied then
      finish(rec, 'copy', { probeMs = elapsed, probed = true, verified = true })
    else
      actions.paste(function()
        finish(rec, 'paste', { probeMs = elapsed, probed = true })
        watchForLateCopy(rec)
      end)
    end
  end)
end

local function doPastePlain(rec)
  actions.pastePlain(function(method)
    finish(rec, 'paste_plain', { method = method })
  end)
end

function M.decideAndAct(gesture)
  local t0 = now_ms()
  local ctx = context.build(cfg, { history = history, learnerState = L })
  local decision = engine.decide(ctx)
  local rec = newRecord(ctx, decision, gesture or 'tap')
  rec._t0 = t0
  rec.decisionMs = now_ms() - t0
  rec._ctx = nil

  M.lastContext, M.lastDecisionObj = ctx, decision

  if decision.ruleError then
    log.e(('a rule threw and was skipped -- the decision below may be wrong: %s')
      :format(decision.ruleError))
  end

  if decision.action == 'probe' then doProbe(rec, ctx)
  elseif decision.action == 'copy' then doCopy(rec, ctx)
  elseif ctx.profile.pastePlain then
    -- This app is configured to always paste as plain text.
    rec.rule = rec.rule .. '+plain'
    doPastePlain(rec)
  else doPaste(rec) end
end

-- ------------------------------------------------------------------- flip ---

function M.flip(source)
  local d = history.lastDecision
  if not d then
    feedback.signal('none', 'Nothing to flip')
    busy = false
    return
  end

  stats.flips = stats.flips + 1
  local wasPaste = (d.action == 'paste' or d.action == 'paste_plain')
  local flipped  = wasPaste and 'copy' or 'paste'

  -- Flipping a flip means the original decision was right after all, so the
  -- penalty on that rule is taken back rather than doubled.
  local weight = d.flipOf and -1.0 or 1.0
  if cfg.learning.enabled and d.rule and d.rule:match('^R%d') then
    learner.correct(L, { app = d.app, rule = d.rule }, weight)
    scheduleSave()
  end
  d.correction = { label = flipped, weight = weight, source = source or 'double-press' }
  store.appendCorrection({ ref = d.id, app = d.app, rule = d.rule,
                           was = d.action, label = flipped,
                           weight = weight, source = source or 'double-press' })

  local rec = {
    id = store.nextId(), app = d.app, appName = d.appName, gesture = 'double',
    rule = 'FLIP', ruleName = 'correction', reason = ('flip of %s'):format(d.id),
    confidence = 1.0, action = flipped, flipOf = d.id, features = {},
    settings = d.settings, _t0 = now_ms(),
  }

  if wasPaste then
    actions.undo(function()
      hs.timer.doAfter(0.06, function()
        savedClipboard = clipboard.saveAll()
        actions.probe(cfg.timing.probeTimeoutMs, function(copied, elapsed)
          finish(rec, copied and 'copy' or 'none', { probeMs = elapsed, undid = true })
          feedback.signal('flip')
        end)
      end)
    end)
  else
    local restored = clipboard.restoreAll(savedClipboard)
    hs.timer.doAfter(0.04, function()
      actions.paste(function()
        finish(rec, 'paste', { restoredClipboard = restored })
        feedback.signal('flip')
        if not restored then
          log.w('flip: the clipboard before that copy could not be restored ('
            .. tostring(savedClipboard and savedClipboard.reason or 'no snapshot') .. ')')
        end
      end)
    end)
  end
end

-- Cmd+Z shortly after one of our pastes is a weak vote that the paste was wrong.
function M.noteUndo(kind)
  if kind ~= 'undo' then return end
  local d = history.lastDecision
  if not d or not history.lastActionT then return end
  if d.action ~= 'paste' and d.action ~= 'paste_plain' then return end
  if (now_ms() - history.lastActionT) > cfg.timing.undoCorrectionMs then return end
  if d.correction then return end

  stats.undoCorrections = stats.undoCorrections + 1
  d.correction = { label = 'copy', weight = 0.5, source = 'cmd-z' }
  if cfg.learning.enabled and d.rule and d.rule:match('^R%d') then
    learner.correct(L, { app = d.app, rule = d.rule }, 0.5)
    scheduleSave()
  end
  store.appendCorrection({ ref = d.id, app = d.app, rule = d.rule, was = d.action,
                           label = 'copy', weight = 0.5, source = 'cmd-z' })
  log.i(('noted: you undid our paste in %s within %.0fms (weak correction on %s)')
    :format(d.appName or d.app, cfg.timing.undoCorrectionMs, d.rule))
end

-- ---------------------------------------------------------------- gestures --

function M.onGesture(gesture, info)
  if paused then
    feedback.signal('none', 'smart_thumb is paused')
    return
  end
  cancelLateWatch()

  if busy then
    if gesture == 'double' or gesture == 'triple' then
      pendingGesture = gesture
      log.d('correction queued: the previous press is still finishing')
    else
      log.d('press ignored: still finishing the previous one')
    end
    return
  end
  busy = true

  local g = cfg.gestures
  if gesture == 'hold' then
    if g.pastePlain == 'hold' or g.pastePlain == 'both' then
      local ctx = context.build(cfg, { history = history, learnerState = L })
      local rec = newRecord(ctx, { action = 'paste_plain', rule = 'R0h',
                                   ruleName = 'hold', reason = 'held the button',
                                   confidence = 1.0, features = engine.features(ctx) }, 'hold')
      rec._t0 = now_ms()
      return doPastePlain(rec)
    end
    gesture = 'tap'
  end

  if gesture == 'double' then
    if g.flip == 'double' then return M.flip('double-press') end
    busy = false
    return
  end

  if gesture == 'triple' then
    if g.pastePlain == 'triple' or g.pastePlain == 'both' then
      -- The second press already flipped; take that back, then paste plain.
      M.flip('triple-press-undo')
      hs.timer.doAfter(0.15, function()
        busy = true
        local ctx = context.build(cfg, { history = history, learnerState = L })
        local rec = newRecord(ctx, { action = 'paste_plain', rule = 'R0t',
                                     ruleName = 'triple', reason = 'triple press',
                                     confidence = 1.0, features = engine.features(ctx) }, 'triple')
        rec._t0 = now_ms()
        doPastePlain(rec)
      end)
      return
    end
    return M.flip('triple-press')
  end

  return M.decideAndAct(gesture)
end

-- ------------------------------------------------------------------ public --

function M.start(config)
  cfg = config
  log.setup(cfg.logLevel)
  store.init(cfg)
  L = store.loadLearned() or learner.newState()
  actions.init(cfg)
  ax.setGlobalTimeout(cfg.timing.axTimeoutS)
  feedback.init(cfg)
  clipboard.startWatcher(function() end)
  gestures.start(cfg, { onUndo = function(kind) M.noteUndo(kind) end })
  trigger.start(cfg,
    function(g, i) M.onGesture(g, i) end,
    function() feedback.signal('paste_plain', 'Release for plain paste') end)
  paused = cfg.paused or false

  -- macOS disables an event tap whose callback was too slow. Bring ours back.
  watchdog = hs.timer.doEvery(cfg.timing.tapWatchdogS, function()
    if not trigger.isEnabled() then
      log.w('trigger tap was disabled by macOS; re-enabling')
      trigger.reenable()
    end
    if not gestures.isEnabled() then
      log.w('gesture tap was disabled by macOS; re-enabling')
      gestures.reenable()
    end
  end)

  -- Warm the Accessibility and pasteboard extensions now. The first call into
  -- hs.axuielement costs ~60ms while the extension loads; without this the very
  -- first press of the day would be the one press that blows the latency budget.
  hs.timer.doAfter(0.5, function()
    local t0 = now_ms()
    pcall(function() context.build(cfg, { history = history, learnerState = L }) end)
    log.i(('warmed up in %.0fms; steady-state context builds now cost ~1ms')
      :format(now_ms() - t0))
  end)

  log.i(('smart_thumb started -- data in %s'):format(store.paths().dir))
  return M
end

function M.stop()
  trigger.stop(); gestures.stop(); clipboard.stopWatcher(); feedback.stop()
  if watchdog then watchdog:stop() end
  if saveTimer then saveTimer:stop() end
  if lateWatch then lateWatch:stop() end
  if confirmTimer then confirmTimer:stop() end
  store.saveLearned(L)
end

function M.press(gesture) M.onGesture(gesture or 'tap') end
function M.pause(v) paused = (v == nil) and (not paused) or v; return paused end
function M.isPaused() return paused end

function M.why()
  local d = M.lastDecisionObj
  if not d then return 'smart_thumb has not decided anything yet.' end
  local rec = history.lastDecision or {}
  local lines = {
    ('app: %s (%s)'):format(rec.appName or '?', rec.app or '?'),
    engine.explain(d),
  }
  if rec.probed then lines[#lines + 1] = ('   probe: %.0fms budget %.0fms')
    :format(rec.probeMs or 0, (rec.settings and rec.settings.probeTimeoutMs) or 0) end
  if rec.contextMs then lines[#lines + 1] = ('   latency: %.1fms context, %.1fms total')
    :format(rec.contextMs, rec.totalMs or 0) end
  if rec.correction then lines[#lines + 1] = ('   corrected to %s by %s')
    :format(rec.correction.label, rec.correction.source) end
  local ctx = M.lastContext
  if ctx and ctx.settings and ctx.settings.learned then
    local le = ctx.settings.learned
    lines[#lines + 1] = ('   learned here: W=%.0fms%s T=%.0fms%s disabled=[%s]')
      :format(ctx.settings.selectionWindowMs, le.selectionWindow and '*' or '',
              ctx.settings.probeTimeoutMs, le.probeTimeout and '*' or '',
              table.concat(le.disabled or {}, ','))
  end
  return table.concat(lines, '\n')
end

function M.status()
  return {
    paused = paused,
    stats = stats,
    trigger = trigger.diagnostics(),
    feedback = feedback.status(),
    paths = store.paths(),
    learnedApps = (function() local n = 0 for _ in pairs((L or {}).apps or {}) do n = n + 1 end return n end)(),
    lastAction = history.lastAction,
  }
end

function M.report() return learner.report(L) end

function M.inspect()
  local ctx = context.build(cfg, { history = history, learnerState = L })
  local decision = engine.decide(ctx)
  return {
    context = ctx,
    decision = { action = decision.action, rule = decision.rule,
                 ruleName = decision.ruleName, reason = decision.reason,
                 confidence = decision.confidence, trace = decision.trace },
    axDetail = ax.describe(cfg.timing.axTimeoutS),
    trigger = trigger.diagnostics(),
  }
end

-- capture(seconds) -- record every keystroke for a while so we can find out
-- what Options+ actually sends. Read the result back with M.lastCapture().
function M.capture(seconds, cb)
  M._capture = nil
  return trigger.capture(seconds or 5, function(seen)
    M._capture = seen
    log.i(('capture finished: %d keystrokes'):format(#seen))
    if cb then cb(seen) end
  end)
end

function M.lastCapture() return M._capture end
function M.learnerState() return L end
function M.config() return cfg end

return M
