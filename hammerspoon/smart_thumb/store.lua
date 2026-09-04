-- Decision log and learned state on disk.
-- Clipboard contents never reach this file: only type names, lengths, booleans.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local json = sibling('json')
local log  = sibling('log')

local M = {}

local cfg, dataDir, logPath, learnedPath
local seq = 0
local bootId = tostring(os.time())

local function encode(v)
  if hs and hs.json then
    local ok, s = pcall(hs.json.encode, v)
    if ok and s then return s end
  end
  return json.encode(v)
end

local function decode(s)
  if hs and hs.json then
    local ok, v = pcall(hs.json.decode, s)
    if ok and v then return v end
  end
  local ok, v = pcall(json.decode, s)
  if ok then return v end
  return nil
end

function M.init(config)
  cfg = config
  dataDir = config.paths.dataDir
  logPath = dataDir .. '/' .. config.paths.log
  learnedPath = dataDir .. '/' .. config.paths.learned
  os.execute(("mkdir -p '%s'"):format(dataDir:gsub("'", "'\\''")))
  return M
end

function M.paths() return { dir = dataDir, log = logPath, learned = learnedPath } end

function M.nextId()
  seq = seq + 1
  return bootId .. '-' .. seq
end

-- Last check before anything reaches disk.
--
-- Underscore-prefixed keys are internal scratch (the clipboard snapshot the
-- flip needs) and must not be logged. Strings over 200 chars are elided --
-- nothing here legitimately needs more than that, so anything bigger is a leak.
--
-- The controller already keeps the snapshot off the record. This is a second
-- barrier so a future change can't put it back by accident.
local MAX_STRING = 200

local function sanitize(v, depth)
  depth = depth or 0
  if depth > 6 then return '<nested too deep>' end
  local t = type(v)
  if t == 'string' then
    if #v > MAX_STRING then return ('<%d chars elided>'):format(#v) end
    return v
  elseif t == 'number' or t == 'boolean' then
    return v
  elseif t == 'table' then
    local out = {}
    for k, x in pairs(v) do
      if not tostring(k):match('^_') then out[k] = sanitize(x, depth + 1) end
    end
    return out
  else
    return '<' .. t .. '>'
  end
end
M.sanitize = sanitize

local function append(rec)
  rec = sanitize(rec)
  local f, err = io.open(logPath, 'a')
  if not f then log.e('cannot open decision log:', err) return false end
  f:write(encode(rec), '\n')
  f:close()
  return true
end

function M.appendDecision(rec)
  rec.kind = 'decision'
  rec.ts = rec.ts or os.time()
  return append(rec)
end

function M.appendCorrection(rec)
  rec.kind = 'correction'
  rec.ts = rec.ts or os.time()
  return append(rec)
end

function M.appendAnomaly(rec)
  rec.kind = 'anomaly'
  rec.ts = rec.ts or os.time()
  return append(rec)
end

function M.loadLearned()
  local f = io.open(learnedPath, 'r')
  if not f then return nil end
  local s = f:read('a')
  f:close()
  if not s or s == '' then return nil end
  local v = decode(s)
  if type(v) ~= 'table' then
    log.w('learned.json is unreadable, starting fresh')
    return nil
  end
  return v
end

function M.saveLearned(state)
  local tmp = learnedPath .. '.tmp'
  local f, err = io.open(tmp, 'w')
  if not f then log.e('cannot write learned state:', err) return false end
  f:write(encode(state))
  f:close()
  os.remove(learnedPath)
  local ok = os.rename(tmp, learnedPath)
  return ok and true or false
end

return M
