-- What Accessibility knows about the focused element.
-- Every call is pcall-wrapped and time-boxed so a hung AX call can't freeze the
-- event tap. An app that answers nothing gives ax.ok = false and the ladder
-- falls through to the gesture and probe rules.
local _ARG = ...
local _PKG = type(_ARG) == 'string' and _ARG:match('^(.*)%.[^.]+$') or nil
local function sibling(n) return require(_PKG and (_PKG .. '.' .. n) or n) end
local log = sibling('log')

local M = {}

-- Roles that are editable by definition.
local EDITABLE_ROLES = {
  AXTextField = true, AXTextArea = true, AXComboBox = true, AXSearchField = true,
}

-- Answer AXSelectedTextRange but are NOT editable. AXWebArea answers it, so
-- without this list R5 would paste into any web page you're reading.
local NEVER_EDITABLE = {
  AXWebArea = true, AXStaticText = true, AXGroup = true, AXScrollArea = true,
  AXList = true, AXTable = true, AXOutline = true, AXBrowser = true,
  AXRow = true, AXCell = true, AXImage = true, AXSplitGroup = true,
  AXWindow = true, AXApplication = true, AXToolbar = true, AXMenuBar = true,
}

local function attr(el, name)
  local ok, v = pcall(function() return el:attributeValue(name) end)
  if ok then return v end
  return nil
end
M.attr = attr

local function rangeLength(v)
  if type(v) ~= 'table' then return nil end
  local n = v.len or v.length or v[2]
  if type(n) == 'number' then return n end
  return nil
end

local function countCells(el)
  for _, name in ipairs({ 'AXSelectedCells', 'AXSelectedRows', 'AXSelectedChildren' }) do
    local v = attr(el, name)
    if type(v) == 'table' then return #v, name end
  end
  return nil, nil
end

-- setTimeout on the system-wide element sets the AX timeout for the whole
-- process, not just for us, so set it once at startup. Worth knowing if you
-- have other Accessibility code in your Hammerspoon config.
local globalTimeoutSet = false

function M.setGlobalTimeout(timeoutS)
  local ok, sys = pcall(hs.axuielement.systemWideElement)
  if ok and sys then
    pcall(function() sys:setTimeout(timeoutS or 0.03) end)
    globalTimeoutSet = true
  end
  return globalTimeoutSet
end

function M.focusedElement(timeoutS)
  if not (hs and hs.axuielement) then return nil, 'hs.axuielement unavailable' end
  local ok, sys = pcall(hs.axuielement.systemWideElement)
  if not ok or not sys then return nil, 'no system-wide element' end
  if not globalTimeoutSet then M.setGlobalTimeout(timeoutS) end
  local el = attr(sys, 'AXFocusedUIElement')
  if not el then return nil, 'no AXFocusedUIElement' end
  pcall(function() el:setTimeout(timeoutS or 0.03) end)
  return el
end

-- snapshot(opts) -> the ctx.ax table consumed by rules.lua
--   opts.timeoutS     hard cap per AX call
--   opts.spreadsheet  also try to count selected cells
--   opts.axBlind      the app lies about selection; report ok = false
function M.snapshot(opts)
  opts = opts or {}
  local t = { ok = false, unknown = true }

  if opts.axBlind then
    -- false, not nil: R8's never-probe-a-secure-field guard reads this.
    t.secure = false
    t.reason = 'Accessibility is not trusted for this app (canvas editor)'
    return t
  end

  local el, err = M.focusedElement(opts.timeoutS)
  if not el then
    t.secure = false
    t.reason = err
    return t
  end

  t.ok, t.unknown = true, false
  t.role    = attr(el, 'AXRole')
  t.subrole = attr(el, 'AXSubrole')
  t.secure  = (t.role == 'AXSecureTextField') or (t.subrole == 'AXSecureTextField') or false

  -- Apps answer one attribute, the other, or disagree. Take the larger: a
  -- false "nothing selected" is the more expensive mistake.
  local selText  = attr(el, 'AXSelectedText')
  local selRange = rangeLength(attr(el, 'AXSelectedTextRange'))
  local lenText  = (type(selText) == 'string') and #selText or nil
  t.selectedTextLength  = lenText
  t.selectedRangeLength = selRange
  if lenText and selRange then t.selectionLength = math.max(lenText, selRange)
  elseif lenText then t.selectionLength = lenText
  elseif selRange then t.selectionLength = selRange
  else t.selectionLength = nil end

  -- Editability, plus how we decided, for the Why? trace.
  if EDITABLE_ROLES[t.role] then
    t.editable, t.editableSource = true, 'role'
  elseif NEVER_EDITABLE[t.role] then
    t.editable, t.editableSource = false, 'role is never editable'
  else
    local ok, settable = pcall(function() return el:isAttributeSettable('AXValue') end)
    if ok and settable then
      t.editable, t.editableSource = true, 'AXValue is settable'
    elseif selRange ~= nil then
      t.editable, t.editableSource = true, 'answers AXSelectedTextRange'
    else
      t.editable, t.editableSource = false, 'no editable signal'
    end
  end

  if opts.spreadsheet then
    local n, src = countCells(el)
    t.selectedCellCount, t.selectedCellSource = n, src
  end

  return t
end

-- describe() -- verbose dump for tools/inspect_focus.sh and fixture capture.
function M.describe(timeoutS)
  local el, err = M.focusedElement(timeoutS)
  if not el then return { error = err } end
  local out = {}
  local names = attr(el, 'AXAttributeNames')
  out.attributeNames = type(names) == 'table' and names or nil
  for _, n in ipairs({ 'AXRole', 'AXSubrole', 'AXRoleDescription', 'AXIdentifier',
                       'AXTitle', 'AXPlaceholderValue', 'AXHelp', 'AXEnabled',
                       'AXFocused', 'AXNumberOfCharacters' }) do
    local v = attr(el, n)
    if v ~= nil and type(v) ~= 'table' and type(v) ~= 'userdata' then out[n] = v end
  end
  local sel = attr(el, 'AXSelectedText')
  -- length only; the selected text itself is never recorded
  out.AXSelectedText_length = type(sel) == 'string' and #sel or nil
  out.AXSelectedTextRange_length = rangeLength(attr(el, 'AXSelectedTextRange'))
  local ok, settable = pcall(function() return el:isAttributeSettable('AXValue') end)
  out.AXValue_settable = ok and settable or false
  local parent = attr(el, 'AXParent')
  if parent then out.parentRole = attr(parent, 'AXRole') end
  return out
end

return M
