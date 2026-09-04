-- trigger.lua -- owns the trigger keystroke Logi Options+ sends.
-- Consumes the key so no app ever sees it, and turns the raw down/up stream
-- into one of: tap, double, triple, hold.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end
local log = sibling('log')

local M = {}

local NORMALISE = {
  cmd = 'cmd', command = 'cmd', ['⌘'] = 'cmd',
  alt = 'alt', option = 'alt', opt = 'alt', ['⌥'] = 'alt',
  ctrl = 'ctrl', control = 'ctrl', ['⌃'] = 'ctrl',
  shift = 'shift', ['⇧'] = 'shift',
}
local ALL_MODS = { 'cmd', 'alt', 'ctrl', 'shift' }

local cfg, onGesture, onArmed, tap, keyCode, want
local S = { count = 0, lastUpT = 0, downT = nil, keyDown = false, held = false,
            holdTimer = nil, repeats = 0 }
-- Diagnostics for tools/press.sh and the menubar: does Options+ actually
-- deliver a held button?
local D = { presses = 0, maxDurationMs = 0, sawAutorepeat = false, lastDurationMs = nil }

local function now_ms() return hs.timer.absoluteTime() / 1e6 end

local function wantedMods(mods)
  local w = {}
  for _, m in ipairs(ALL_MODS) do w[m] = false end
  for _, m in ipairs(mods or {}) do
    local n = NORMALISE[tostring(m):lower()]
    if n then w[n] = true else log.w('unknown modifier in config.trigger.mods:', m) end
  end
  return w
end

local function flagsMatch(e)
  local f = e:getFlags() or {}
  for _, m in ipairs(ALL_MODS) do
    if want[m] ~= ((f[m] and true) or false) then return false end
  end
  return true      -- 'fn' is deliberately ignored: F-keys may carry it
end

local function isAutorepeat(e)
  local ok, v = pcall(function()
    return e:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat)
  end)
  return ok and v == 1
end

local function fire(gesture, info)
  if onGesture then
    local ok, err = pcall(onGesture, gesture, info)
    if not ok then log.e('gesture handler error:', err) end
  end
end

local function cancelHold()
  if S.holdTimer then S.holdTimer:stop(); S.holdTimer = nil end
end

local function onDown(e)
  if isAutorepeat(e) then
    S.repeats = S.repeats + 1
    D.sawAutorepeat = true
    return
  end
  local n = now_ms()
  S.keyDown, S.held, S.repeats, S.downT = true, false, 0, n
  D.presses = D.presses + 1

  if S.count > 0 and (n - S.lastUpT) <= cfg.timing.multiPressGapMs then
    S.count = S.count + 1
  else
    S.count = 1
  end

  local holdWanted = cfg.gestures.pastePlain == 'hold' or cfg.gestures.pastePlain == 'both'
  if holdWanted and cfg.timing.actOnRelease then
    cancelHold()
    -- Arm here, act on release. Firing now would send Cmd+V while the button
    -- and its whole modifier chord are still down.
    S.holdTimer = hs.timer.doAfter(cfg.timing.holdMs / 1000, function()
      if S.keyDown then
        S.held = true
        S.count = 0
        if onArmed then pcall(onArmed) end
      end
    end)
  end

  if not cfg.timing.actOnRelease then
    local c = S.count
    if c >= 3 then S.count = 0; fire('triple')
    elseif c == 2 then fire('double')
    else fire('tap') end
  end
end

local function onUp(e)
  local n = now_ms()
  S.keyDown = false
  cancelHold()
  local dur = S.downT and (n - S.downT) or 0
  D.lastDurationMs = dur
  if dur > D.maxDurationMs then D.maxDurationMs = dur end
  S.lastUpT = n

  if not cfg.timing.actOnRelease then return end

  local holdWanted = cfg.gestures.pastePlain == 'hold' or cfg.gestures.pastePlain == 'both'
  if S.held or (holdWanted and dur >= cfg.timing.holdMs) then
    S.held = false
    S.count = 0
    return fire('hold', { durationMs = dur })
  end

  local c = S.count
  if c >= 3 then S.count = 0; fire('triple', { durationMs = dur })
  elseif c == 2 then fire('double', { durationMs = dur })
  else fire('tap', { durationMs = dur }) end
end

function M.start(config, handler, armedHandler)
  cfg, onGesture, onArmed = config, handler, armedHandler
  want = wantedMods(config.trigger.mods)
  keyCode = hs.keycodes.map[config.trigger.key]
  if not keyCode then
    log.e(('config.trigger.key = %q is not a key this Mac knows. Run tools/capture_trigger.sh.')
      :format(tostring(config.trigger.key)))
    return nil
  end

  local ev = hs.eventtap.event.types
  tap = hs.eventtap.new({ ev.keyDown, ev.keyUp }, function(e)
    if e:getKeyCode() ~= keyCode or not flagsMatch(e) then return false end
    local ok, err = pcall(function()
      if e:getType() == ev.keyDown then onDown(e) else onUp(e) end
    end)
    if not ok then log.e('trigger error:', err) end
    return true      -- consume: no app ever sees the trigger key
  end)
  tap:start()

  log.i(('trigger armed: %s%s (keycode %d)')
    :format(#config.trigger.mods > 0 and (table.concat(config.trigger.mods, '+') .. '+') or '',
            config.trigger.key, keyCode))
  return M
end

function M.stop() if tap then tap:stop() end; tap = nil end
function M.isEnabled() return tap ~= nil and tap:isEnabled() end
function M.reenable() if tap and not tap:isEnabled() then tap:start() end end

function M.diagnostics()
  return {
    presses = D.presses,
    maxDurationMs = D.maxDurationMs,
    lastDurationMs = D.lastDurationMs,
    sawAutorepeat = D.sawAutorepeat,
    holdDetectable = D.maxDurationMs >= 120 or D.sawAutorepeat,
    keyCode = keyCode,
  }
end

-- capture(seconds, cb) -- temporary listen-only tap that reports EVERY keystroke.
-- Used by tools/capture_trigger.sh to find out what Options+ actually sends.
function M.capture(seconds, cb)
  local seen = {}
  local ev = hs.eventtap.event.types
  local ct
  ct = hs.eventtap.new({ ev.keyDown }, function(e)
    local f = e:getFlags() or {}
    local mods = {}
    for _, m in ipairs(ALL_MODS) do if f[m] then mods[#mods + 1] = m end end
    seen[#seen + 1] = {
      keyCode = e:getKeyCode(),
      key = hs.keycodes.map[e:getKeyCode()] or ('keycode-' .. e:getKeyCode()),
      mods = mods,
      autorepeat = isAutorepeat(e),
      atMs = now_ms(),
    }
    return false
  end)
  ct:start()
  hs.timer.doAfter(seconds, function() ct:stop(); cb(seen) end)
end

return M
