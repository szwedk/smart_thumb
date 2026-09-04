#!/usr/bin/env lua
-- The whole test framework. No dependencies, nothing to install.
--   lua tests/run.lua            run everything
--   lua tests/run.lua learner    run only files matching "learner"
local root = (arg[0] and arg[0]:match('^(.*)/tests/run%.lua$')) or '.'
package.path = table.concat({
  root .. '/hammerspoon/?.lua',
  root .. '/hammerspoon/?/init.lua',
  root .. '/hammerspoon/smart_thumb/?.lua',
  root .. '/tests/?.lua',
  package.path,
}, ';')

local json = require('json')

T = { root = root, passed = 0, failed = 0, failures = {}, suite = '' }

function T.suiteName(n)
  T.suite = n
  io.write(('\n  %s\n    '):format(n))
end

function T.test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    T.passed = T.passed + 1
    io.write('.')
  else
    T.failed = T.failed + 1
    T.failures[#T.failures + 1] = { suite = T.suite, name = name, err = tostring(err) }
    io.write('F')
  end
end

local function show(v)
  if type(v) == 'table' then
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. '=' .. tostring(x) end
    table.sort(parts)
    return '{' .. table.concat(parts, ', ') .. '}'
  end
  return tostring(v)
end

function T.eq(actual, expected, msg)
  if actual ~= expected then
    error(('%s\n      expected: %s\n      actual:   %s')
      :format(msg or 'values differ', show(expected), show(actual)), 2)
  end
end

function T.ok(v, msg)
  if not v then error(msg or 'expected a truthy value', 2) end
end

function T.isNil(v, msg)
  if v ~= nil then error((msg or 'expected nil') .. ', got ' .. show(v), 2) end
end

function T.near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 0.001) then
    error(('%s: %s is not within %s of %s'):format(msg or 'not near', a, tol, b), 2)
  end
end

function T.readFile(path)
  local f = assert(io.open(path, 'r'), 'cannot read ' .. path)
  local s = f:read('a'); f:close(); return s
end

function T.fixtureNames()
  local names = {}
  local p = io.popen(('ls %q/tests/fixtures/*.json 2>/dev/null'):format(root))
  for line in p:lines() do names[#names + 1] = line:match('([^/]+)%.json$') end
  p:close()
  table.sort(names)
  return names
end

function T.fixture(name)
  return json.decode(T.readFile(('%s/tests/fixtures/%s.json'):format(root, name)))
end

-- ---------------------------------------------------------------- runner ---

local FILES = {
  'rules_test.lua', 'engine_test.lua', 'learner_test.lua', 'replay_test.lua',
  'store_test.lua',
}
local filter = arg[1]

print('smart_thumb tests')
for _, f in ipairs(FILES) do
  if not filter or f:find(filter, 1, true) then
    dofile(root .. '/tests/' .. f)
  end
end

print('\n')
if T.failed > 0 then
  print(('%d failed, %d passed'):format(T.failed, T.passed))
  for _, f in ipairs(T.failures) do
    print(('\n  FAIL  [%s] %s\n    %s'):format(f.suite, f.name, f.err))
  end
  os.exit(1)
end
print(('all %d tests passed'):format(T.passed))
os.exit(0)
