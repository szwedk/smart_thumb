-- Re-runs recorded decisions through the current ladder.
-- PURE: no hs.*, no I/O. tools/replay.lua is a thin CLI over this.
--
-- Ground truth is the correction if there is one, otherwise the action taken.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local engine = sibling('engine')

local M = {}

-- Turn a logged feature row back into the Context the engine expects.
function M.rebuildContext(rec)
  local f = rec.features or {}
  local s = rec.settings or {}
  return {
    app = { bundleID = rec.app, name = rec.appName },
    profile = { bundleID = rec.app, name = rec.appName, disableRules = nil },
    ax = {
      ok = f.ax_ok, role = f.ax_role, subrole = f.ax_subrole,
      secure = f.ax_secure, editable = f.ax_editable,
      selectionLength = f.ax_selection_length,
      selectedCellCount = f.ax_selected_cells,
    },
    clipboard = { empty = f.clip_empty, types = f.clip_types },
    gestures = {
      sinceSelectionMs = f.since_selection_ms, selectionKind = f.selection_kind,
      sinceClickMs = f.since_click_ms, sinceTypingMs = f.since_typing_ms,
      sinceFocusChangeMs = f.since_focus_change_ms,
      clickAfterSelection = f.click_after_selection,
      typingAfterSelection = f.typing_after_selection,
    },
    history = {
      lastAction = f.hist_last_action,
      sinceLastActionMs = f.hist_since_last_action_ms,
      clipboardChangedSince = f.hist_clip_changed_since,
      interactionSince = f.hist_interaction_since,
    },
    settings = {
      selectionWindowMs = s.selectionWindowMs or f.set_selection_window_ms,
      typingWindowMs    = f.set_typing_window_ms or 2000,
      probeTimeoutMs    = s.probeTimeoutMs or f.set_probe_timeout_ms,
      probeAllowed      = (s.probeAllowed ~= nil) and s.probeAllowed or f.set_probe_allowed,
      isSpreadsheet     = (s.spreadsheet ~= nil) and s.spreadsheet or f.set_spreadsheet,
      disabledRules     = {},
    },
  }
end

function M.truthLabel(rec)
  if rec.correction and rec.correction.label then return rec.correction.label end
  return rec.action
end

-- run(records, opts) -> report
--   records: decoded decisions.jsonl lines (any order; corrections are joined by ref)
function M.run(records, opts)
  opts = opts or {}
  local decisions, corrections = {}, {}
  for _, r in ipairs(records) do
    if r.kind == 'correction' and r.ref then corrections[r.ref] = r
    elseif r.kind == nil or r.kind == 'decision' then decisions[#decisions + 1] = r end
  end
  for _, d in ipairs(decisions) do
    local c = corrections[d.id]
    if c and not d.correction then d.correction = { label = c.label, source = c.source } end
  end

  local rep = {
    total = 0, agree = 0, disagree = 0, deferred = 0, skipped = 0,
    byApp = {}, byRule = {}, disagreements = {},
  }

  local function bucket(tbl, key)
    tbl[key] = tbl[key] or { total = 0, agree = 0, disagree = 0, deferred = 0 }
    return tbl[key]
  end

  for _, d in ipairs(decisions) do
    local truth = M.truthLabel(d)
    if truth ~= 'copy' and truth ~= 'paste' then
      rep.skipped = rep.skipped + 1        -- paste_plain, none, flips: no ladder truth
    else
      local ctx = M.rebuildContext(d)
      local new = engine.decide(ctx)
      local app = bucket(rep.byApp, d.appName or d.app or 'unknown')
      local rule = bucket(rep.byRule, new.rule)
      rep.total, app.total, rule.total = rep.total + 1, app.total + 1, rule.total + 1

      if new.action == 'probe' then
        -- The probe measures reality; it cannot be wrong about whether there
        -- was a selection, only about how long it waited.
        rep.deferred, app.deferred, rule.deferred = rep.deferred + 1, app.deferred + 1, rule.deferred + 1
      elseif new.action == truth then
        rep.agree, app.agree, rule.agree = rep.agree + 1, app.agree + 1, rule.agree + 1
      else
        rep.disagree, app.disagree, rule.disagree = rep.disagree + 1, app.disagree + 1, rule.disagree + 1
        rep.disagreements[#rep.disagreements + 1] = {
          id = d.id, app = d.appName or d.app, was = d.action, truth = truth,
          nowRule = new.rule, nowAction = new.action, nowReason = new.reason,
          thenRule = d.rule,
        }
      end
    end
  end

  rep.accuracy = (rep.agree + rep.disagree) > 0
    and (rep.agree / (rep.agree + rep.disagree)) or nil
  return rep
end

function M.format(rep)
  local L = {}
  L[#L+1] = ('records scored: %d   agree %d   disagree %d   deferred-to-probe %d   skipped %d')
    :format(rep.total, rep.agree, rep.disagree, rep.deferred, rep.skipped)
  L[#L+1] = rep.accuracy and ('accuracy on decidable records: %.1f%%'):format(rep.accuracy * 100)
                          or 'accuracy: n/a (nothing decidable)'
  local function section(title, tbl)
    local keys = {}
    for k in pairs(tbl) do keys[#keys+1] = k end
    table.sort(keys)
    if #keys == 0 then return end
    L[#L+1] = ''
    L[#L+1] = title
    L[#L+1] = ('  %-28s %6s %6s %6s %8s'):format('', 'total', 'agree', 'wrong', 'probe')
    for _, k in ipairs(keys) do
      local b = tbl[k]
      L[#L+1] = ('  %-28s %6d %6d %6d %8d'):format(k:sub(1, 28), b.total, b.agree, b.disagree, b.deferred)
    end
  end
  section('by app:', rep.byApp)
  section('by rule (as the ladder decides today):', rep.byRule)
  if #rep.disagreements > 0 then
    L[#L+1] = ''
    L[#L+1] = 'disagreements (the ladder would now do something else):'
    for i, d in ipairs(rep.disagreements) do
      if i > 20 then L[#L+1] = ('  ... and %d more'):format(#rep.disagreements - 20); break end
      L[#L+1] = ('  %s  %s: was %s (%s), truth %s, now %s (%s) -- %s')
        :format(d.id or '?', d.app or '?', d.was, d.thenRule or '?', d.truth,
                d.nowAction, d.nowRule, d.nowReason or '')
    end
  end
  return table.concat(L, '\n')
end

return M
