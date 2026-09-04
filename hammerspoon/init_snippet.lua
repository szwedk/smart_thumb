-- Add this block to ~/.hammerspoon/init.lua.
-- install.sh writes it for you, between the markers, and is safe to run twice.

-- >>> smart_thumb >>>
require('hs.ipc')
if hs.ipc.cliStatus and not hs.ipc.cliStatus('/opt/homebrew') then
  pcall(function() hs.ipc.cliInstall('/opt/homebrew') end)
end
smartThumb = require('smart_thumb')
smartThumb.start(require('smart_thumb_config'))
-- <<< smart_thumb <<<

-- Notes:
--   * `smartThumb` is deliberately a global so the `hs` command line can reach
--     it:  hs -c "smartThumb.why()"
--   * install.sh symlinks the repo into ~/.hammerspoon:
--       ~/.hammerspoon/smart_thumb            -> hammerspoon/smart_thumb/
--       ~/.hammerspoon/smart_thumb_config.lua -> hammerspoon/config.lua
--     so editing the repo edits the live config. No copy step, nothing to
--     forget to sync.
