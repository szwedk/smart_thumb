-- Tells you what just happened.
-- Haptics go through the Haptic Web plugin's local HTTPS server. Optional:
-- if it isn't running, fall back to an on-screen tag near the pointer.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end
local log = sibling('log')

local M = {}

local cfg
local healthy    = false
local waveforms  = nil     -- list reported by the server, once we have it
local transport  = 'http'
local healthTimer, lastCheck, lastError

function M.init(config)
  cfg = config
  transport = (cfg.feedback.transport == 'curl') and 'curl' or 'http'
  if cfg.feedback.haptics then
    M.checkHealth()
    healthTimer = hs.timer.doEvery(cfg.feedback.healthEveryS, function() M.checkHealth() end)
  end
  return M
end

function M.stop()
  if healthTimer then healthTimer:stop() end
  healthTimer = nil
end


local function curl(args, cb)
  local t = hs.task.new('/usr/bin/curl', function(code, out, err)
    if cb then cb(code == 0, out, err) end
  end, args)
  t:start()
  return t
end

function M.checkHealth()
  if not cfg.feedback.haptics then healthy = false; return end
  lastCheck = os.time()
  local url = cfg.feedback.hapticBase .. '/waveforms'

  local function viaCurl()
    curl({ '-sk', '-m', tostring(cfg.feedback.hapticTimeoutS), url }, function(ok, out)
      healthy = ok and out ~= nil and out ~= ''
      transport = 'curl'
      if healthy then
        local okj, list = pcall(function() return hs.json.decode(out) end)
        if okj and type(list) == 'table' then waveforms = list end
        log.i('haptics: Haptic Web reachable over curl')
      else
        lastError = 'unreachable'
      end
    end)
  end

  if cfg.feedback.transport == 'curl' then return viaCurl() end

  hs.http.asyncGet(url, nil, function(status, body)
    if status == 200 then
      healthy, transport = true, 'http'
      local okj, list = pcall(function() return hs.json.decode(body) end)
      if okj and type(list) == 'table' then waveforms = list end
      log.i('haptics: Haptic Web reachable')
    elseif cfg.feedback.transport == 'auto' then
      viaCurl()                      -- TLS trust differences: try curl once
    else
      healthy = false
      lastError = 'http status ' .. tostring(status)
    end
  end)
end

function M.hapticsAvailable() return healthy end
function M.waveforms() return waveforms end

local function fireHaptic(name)
  if not (cfg.feedback.haptics and healthy and name) then return false end
  local url = cfg.feedback.hapticBase .. '/haptic/' .. name
  if transport == 'curl' then
    curl({ '-sk', '-m', tostring(cfg.feedback.hapticTimeoutS), '-X', 'POST', '-d', '', url })
  else
    hs.http.asyncPost(url, '', nil, function(status)
      if status ~= 200 then healthy = false; lastError = 'post status ' .. tostring(status) end
    end)
  end
  return true
end


local activeTag

local function showTag(text)
  if activeTag then pcall(function() activeTag:delete() end); activeTag = nil end
  local ok = pcall(function()
    local p = hs.mouse.absolutePosition()
    local w = math.max(84, 26 + 7.6 * #text)
    local h = 26
    local c = hs.canvas.new({ x = p.x + 18, y = p.y + 18, w = w, h = h })
    c[1] = { type = 'rectangle', action = 'fill',
             roundedRectRadii = { xRadius = 7, yRadius = 7 },
             fillColor = { red = 0, green = 0, blue = 0, alpha = 0.78 } }
    c[2] = { type = 'text', text = text, textSize = 13,
             textColor = { white = 1, alpha = 0.96 }, textAlignment = 'center',
             frame = { x = 0, y = 4, w = w, h = h } }
    c:level(hs.canvas.windowLevels.overlay)
    c:behavior({ 'canJoinAllSpaces', 'stationary' })
    c:show()
    activeTag = c
    hs.timer.doAfter(cfg.feedback.onScreenMs / 1000, function()
      if c then pcall(function() c:delete(0.15) end) end
      if activeTag == c then activeTag = nil end
    end)
  end)
  if not ok then hs.alert.show(text, 0.5) end
end


local LABELS = {
  copy        = 'Copied',
  paste       = 'Pasted',
  paste_plain = 'Pasted plain',
  none        = 'Nothing to copy',
  flip        = 'Flipped',
  error       = 'smart_thumb error',
}

-- signal(kind, overrideLabel)
function M.signal(kind, label)
  local fired = fireHaptic(cfg.feedback.waveforms[kind])
  local mode = cfg.feedback.onScreen
  if mode == 'always' or (mode == 'auto' and not fired) then
    showTag(label or LABELS[kind] or kind)
  end
  if cfg.feedback.sound then pcall(function() hs.sound.getByName('Tink'):play() end) end
end

function M.status()
  return {
    haptics = cfg and cfg.feedback.haptics or false,
    healthy = healthy,
    transport = transport,
    waveforms = waveforms and #waveforms or 0,
    lastCheck = lastCheck,
    lastError = lastError,
  }
end

return M
