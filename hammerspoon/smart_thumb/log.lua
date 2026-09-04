-- Leveled logging. Uses hs.logger inside Hammerspoon, print otherwise.
local M = {}
local LEVELS = { debug = 1, info = 2, warning = 3, error = 4 }
local current = 2
local logger = nil

function M.setup(level)
  current = LEVELS[level or 'info'] or 2
  if hs and hs.logger then
    logger = hs.logger.new('smart_thumb', level or 'info')
  end
end

local function emit(level, fn, ...)
  if LEVELS[level] < current then return end
  local parts = {}
  for i = 1, select('#', ...) do
    local v = select(i, ...)
    parts[#parts + 1] = type(v) == 'table' and (hs and hs.inspect and hs.inspect(v) or '<table>') or tostring(v)
  end
  local msg = table.concat(parts, ' ')
  if logger then logger[fn](logger, msg) else print(('[smart_thumb %s] %s'):format(level, msg)) end
end

function M.d(...) emit('debug', 'd', ...) end
function M.i(...) emit('info', 'i', ...) end
function M.w(...) emit('warning', 'w', ...) end
function M.e(...) emit('error', 'e', ...) end

return M
