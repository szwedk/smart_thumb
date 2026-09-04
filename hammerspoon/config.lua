-- config.lua -- everything tunable, in one place. Pure data: no hs.* calls, so
-- the tests can load it too. Learned state overlays these values; it never
-- replaces them, so deleting learned.json returns you to exactly this file.

local M = {}

-- ------------------------------------------------------------------ trigger
-- What Logi Options+ sends when you press the Haptic Sense Panel.
-- Record this exact combination in Options+ > Mouse > (thumb button) > Keystroke.
-- Hyper (control-option-command-shift) + F13: four modifiers make an app
-- collision essentially impossible, and F13 is recordable on Apple full-size
-- keyboards. If your keyboard cannot emit F13, run tools/capture_trigger.sh,
-- press the button, and paste what it prints here.
M.trigger = {
  mods = { 'ctrl', 'alt', 'cmd', 'shift' },
  key  = 'f13',
}

-- ------------------------------------------------------------------- timing
M.timing = {
  actOnRelease       = true,  -- act on key-up so a hold is distinguishable
  multiPressGapMs    = 400,   -- second press within this = flip
  holdMs             = 500,   -- held this long = paste plain
  selectionWindowMs  = 4000,  -- R4 window W (learned per app)
  typingWindowMs     = 2000,  -- R6 window
  probeTimeoutMs     = 220,   -- R8 budget T (learned per app)
  probePollMs        = 15,
  lateCopyMs         = 300,   -- clipboard change after a PASTE = anomaly
  dragMinPx          = 8,     -- drag shorter than this is a click, not a select
  undoCorrectionMs   = 3000,  -- Cmd+Z within this after our paste = weak correction
  pastePlainRestoreMs= 300,
  modifierClearMs    = 250,   -- wait for Options+'s modifiers to lift before Cmd+C
  modifierPollMs     = 10,
  axTimeoutS         = 0.03,  -- hard cap on any Accessibility call
  tapWatchdogS       = 5,     -- re-enable event taps macOS disabled on us
}

-- ----------------------------------------------------------------- gestures
-- Which gesture maps to paste-plain. "hold" is the default; if M0 shows that
-- Options+ sends a single instant down+up (no detectable hold), switch to
-- "triple" -- three presses inside multiPressGapMs. See docs/SETUP_OPTIONS_PLUS.md.
M.gestures = {
  pastePlain = 'hold',        -- 'hold' | 'triple' | 'both' | 'off'
  flip       = 'double',      -- 'double' | 'off'
}

-- ----------------------------------------------------------------- feedback
M.feedback = {
  haptics       = true,
  hapticBase    = 'https://local.jmw.nz:41443',
  hapticTimeoutS= 1,
  healthEveryS  = 300,
  transport     = 'auto',     -- 'auto' | 'http' | 'curl'
  waveforms = {
    copy       = 'sharp_state_change',
    paste      = 'completed',
    paste_plain= 'damp_collision',
    none       = 'knock',
    flip       = 'damp_state_change',
    error      = 'sharp_collision',
  },
  onScreen      = 'auto',     -- 'auto' (only when haptics are down) | 'always' | 'off'
  onScreenMs    = 500,
  sound         = false,
}

-- ----------------------------------------------------------------- learning
M.learning = {
  enabled     = true,
  minFirings  = 8,
  trustFloor  = 0.7,
  minSamples  = 5,
  selectionClamp = { 1500, 8000 },
  probeClamp     = { 120, 400 },
  probeBumpMs    = 60,
  probeBumpCapMs = 200,
  sampleCap      = 60,
}

