-- Synthetic keystrokes, the pasteboard probe, paste-plain and the flip.
--
-- Only ever sends Cmd+C, Cmd+V, Cmd+Z and Cmd+Opt+Shift+V.
-- Every posted event is stamped with gestures.TAG so gestures.lua ignores it.
--
-- Options+ sends the trigger as a four-modifier chord, and macOS merges live
-- modifier state into posted events, so every send waits for the modifiers to
-- lift or our Cmd+C goes out as Cmd+Ctrl+Alt+Shift+C.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local log       = sibling('log')
local gestures  = sibling('gestures')
local clipboard = sibling('clipboard')

local M = {}
local cfg

function M.init(config) cfg = config; return M end

local function now_ms() return hs.timer.absoluteTime() / 1e6 end


local MODS = { 'cmd', 'alt', 'ctrl', 'shift' }

function M.modifiersDown()
  local ok, m = pcall(hs.eventtap.checkKeyboardModifiers)
  if not ok or type(m) ~= 'table' then return {} end
  local out = {}
  for _, k in ipairs(MODS) do if m[k] then out[#out + 1] = k end end
  return out
end

-- Poll for the modifiers to lift. Async: never block the event tap.
function M.whenModifiersClear(cb)
  local budget = cfg.timing.modifierClearMs
  local poll   = cfg.timing.modifierPollMs / 1000
  if #M.modifiersDown() == 0 then return cb(true, 0) end
  local started = now_ms()
  local t
  t = hs.timer.doEvery(poll, function()
    local held = M.modifiersDown()
    local waited = now_ms() - started
    if #held == 0 then
      t:stop(); cb(true, waited)
    elseif waited >= budget then
      t:stop()
      log.w(('modifiers still held after %.0fms (%s); sending anyway')
        :format(waited, table.concat(held, '+')))
      cb(false, waited)
    end
  end)
end


local function postKey(mods, key)
  local props = hs.eventtap.event.properties
  local down = hs.eventtap.event.newKeyEvent(mods, key, true)
  local up   = hs.eventtap.event.newKeyEvent(mods, key, false)
  pcall(function()
    down:setProperty(props.eventSourceUserData, gestures.TAG)
    up:setProperty(props.eventSourceUserData, gestures.TAG)
  end)
  down:post()
  up:post()
end
M.postKey = postKey

-- send({'cmd'}, 'c', cb) -- waits for modifiers, posts, then calls back.
function M.send(mods, key, cb)
  M.whenModifiersClear(function(clean, waited)
    postKey(mods, key)
    if cb then cb(clean, waited) end
  end)
end

function M.copy(cb)  M.send({ 'cmd' }, 'c', cb) end
function M.paste(cb) M.send({ 'cmd' }, 'v', cb) end
function M.undo(cb)  M.send({ 'cmd' }, 'z', cb) end


-- probe(timeoutMs, cb) -- send Cmd+C and watch the pasteboard change counter.
--   cb(copied:boolean, elapsedMs:number)
-- copied == true  -> there was a selection; the copy already happened.
-- copied == false -> nothing was selected; the caller should paste instead.
function M.probe(timeoutMs, cb)
  local before = clipboard.changeCount()
  local pollS  = cfg.timing.probePollMs / 1000
  M.copy(function()
    local started = now_ms()
    local t
    t = hs.timer.doEvery(pollS, function()
      local elapsed = now_ms() - started
      if clipboard.changeCount() ~= before then
        t:stop(); cb(true, elapsed)
      elseif elapsed >= timeoutMs then
        t:stop(); cb(false, elapsed)
      end
    end)
  end)
end


local PLAIN_MENU_ITEMS = {
  { 'Edit', 'Paste and Match Style' },
  { 'Edit', 'Paste and Match Formatting' },
  { 'Edit', 'Paste Text Only' },
  { 'Edit', 'Paste as Plain Text' },
}

-- Returns the menu path an app offers for plain paste, or nil.
function M.findPlainPasteMenu(app)
  if not app then return nil end
  for _, path in ipairs(PLAIN_MENU_ITEMS) do
    local ok, item = pcall(function() return app:findMenuItem(path) end)
    if ok and type(item) == 'table' and item.enabled ~= false then return path end
  end
  return nil
end

-- pastePlain(cb) -- cb(method:string)
function M.pastePlain(cb)
  local app = hs.application.frontmostApplication()
  local path = M.findPlainPasteMenu(app)
  if path then
    M.whenModifiersClear(function()
      local ok = pcall(function() return app:selectMenuItem(path) end)
      if ok then return cb('menu:' .. table.concat(path, ' > ')) end
      M.pastePlainViaSwap(cb)
    end)
    return
  end
  M.pastePlainViaSwap(cb)
end

-- Fallback: put the plain string on the pasteboard, paste, put the original back.
function M.pastePlainViaSwap(cb)
  local s = clipboard.readPlainString()
  if not s or s == '' then return cb('unavailable: no plain text on the clipboard') end
  local saved = clipboard.saveAll()
  clipboard.setPlainString(s)
  M.paste(function()
    hs.timer.doAfter(cfg.timing.pastePlainRestoreMs / 1000, function()
      clipboard.restoreAll(saved)
    end)
    cb('pasteboard swap')
  end)
end

return M
