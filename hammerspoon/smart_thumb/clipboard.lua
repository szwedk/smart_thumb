-- Pasteboard facts and the change counter.
-- Reads contents only for paste-plain and flip-restore. Never logs them, never
-- keeps them past the operation.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end
local log = sibling('log')

local M = {}

local watcher, lastChangeAt, onChange

local function now_ms()
  return hs.timer.absoluteTime() / 1e6
end

function M.changeCount()
  local ok, n = pcall(hs.pasteboard.changeCount)
  return ok and n or -1
end

-- Which broad kinds are on the pasteboard. Names only -- no content.
function M.types()
  local ok, t = pcall(hs.pasteboard.typesAvailable)
  if not ok or type(t) ~= 'table' then return {} end
  local names = {}
  for k, v in pairs(t) do if v then names[#names + 1] = k end end
  table.sort(names)
  return names
end

function M.isEmpty()
  local ok, t = pcall(hs.pasteboard.typesAvailable)
  if not ok or type(t) ~= 'table' then return false end   -- unknown: assume not empty
  return not (t.string or t.styledText or t.URL or t.filenames or t.image or t.sound or t.color)
end

function M.snapshot()
  local types = M.types()
  return {
    empty = M.isEmpty(),
    changeCount = M.changeCount(),
    types = types,
    ageMs = lastChangeAt and (now_ms() - lastChangeAt) or nil,
  }
end

-- Save/restore for flip-after-copy. We never look inside.
-- Image-only pasteboards can be huge, so skip those and say so.
function M.saveAll()
  local ok, t = pcall(hs.pasteboard.typesAvailable)
  if ok and type(t) == 'table' and t.image and not t.string and not t.styledText then
    return { restorable = false, reason = 'image-only pasteboard, not snapshotted' }
  end
  local ok2, data = pcall(hs.pasteboard.readAllData)
  if not ok2 or type(data) ~= 'table' then
    return { restorable = false, reason = 'readAllData failed' }
  end
  return { restorable = true, data = data }
end

function M.restoreAll(blob)
  if not blob or not blob.restorable then return false end
  local ok = pcall(hs.pasteboard.writeAllData, blob.data)
  return ok and true or false
end

function M.readPlainString()
  local ok, s = pcall(hs.pasteboard.readString)
  if ok and type(s) == 'string' then return s end
  return nil
end

function M.setPlainString(s)
  local ok = pcall(hs.pasteboard.setContents, s)
  return ok and true or false
end

function M.startWatcher(cb)
  onChange = cb
  lastChangeAt = now_ms()
  local ok, w = pcall(function()
    return hs.pasteboard.watcher.new(function(_)
      lastChangeAt = now_ms()
      if onChange then onChange() end
    end)
  end)
  if ok and w then
    watcher = w
    watcher:start()
  else
    log.w('pasteboard watcher unavailable; clipboard age will be unknown')
  end
  return watcher
end

function M.stopWatcher()
  if watcher then pcall(function() watcher:stop() end) end
  watcher = nil
end

return M
