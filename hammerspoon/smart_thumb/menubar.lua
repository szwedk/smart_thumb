-- Menubar item: last decision, Why?, and the switches.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end
local store = sibling('store')

local M = {}
local bar, ctrl, cfg

local GLYPHS = { copy = '⌥', paste = '⌦', none = '·', paused = '⏸' }

local function title()
  if ctrl.isPaused() then return '⏸' end
  local s = ctrl.status()
  if s.lastAction == 'copy' then return '⧉' end
  if s.lastAction == 'paste' then return '⤓' end
  return '◇'
end

local function shorten(s, n)
  s = (s or ''):gsub('\n.*', '')
  if #s <= n then return s end
  return s:sub(1, n - 1) .. '…'
end

local function menu()
  local s = ctrl.status()
  local d = ctrl.lastDecisionObj
  local items = {}

  if d then
    items[#items + 1] = { title = ('Last: %s — %s'):format(d.action:upper(), d.rule),
                          disabled = true }
    items[#items + 1] = { title = '   ' .. shorten(d.reason, 60), disabled = true }
  else
    items[#items + 1] = { title = 'No decisions yet', disabled = true }
  end
  items[#items + 1] = { title = '-' }
  items[#items + 1] = { title = 'Why?', fn = function()
    hs.alert.closeAll()
    hs.dialog.blockAlert('Why smart_thumb did that', ctrl.why(), 'OK')
  end }
  items[#items + 1] = { title = 'Flip last decision', fn = function() ctrl.flip('menu') end }
  items[#items + 1] = { title = '-' }
  items[#items + 1] = { title = ctrl.isPaused() and 'Resume' or 'Pause',
                        fn = function() ctrl.pause(); M.refresh() end }
  items[#items + 1] = {
    title = 'Haptics', checked = cfg.feedback.haptics,
    fn = function() cfg.feedback.haptics = not cfg.feedback.haptics; M.refresh() end,
  }
  items[#items + 1] = {
    title = 'Learning', checked = cfg.learning.enabled,
    fn = function() cfg.learning.enabled = not cfg.learning.enabled; M.refresh() end,
  }
  items[#items + 1] = { title = '-' }
  items[#items + 1] = { title = ('%d presses · %d copy · %d paste · %d nothing · %d flip')
    :format(s.stats.presses, s.stats.copies, s.stats.pastes, s.stats.nothings, s.stats.flips),
    disabled = true }
  items[#items + 1] = { title = ('haptics: %s%s'):format(
      s.feedback.healthy and ('reachable (' .. s.feedback.transport .. ')') or 'not running',
      s.feedback.waveforms > 0 and (', ' .. s.feedback.waveforms .. ' waveforms') or ''),
    disabled = true }
  items[#items + 1] = { title = ('trigger: %d presses, hold %s')
    :format(s.trigger.presses or 0, s.trigger.holdDetectable and 'detectable' or 'not seen yet'),
    disabled = true }
  items[#items + 1] = { title = '-' }
  items[#items + 1] = { title = 'Open decision log', fn = function()
    hs.execute(('open -a Console %q'):format(store.paths().log))
  end }
  items[#items + 1] = { title = 'Reveal data folder', fn = function()
    hs.execute(('open %q'):format(store.paths().dir))
  end }
  items[#items + 1] = { title = 'Reload Hammerspoon', fn = function() hs.reload() end }
  return items
end

function M.start(config, controller)
  cfg, ctrl = config, controller
  if not config.menubar then return M end
  bar = hs.menubar.new()
  if not bar then return M end
  bar:setTitle(title())
  bar:setMenu(menu)
  return M
end

function M.refresh() if bar then bar:setTitle(title()) end end
function M.stop() if bar then bar:delete() end; bar = nil end

return M
