#!/usr/bin/env lua
-- tools/replay.lua [decisions.jsonl] -- replay the log through today's rules.
-- The regression check: run this after every rule change.
local root = (arg[0] and arg[0]:match('^(.*)/tools/replay%.lua$')) or '.'
package.path = table.concat({
  root .. '/hammerspoon/?.lua',
  root .. '/hammerspoon/?/init.lua',
  root .. '/hammerspoon/smart_thumb/?.lua',
  package.path,
}, ';')

local json   = require('json')
local replay = require('smart_thumb.replay')

local path = arg[1] or (os.getenv('HOME') .. '/Library/Application Support/smart_thumb/decisions.jsonl')
local f = io.open(path, 'r')
if not f then
  print(('no decision log at %s\npress the button a few times first.'):format(path))
  os.exit(0)
end

local records, bad, n = {}, 0, 0
for line in f:lines() do
  if line:match('%S') then
    n = n + 1
    local ok, rec = pcall(json.decode, line)
    if ok and type(rec) == 'table' then records[#records + 1] = rec else bad = bad + 1 end
  end
end
f:close()

print(('replaying %s'):format(path))
print(('%d lines read%s\n'):format(n, bad > 0 and (', %d unreadable'):format(bad) or ''))
print(replay.format(replay.run(records)))
