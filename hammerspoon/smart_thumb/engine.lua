-- Runs the rule ladder over a Context and returns a Decision.
-- PURE: no hs.*, no I/O, no clocks. Deterministic.

local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local rules = sibling('rules')

local M = {}

-- Feature snapshot logged with every decision. Clipboard contents never
-- appear here, only emptiness and type names.
function M.features(ctx)
  local ax, g, h, c = ctx.ax or {}, ctx.gestures or {}, ctx.history or {}, ctx.clipboard or {}
  return {
    ax_ok = ax.ok or false,
    ax_role = ax.role,
    ax_subrole = ax.subrole,
    ax_secure = ax.secure or false,
    ax_editable = ax.editable,
    ax_selection_length = ax.selectionLength,
    ax_selected_cells = ax.selectedCellCount,
    clip_empty = c.empty,
    clip_types = c.types,
    since_selection_ms = g.sinceSelectionMs,
    selection_kind = g.selectionKind,
    since_click_ms = g.sinceClickMs,
    since_typing_ms = g.sinceTypingMs,
    since_focus_change_ms = g.sinceFocusChangeMs,
    click_after_selection = g.clickAfterSelection,
    typing_after_selection = g.typingAfterSelection,
    hist_last_action = h.lastAction,
    hist_since_last_action_ms = h.sinceLastActionMs,
    hist_clip_changed_since = h.clipboardChangedSince,
    hist_interaction_since = h.interactionSince,
    set_selection_window_ms = ctx.settings and ctx.settings.selectionWindowMs,
    set_typing_window_ms = ctx.settings and ctx.settings.typingWindowMs,
    set_probe_timeout_ms = ctx.settings and ctx.settings.probeTimeoutMs,
    set_probe_allowed = ctx.settings and ctx.settings.probeAllowed,
    set_spreadsheet = ctx.settings and ctx.settings.isSpreadsheet,
  }
end

-- decide(ctx, ladder) -> Decision
--   Decision = { action, rule, ruleName, reason, confidence, trace, features }
--   trace is the full ladder walk, so "Why?" can always show its working.
function M.decide(ctx, ladder)
  ladder = ladder or rules.ladder
  ctx.settings = ctx.settings or {}
  local disabled = ctx.settings.disabledRules or {}
  local trace = {}
  local ruleError = nil

  for _, rule in ipairs(ladder) do
    if disabled[rule.id] then
      trace[#trace + 1] = { rule = rule.id, result = 'disabled',
                            why = 'switched off for this app by the learner' }
    else
      local ok, action, reason, confidence = pcall(rule.check, ctx)
      if not ok then
        -- A broken rule shouldn't kill the tool, but it shouldn't be silent
        -- either, or a crash just becomes a wrong answer.
        ruleError = ruleError or tostring(action)
        trace[#trace + 1] = { rule = rule.id, result = 'error', why = tostring(action) }
      elseif action then
        trace[#trace + 1] = { rule = rule.id, result = action, why = reason }
        return {
          action = action,
          rule = rule.id,
          ruleName = rule.name,
          reason = reason or rule.describe,
          confidence = confidence or 0.5,
          trace = trace,
          features = M.features(ctx),
          ruleError = ruleError,
        }
      else
        trace[#trace + 1] = { rule = rule.id, result = 'pass', why = reason }
      end
    end
  end

  -- Unreachable while R9 is on, but never leave the caller without an action.
  trace[#trace + 1] = { rule = '--', result = 'exhausted', why = 'every rule was disabled' }
  return {
    action = rules.COPY,
    rule = 'R0',
    ruleName = 'exhausted',
    reason = 'every rule was disabled or passed; defaulting to copy',
    confidence = 0.1,
    trace = trace,
    features = M.features(ctx),
    ruleError = ruleError,
  }
end

-- Human-readable trace, used by the "Why?" menu item and tools/why.sh.
function M.explain(decision)
  local lines = { ('-> %s  (%s / %s, confidence %.2f)')
    :format(decision.action:upper(), decision.rule, decision.ruleName, decision.confidence) }
  lines[#lines + 1] = ('   because: %s'):format(decision.reason)
  lines[#lines + 1] = '   ladder walk:'
  for _, t in ipairs(decision.trace or {}) do
    lines[#lines + 1] = ('     %-4s %-9s %s'):format(t.rule, t.result, t.why or '')
  end
  return table.concat(lines, '\n')
end

return M