-- --------------------------------------------------------------------- apps
-- Bundle IDs verified on this machine with `osascript -e 'id of app "..."'`.
-- Per-app keys:
--   noProbe      R8 is skipped (app copies the whole line on an empty selection)
--   spreadsheet  a single selected cell is not a copy signal
--   axBlind      Accessibility is untrustworthy here; skip R3 and R5
--   pastePlain   a plain tap pastes as plain text in this app
--   browser      refine with the window title (see titleRules)
--   disableRules { 'R4', ... } switched off permanently, not by the learner
M.apps = {
  -- Editors that copy the current line when nothing is selected. Probing here
  -- would silently copy a line instead of pasting into it.
  ['com.microsoft.VSCode']            = { noProbe = true, name = 'VS Code' },
  ['com.todesktop.230313mzl4w4u92']   = { noProbe = true, name = 'Cursor' },
  ['com.sublimetext.4']               = { noProbe = true, name = 'Sublime Text' },
  ['com.sublimetext.3']               = { noProbe = true, name = 'Sublime Text 3' },
  ['com.jetbrains.intellij']          = { noProbe = true, name = 'IntelliJ IDEA' },
  ['com.jetbrains.intellij.ce']       = { noProbe = true, name = 'IntelliJ IDEA CE' },
  ['com.jetbrains.pycharm']           = { noProbe = true, name = 'PyCharm' },
  ['com.jetbrains.WebStorm']          = { noProbe = true, name = 'WebStorm' },
  ['com.jetbrains.CLion']             = { noProbe = true, name = 'CLion' },
  ['dev.zed.Zed']                     = { noProbe = true, name = 'Zed' },
  ['com.apple.dt.Xcode']              = { noProbe = true, name = 'Xcode' },

  -- Spreadsheets: there is always a selected cell.
  ['com.apple.iWork.Numbers']         = { spreadsheet = true, name = 'Numbers' },
  ['com.microsoft.Excel']             = { spreadsheet = true, name = 'Excel' },

  -- Browsers: Accessibility depth varies by page, so lean on the probe and
  -- refine with the window title.
  ['com.apple.Safari']                = { browser = true, name = 'Safari' },
  ['com.google.Chrome']               = { browser = true, name = 'Chrome' },
  ['com.brave.Browser']               = { browser = true, name = 'Brave' },
  ['com.microsoft.edgemac']           = { browser = true, name = 'Edge' },
  ['company.thebrowser.Browser']      = { browser = true, name = 'Arc' },

  -- Electron apps with partial Accessibility trees.
  ['com.tinyspeck.slackmacgap']       = { name = 'Slack' },
  ['com.anthropic.claudefordesktop']  = { name = 'Claude' },

  -- Terminals: AX exposes very little, the probe is reliable.
  ['com.apple.Terminal']              = { name = 'Terminal' },
  ['com.googlecode.iterm2']           = { name = 'iTerm2' },

  ['com.apple.TextEdit']              = { name = 'TextEdit' },
  ['com.apple.finder']                = { name = 'Finder' },
  ['com.apple.Notes']                 = { name = 'Notes' },
  ['com.apple.mail']                  = { name = 'Mail' },
}

-- Window-title refinements, applied only to apps marked browser = true.
-- Cheap (the title is already in hand) and it is the only way to tell a
-- Google Sheets tab from a Google Docs tab from a plain page.
M.titleRules = {
  { pattern = 'Google Sheets', spreadsheet = true, reason = 'Google Sheets tab' },
  { pattern = 'Google Docs',   axBlind = true,     reason = 'Google Docs is a canvas editor, AX shows no selection' },
  { pattern = 'Google Slides', axBlind = true,     reason = 'Google Slides is a canvas editor' },
  { pattern = 'Figma',         axBlind = true,     reason = 'Figma is a canvas app' },
  { pattern = 'Excel',         spreadsheet = true, reason = 'Excel Online tab' },
}

-- Baseline for every app. A per-app entry above overrides these key by key, so
-- an entry that only sets `name` still inherits everything here. That makes
-- "never probe anywhere unless I explicitly allow it" a one-line change:
--   M.defaultApp = { noProbe = true, ... }
-- As shipped these are all false, so they change nothing.
M.defaultApp = { noProbe = false, spreadsheet = false, axBlind = false,
                 pastePlain = false, browser = false }

-- -------------------------------------------------------------------- paths
M.paths = {
  dataDir  = os.getenv('HOME') .. '/Library/Application Support/smart_thumb',
  log      = 'decisions.jsonl',
  learned  = 'learned.json',
}

-- ------------------------------------------------------------------- misc
M.logLevel = 'info'          -- 'debug' | 'info' | 'warning' | 'error'
M.menubar  = true
M.paused   = false

return M
