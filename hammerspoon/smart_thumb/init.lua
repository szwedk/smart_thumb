-- Entry point. require("smart_thumb").start(require("smart_thumb_config"))
local _PKG = ...
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end

local controller = sibling('controller')
local menubar    = sibling('menubar')
local log        = sibling('log')

local M = {}
local started = false

function M.start(config)
  if started then M.stop() end
  assert(type(config) == 'table', 'smart_thumb.start needs the config table')
  if not hs.accessibilityState() then
    hs.alert.show('smart_thumb needs Accessibility permission', 4)
    log.e('Hammerspoon lacks Accessibility permission. '
      .. 'System Settings > Privacy & Security > Accessibility > enable Hammerspoon.')
    hs.accessibilityState(true)   -- opens the pane
  end
  controller.start(config)
  menubar.start(config, controller)
  started = true
  -- Refresh the menubar glyph after each press without coupling the modules.
  M.menubarTimer = hs.timer.doEvery(1, function() menubar.refresh() end)
  return M
end

function M.stop()
  if M.menubarTimer then M.menubarTimer:stop(); M.menubarTimer = nil end
  menubar.stop()
  controller.stop()
  started = false
end

-- Pass-throughs so the hs command line can drive everything.
function M.press(g)      return controller.press(g) end
function M.why()         return controller.why() end
function M.status()      return controller.status() end
function M.inspect()     return controller.inspect() end
function M.report()      return controller.report() end
function M.flip()        return controller.flip('cli') end
function M.pause(v)      return controller.pause(v) end
function M.capture(s, cb) return controller.capture(s, cb) end
function M.lastCapture()  return controller.lastCapture() end
function M.controller()  return controller end

return M
