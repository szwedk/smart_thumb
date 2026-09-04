-- Minimal pure-Lua JSON encode/decode. No hs.* — used by the tests and
-- tools/replay.lua, and as a fallback when hs.json isn't there.
-- Keys are sorted so output is deterministic.

local M = {}

local ESC = {
  ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
  ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function escape(s)
  return (s:gsub('[%z\1-\31\\"]', function(c)
    return ESC[c] or string.format('\\u%04x', c:byte())
  end))
end

-- True plus length for a dense 1..n array. Empty tables count as arrays,
-- which is fine here: we never encode empty objects.
local function is_array(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= 'number' or k % 1 ~= 0 or k < 1 then return false end
    if k > n then n = k end
  end
  local count = 0
  for _ in pairs(t) do count = count + 1 end
  return count == n, n
end

local function encode_number(v)
  if v ~= v then return 'null' end                  -- NaN
  if v == math.huge or v == -math.huge then return 'null' end
  if math.type and math.type(v) == 'integer' then return tostring(v) end
  if v % 1 == 0 and math.abs(v) < 2 ^ 53 then return string.format('%d', v) end
  return (string.format('%.14g', v))
end

local encode_value

local function encode_table(t, out, seen)
  if seen[t] then error('json: cycle detected') end
  seen[t] = true
  local arr, n = is_array(t)
  if arr then
    out[#out + 1] = '['
    for i = 1, n do
      if i > 1 then out[#out + 1] = ',' end
      encode_value(t[i], out, seen)
    end
    out[#out + 1] = ']'
  else
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    out[#out + 1] = '{'
    for i = 1, #keys do
      if i > 1 then out[#out + 1] = ',' end
      out[#out + 1] = '"' .. escape(keys[i]) .. '":'
      encode_value(t[keys[i]] == nil and t[tonumber(keys[i])] or t[keys[i]], out, seen)
    end
    out[#out + 1] = '}'
  end
  seen[t] = nil
end

encode_value = function(v, out, seen)
  local tv = type(v)
  if v == nil then out[#out + 1] = 'null'
  elseif tv == 'boolean' then out[#out + 1] = tostring(v)
  elseif tv == 'number' then out[#out + 1] = encode_number(v)
  elseif tv == 'string' then out[#out + 1] = '"' .. escape(v) .. '"'
  elseif tv == 'table' then encode_table(v, out, seen)
  else out[#out + 1] = '"<' .. tv .. '>"' end
end

function M.encode(v)
  local out = {}
  encode_value(v, out, {})
  return table.concat(out)
end

-- ---------------------------------------------------------------- decode ---

local function skip_ws(s, i)
  local _, j = s:find('^[ \t\r\n]*', i)
  return j + 1
end

local decode_value

local function decode_string(s, i)
  i = i + 1 -- past the opening quote
  local buf = {}
  while true do
    local c = s:sub(i, i)
    if c == '' then error('json: unterminated string') end
    if c == '"' then return table.concat(buf), i + 1 end
    if c == '\\' then
      local e = s:sub(i + 1, i + 1)
      if e == 'u' then
        local hex = s:sub(i + 2, i + 5)
        local cp = tonumber(hex, 16) or 63
        buf[#buf + 1] = (utf8 and utf8.char or string.char)(cp < 128 and cp or cp)
        i = i + 6
      else
        local map = { n = '\n', t = '\t', r = '\r', b = '\b', f = '\f',
                      ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }
        buf[#buf + 1] = map[e] or e
        i = i + 2
      end
    else
      buf[#buf + 1] = c
      i = i + 1
    end
  end
end

decode_value = function(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == '' then error('json: unexpected end of input') end
  if c == '{' then
    local obj = {}
    i = skip_ws(s, i + 1)
    if s:sub(i, i) == '}' then return obj, i + 1 end
    while true do
      i = skip_ws(s, i)
      if s:sub(i, i) ~= '"' then error('json: expected object key at ' .. i) end
      local k; k, i = decode_string(s, i)
      i = skip_ws(s, i)
      if s:sub(i, i) ~= ':' then error('json: expected ":" at ' .. i) end
      local v; v, i = decode_value(s, i + 1)
      obj[k] = v
      i = skip_ws(s, i)
      local d = s:sub(i, i)
      if d == ',' then i = i + 1
      elseif d == '}' then return obj, i + 1
      else error('json: expected "," or "}" at ' .. i) end
    end
  elseif c == '[' then
    local arr = {}
    i = skip_ws(s, i + 1)
    if s:sub(i, i) == ']' then return arr, i + 1 end
    while true do
      local v; v, i = decode_value(s, i)
      arr[#arr + 1] = v
      i = skip_ws(s, i)
      local d = s:sub(i, i)
      if d == ',' then i = i + 1
      elseif d == ']' then return arr, i + 1
      else error('json: expected "," or "]" at ' .. i) end
    end
  elseif c == '"' then
    return decode_string(s, i)
  elseif s:sub(i, i + 3) == 'true' then return true, i + 4
  elseif s:sub(i, i + 4) == 'false' then return false, i + 5
  elseif s:sub(i, i + 3) == 'null' then return nil, i + 4
  else
    local num = s:match('^%-?%d+%.?%d*[eE]?[%+%-]?%d*', i)
    if not num or num == '' then error('json: unexpected character ' .. c .. ' at ' .. i) end
    return tonumber(num), i + #num
  end
end

function M.decode(s)
  local v, i = decode_value(s, 1)
  return v
end

return M
