-- The decision ladder. First rule that returns an action wins.
-- PURE: no hs.*, no I/O, no clocks. Everything comes from the Context.
--
-- Context shape (see context.lua for how it is filled, tests/fixtures for samples):
--   ctx.app       = { bundleID, name }
--   ctx.ax        = { ok, role, subrole, secure, editable, selectionLength,
--                     selectedCellCount, unknown }
--   ctx.clipboard = { empty, changeCount, types }
--   ctx.gestures  = { sinceSelectionMs, selectionKind, sinceClickMs, sinceTypingMs,
--                     sinceFocusChangeMs, clickAfterSelection, typingAfterSelection }
--   ctx.history   = { lastAction, sinceLastActionMs, clipboardChangedSince,
--                     interactionSince }
--   ctx.settings  = { selectionWindowMs, typingWindowMs, probeTimeoutMs,
--                     probeAllowed, isSpreadsheet, disabledRules }

local M = {}

local COPY, PASTE, PROBE = 'copy', 'paste', 'probe'

-- nil means unknown here, and must never be treated as 0.
local function num(v) return type(v) == 'number' and v or nil end

M.ladder = {
  {
    id = 'R1',
    name = 'clipboard-empty',
    describe = 'Nothing on the clipboard, so the only sensible action is copy.',
    check = function(ctx)
      if ctx.clipboard and ctx.clipboard.empty then
        return COPY, 'clipboard is empty, nothing could be pasted', 0.95
      end
    end,
  },
  {
    id = 'R2',
    name = 'secure-field',
    describe = 'Caret is in a password field. Never probe here, never copy here.',
    check = function(ctx)
      if ctx.ax and ctx.ax.secure then
        return PASTE, 'focused element is a secure (password) field', 0.98
      end
    end,
  },
  {
    id = 'R3',
    name = 'ax-selection',
    describe = 'Accessibility reports a non-empty selection in the focused element.',
    check = function(ctx)
      local ax = ctx.ax
      if not ax or not ax.ok then return nil end
      local len = num(ax.selectionLength)
      if not len or len <= 0 then return nil end
      if ctx.settings.isSpreadsheet then
        -- A spreadsheet always has a selected cell, so "there is a selection"
        -- is not a copy signal. Only a genuine multi-cell range counts.
        local cells = num(ax.selectedCellCount)
        if not cells then
          return nil, 'spreadsheet: selected-cell count unknown, deferring'
        end
        if cells <= 1 then
          return nil, 'spreadsheet: single selected cell is not a copy signal'
        end
        return COPY, ('spreadsheet: %.0f cells selected'):format(cells), 0.9
      end
      return COPY, ('%.0f characters selected in %s'):format(len, ax.role or 'focused element'), 0.95
    end,
  },
  {
    id = 'R4',
    name = 'recent-selection-gesture',
    describe = 'A selection gesture happened recently and nothing has deselected since.',
    check = function(ctx)
      local g = ctx.gestures
      if not g then return nil end
      local since = num(g.sinceSelectionMs)
      if not since then return nil end
      local w = ctx.settings.selectionWindowMs or 4000
      if since > w then
        return nil, ('last selection gesture was %.0fms ago, window is %.0fms'):format(since, w)
      end
      if g.clickAfterSelection then
        return nil, 'a plain click landed after the selection gesture'
      end
      if g.typingAfterSelection then
        return nil, 'typing happened after the selection gesture'
      end
      -- A selection made in another app is not a copy signal here. This is the
      -- "select in Safari, switch to Slack, paste" case.
      if g.selectionApp and ctx.app and ctx.app.bundleID
         and g.selectionApp ~= ctx.app.bundleID then
        return nil, ('that selection happened in another app (%s)'):format(g.selectionApp)
      end
      return COPY, ('%s selection %.0fms ago, nothing deselected since')
        :format(g.selectionKind or 'gesture', since), 0.85
    end,
  },
  {
    id = 'R5',
    name = 'editable-empty-selection',
    describe = 'Caret sits in an editable element with a zero-length selection.',
    check = function(ctx)
      local ax = ctx.ax
      if not ax or not ax.ok or not ax.editable then return nil end
      local len = num(ax.selectionLength)
      if len ~= 0 then return nil end
      return PASTE, ('caret in editable %s with no selection'):format(ax.role or 'element'), 0.85
    end,
  },
  {
    id = 'R6',
    name = 'recent-typing',
    describe = 'You typed a moment ago, so the caret is in a field.',
    check = function(ctx)
      local g = ctx.gestures
      if not g then return nil end
      local since = num(g.sinceTypingMs)
      if not since then return nil end
      local w = ctx.settings.typingWindowMs or 2000
      if since > w then return nil end
      if g.typingApp and ctx.app and ctx.app.bundleID
         and g.typingApp ~= ctx.app.bundleID then
        return nil, ('that typing happened in another app (%s)'):format(g.typingApp)
      end
      return PASTE, ('typed %.0fms ago, caret is in a field'):format(since), 0.75
    end,
  },
  {
    id = 'R7',
    name = 'copy-then-move',
    describe = 'We copied, the clipboard has not changed, and you have moved on since.',
    check = function(ctx)
      local h = ctx.history
      if not h or h.lastAction ~= COPY then return nil end
      if h.clipboardChangedSince then
        return nil, 'clipboard changed since our copy, so that copy is stale'
      end
      if not h.interactionSince then
        return nil, 'no click or focus change since our copy'
      end
      return PASTE, 'we copied, then you clicked or switched focus', 0.8
    end,
  },
  {
    id = 'R8',
    name = 'probe',
    describe = 'Send Cmd+C and watch the pasteboard change counter to find out.',
    check = function(ctx)
      if not ctx.settings.probeAllowed then
        return nil, ('probing is disabled for %s'):format(ctx.app and ctx.app.name or 'this app')
      end
      if ctx.ax and ctx.ax.secure then return nil, 'never probe a secure field' end
      return PROBE, ('probing with a %.0fms budget'):format(ctx.settings.probeTimeoutMs or 220), 0.6
    end,
  },
  {
    id = 'R9',
    name = 'alternate',
    describe = 'Last resort: alternate with whatever we did last in this app.',
    check = function(ctx)
      local last = ctx.history and ctx.history.lastAction
      if last == COPY then
        return PASTE, 'fallback: last action here was copy, so alternate to paste', 0.4
      end
      return COPY, 'fallback: alternating, starting with copy', 0.4
    end,
  },
}

M.byId = {}
for _, r in ipairs(M.ladder) do M.byId[r.id] = r end

M.COPY, M.PASTE, M.PROBE = COPY, PASTE, PROBE

return M
