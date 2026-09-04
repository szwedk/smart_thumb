-- The barrier that keeps the clipboard off the disk.
--
-- The flip's clipboard snapshot used to ride along on the decision record and
-- got written to decisions.jsonl. The controller no longer puts it there;
-- these check the store would refuse it anyway.
local store = require('smart_thumb.store')
local json  = require('smart_thumb.json')

T.suiteName('store (privacy barrier)')

local sanitize = store.sanitize

T.test('underscore-prefixed keys never survive', function()
  local out = sanitize({ id = 'x', action = 'copy', _saved = { data = { ['public.rtf'] = 'secret' } } })
  T.eq(out.id, 'x')
  T.isNil(out._saved, 'internal scratch must not reach the log')
end)

T.test('a nested clipboard blob cannot sneak through', function()
  local rec = { id = 'x', features = { _blob = ('p'):rep(5000) } }
  local blob = json.encode(sanitize(rec))
  T.ok(not blob:find('pppp', 1, true), 'no part of the payload may appear')
end)

T.test('long strings are elided, not written', function()
  local secret = ('hunter2'):rep(500)
  local out = sanitize({ id = 'x', note = secret })
  T.ok(out.note:find('elided'), 'expected an elision marker, got: ' .. tostring(out.note):sub(1, 40))
  T.ok(not out.note:find('hunter2', 1, true), 'the content must not survive')
end)

T.test('short strings pass through untouched', function()
  T.eq(sanitize({ role = 'AXTextArea' }).role, 'AXTextArea')
end)

T.test('numbers and booleans are preserved exactly', function()
  local out = sanitize({ ms = 12.5, ok = true, n = 3 })
  T.eq(out.ms, 12.5); T.eq(out.ok, true); T.eq(out.n, 3)
end)

T.test('userdata is stringified rather than crashing the encoder', function()
  local out = sanitize({ handle = io.stdout })
  T.eq(type(out.handle), 'string')
  T.ok(out.handle:find('userdata'))
end)

T.test('a pathological nesting depth terminates', function()
  local deep = {}
  local cur = deep
  for _ = 1, 40 do cur.next = {}; cur = cur.next end
  local out = sanitize(deep)
  T.ok(json.encode(out):len() < 500, 'deep nesting must be truncated, not unrolled')
end)

T.test('a realistic decision record survives intact', function()
  local rec = {
    id = 'boot-7', app = 'com.apple.TextEdit', appName = 'TextEdit',
    rule = 'R3', action = 'copy', contextMs = 4.2, totalMs = 231.7,
    features = { ax_ok = true, ax_role = 'AXTextArea', ax_selection_length = 12,
                 clip_types = { 'string', 'styledText' } },
  }
  local out = sanitize(rec)
  T.eq(out.rule, 'R3')
  T.eq(out.features.ax_role, 'AXTextArea')
  T.eq(out.features.clip_types[2], 'styledText')
  T.eq(out.totalMs, 231.7)
end)

T.test('the exact leak that happened is now blocked', function()
  -- Faithful reproduction: what clipboard.saveAll() returns, on the record.
  local rec = {
    id = 'leak', app = 'com.apple.Safari', action = 'copy', rule = 'R8',
    _saved = { restorable = true, data = {
      ['public.utf8-plain-text'] = 'correct-horse-battery-staple',
      ['public.rtf'] = ('{\\rtf1\\ansi some private document text}'):rep(200),
    } },
  }
  local line = json.encode(sanitize(rec))
  T.ok(not line:find('correct%-horse'), 'the password must not be in the log line')
  T.ok(not line:find('rtf1', 1, true), 'no clipboard flavour may be in the log line')
  T.ok(#line < 300, 'the line should be a normal decision record, got ' .. #line .. ' bytes')
end)
