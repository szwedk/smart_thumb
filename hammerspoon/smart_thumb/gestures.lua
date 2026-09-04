-- Listen-only tap recording what you just did with the mouse and keyboard.
-- Events we posted ourselves are tagged and skipped, so our own Cmd+C is never
-- read back as typing.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end
local log = sibling('log')

local M = {}

M.TAG = 0x5A7B17   -- eventSourceUserData stamped on every event we post

local S = {
  lastSelection = nil,   -- { t = ms, kind = 'drag' | 'multiclick' | 'cmd-a' | 'keyboard' }
  lastClick     = nil,   -- plain click or plain caret move: deselects
  lastTyping    = nil,
  lastFocus     = nil,
  downT = nil, downX = nil, downY = nil, dragging = false, clickState = 1,
}

local tap, appWatcher, onUndo, cfg

local function now_ms() return hs.timer.absoluteTime() / 1e6 end
M.now_ms = now_ms

local ARROWS = {
  left = true, right = true, up = true, down = true,
  home = true, ['end'] = true, pageup = true, pagedown = true,
}

local function isOurs(e)
  local ok, v = pcall(function()
    return e:getProperty(hs.eventtap.event.properties.eventSourceUserData)
  end)
  return ok and v == M.TAG
end

-- A key event counts as typing when it would actually produce a character
-- (or delete one). Arrow and function keys sit in the 0xF700 private-use block.
local function isTyping(e, flags)
  if flags.cmd or flags.ctrl then return false end
  local ok, chars = pcall(function() return e:getCharacters(true) end)
  if not ok or type(chars) ~= 'string' or chars == '' then return false end
  local cp = utf8 and utf8.codepoint(chars, 1) or chars:byte(1)
  if cp and cp >= 0xF700 and cp <= 0xF8FF then return false end   -- arrows, F-keys
  if cp == 27 then return false end                                -- escape
  return true
end

-- Which app was frontmost. A selection made in Safari must not still count
-- after you switch to Slack to paste. ~0.05ms.
local function frontBundle()
  local ok, id = pcall(function()
    local a = hs.application.frontmostApplication()
    return a and a:bundleID() or nil
  end)
  return ok and id or nil
end

local function markSelection(kind)
  S.lastSelection = { t = now_ms(), kind = kind, app = frontBundle() }
end

function M.start(config, callbacks)
  cfg = config
  callbacks = callbacks or {}
  onUndo = callbacks.onUndo

  local ev = hs.eventtap.event.types
  tap = hs.eventtap.new({
    ev.leftMouseDown, ev.leftMouseUp, ev.leftMouseDragged,
    ev.keyDown, ev.rightMouseDown, ev.otherMouseDown,
  }, function(e)
    local ok = pcall(function()
      if isOurs(e) then return end
      local t = e:getType()
      local n = now_ms()

      if t == ev.leftMouseDown then
        local p = e:location()
        S.downT, S.downX, S.downY, S.dragging = n, p.x, p.y, false
        local okc, cs = pcall(function()
          return e:getProperty(hs.eventtap.event.properties.mouseEventClickState)
        end)
        S.clickState = (okc and cs) or 1

      elseif t == ev.leftMouseDragged then
        if S.downX then
          local p = e:location()
          local dx, dy = p.x - S.downX, p.y - S.downY
          if (dx * dx + dy * dy) >= (cfg.timing.dragMinPx ^ 2) then S.dragging = true end
        end

      elseif t == ev.leftMouseUp then
        if S.dragging then
          markSelection('drag')
        elseif (S.clickState or 1) >= 2 then
          markSelection(S.clickState >= 3 and 'triple-click' or 'double-click')
        else
          S.lastClick = n            -- a plain click deselects
        end
        S.dragging = false

      elseif t == ev.rightMouseDown or t == ev.otherMouseDown then
        S.lastClick = n

      elseif t == ev.keyDown then
        local flags = e:getFlags() or {}
        local key = hs.keycodes.map[e:getKeyCode()]
        if flags.cmd and key == 'a' then
          markSelection('cmd-a')
        elseif flags.cmd and key == 'z' then
          if onUndo then onUndo(flags.shift and 'redo' or 'undo') end
        elseif flags.shift and ARROWS[key] then
          markSelection('keyboard')
        elseif ARROWS[key] then
          S.lastClick = n            -- a plain caret move deselects
        elseif isTyping(e, flags) then
          S.lastTyping = n
          S.lastTypingApp = frontBundle()
        end
      end
    end)
    if not ok then log.w('gesture tap callback error (ignored)') end
    return false   -- listen only, never swallow
  end)
  tap:start()

  appWatcher = hs.application.watcher.new(function(_, event)
    if event == hs.application.watcher.activated then S.lastFocus = now_ms() end
  end)
  appWatcher:start()

  return M
end

function M.stop()
  if tap then tap:stop() end
  if appWatcher then appWatcher:stop() end
  tap, appWatcher = nil, nil
end

function M.isEnabled() return tap ~= nil and tap:isEnabled() end
function M.reenable() if tap and not tap:isEnabled() then tap:start() end end

-- Called when the app frontmost changes for any reason we noticed elsewhere.
function M.noteFocusChange() S.lastFocus = now_ms() end

function M.snapshot()
  local n = now_ms()
  local sel = S.lastSelection
  local since = sel and (n - sel.t) or nil
  return {
    sinceSelectionMs     = since,
    selectionKind        = sel and sel.kind or nil,
    selectionApp         = sel and sel.app or nil,
    typingApp            = S.lastTypingApp,
    sinceClickMs         = S.lastClick and (n - S.lastClick) or nil,
    sinceTypingMs        = S.lastTyping and (n - S.lastTyping) or nil,
    sinceFocusChangeMs   = S.lastFocus and (n - S.lastFocus) or nil,
    clickAfterSelection  = (sel and S.lastClick and S.lastClick > sel.t) or false,
    typingAfterSelection = (sel and S.lastTyping and S.lastTyping > sel.t) or false,
  }
end

function M.raw() return S end

return M
