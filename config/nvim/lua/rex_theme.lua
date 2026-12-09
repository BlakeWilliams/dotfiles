-- rex_theme: a colorscheme built from the terminal's own palette.
--
-- Asks the terminal for its 16 ANSI colors plus default fg/bg (OSC 4/10/11),
-- derives the rest, and re-asks whenever Neovim regains focus, the terminal
-- flips light/dark (mode 2031, handled by Neovim re-sourcing the scheme), on
-- SIGUSR1, or on :RexThemeRefresh. The last palette is cached so startup
-- paints right away instead of flashing.

local M = {}

local cache_file = vim.fn.stdpath("cache") .. "/rex-theme-palette.json"

-- Used only if the terminal never answers and nothing is cached.
local fallback = {
  bg = "#161210", fg = "#decfc4",
  "#2a2421", "#d76e4f", "#9cad6e", "#d9a85b", "#919eb1", "#b98aa8", "#7fab9e", "#c9bbae",
  "#5c524b", "#e8866a", "#b1c283", "#ebbd73", "#a9b5c6", "#cda0bd", "#96c2b5", "#decfc4",
}

-- Palette helpers ----------------------------------------------------------

local function rgb(hex)
  hex = hex:gsub("#", "")
  return tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
end

-- Mix color a toward b by t (0 = a, 1 = b).
local function blend(a, b, t)
  local ar, ag, ab = rgb(a)
  local br, bg, bb = rgb(b)
  local function mix(x, y) return math.floor(x + (y - x) * t + 0.5) end
  return string.format("#%02x%02x%02x", mix(ar, br), mix(ag, bg), mix(ab, bb))
end

local function luminance(hex)
  local r, g, b = rgb(hex)
  return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
end

-- "rgb:RRRR/GGGG/BBBB" components are 1-4 hex digits; scale each to 8 bits.
local function scale(h)
  local n = tonumber(h, 16)
  local max = 16 ^ #h - 1
  return math.floor(n / max * 255 + 0.5)
end

local function parse_rgb(r, g, b)
  return string.format("#%02x%02x%02x", scale(r), scale(g), scale(b))
end

local function read_cache()
  local f = io.open(cache_file, "r")
  if not f then return nil end
  local ok, data = pcall(vim.json.decode, f:read("*a"))
  f:close()
  if not (ok and type(data) == "table" and data.bg and data.fg) then return nil end
  local colors = data.colors
  if type(colors) ~= "table" or #colors ~= 16 then return nil end
  local p = { bg = data.bg, fg = data.fg }
  for i = 1, 16 do p[i] = colors[i] end
  return p
end

local function write_cache(p)
  local f = io.open(cache_file, "w")
  if not f then return end
  local colors = {}
  for i = 1, 16 do colors[i] = p[i] end
  f:write(vim.json.encode({ bg = p.bg, fg = p.fg, colors = colors }))
  f:close()
end

local function same(a, b)
  if not a or not b or a.bg ~= b.bg or a.fg ~= b.fg then return false end
  for i = 1, 16 do if a[i] ~= b[i] then return false end end
  return true
end

-- Highlights ---------------------------------------------------------------

local function highlights(p)
  local bg, fg = p.bg, p.fg
  -- ANSI slots (1-based in Lua: p[1] is color 0)
  local black, red, green, yellow, blue, magenta, cyan, white =
    p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8]
  local gray, bred, bgreen, byellow, bblue, bmagenta, bcyan =
    p[9], p[10], p[11], p[12], p[13], p[14], p[15]
  local orange = blend(red, yellow, 0.5)

  -- Surfaces derived from bg/fg so they track any theme, light or dark.
  local s1 = blend(bg, fg, 0.05) -- cursorline, floats
  local s2 = blend(bg, fg, 0.10) -- statusline, pmenu
  local s3 = blend(bg, fg, 0.18) -- selection
  local s4 = blend(bg, fg, 0.30) -- borders, pmenu thumb
  local muted = blend(bg, fg, 0.45) -- comments-ish, line numbers
  local function tint(c, t) return blend(bg, c, t or 0.18) end

  local hl = {
    -- Editor
    Normal = { fg = fg, bg = bg },
    NormalNC = { link = "Normal" },
    NormalFloat = { fg = fg, bg = bg },
    FloatBorder = { fg = s4, bg = bg },
    FloatTitle = { fg = blue, bg = bg, bold = true },
    Cursor = { fg = bg, bg = fg },
    iCursor = { fg = bg, bg = fg },
    CursorLine = { bg = s1 },
    CursorColumn = { bg = s1 },
    ColorColumn = { bg = s1 },
    CursorLineNr = { fg = red, bold = true },
    LineNr = { fg = muted },
    SignColumn = { bg = bg },
    FoldColumn = { fg = muted, bg = bg },
    Folded = { fg = muted, bg = s1 },
    VertSplit = { fg = s3 },
    WinSeparator = { fg = s3 },
    EndOfBuffer = { fg = bg },
    NonText = { fg = s4 },
    Whitespace = { fg = s4 },
    SpecialKey = { fg = s4 },
    Conceal = { fg = muted },
    Visual = { bg = s3 },
    VisualNOS = { bg = s3 },
    Search = { fg = bg, bg = yellow },
    IncSearch = { fg = bg, bg = orange },
    CurSearch = { link = "IncSearch" },
    Substitute = { fg = bg, bg = red },
    MatchParen = { bg = s4, bold = true },
    StatusLine = { fg = fg, bg = s2 },
    StatusLineNC = { fg = muted, bg = s1 },
    TabLine = { fg = muted, bg = s1 },
    TabLineFill = { bg = s1 },
    TabLineSel = { fg = fg, bg = bg, bold = true },
    WinBar = { fg = fg, bg = bg },
    WinBarNC = { fg = muted, bg = bg },
    Pmenu = { fg = fg, bg = s1 },
    PmenuSel = { bg = s3, bold = true },
    PmenuSbar = { bg = s2 },
    PmenuThumb = { bg = s4 },
    PmenuBorder = { fg = s4, bg = bg },
    WildMenu = { link = "PmenuSel" },
    Directory = { fg = blue },
    Title = { fg = blue, bold = true },
    Question = { fg = green },
    MoreMsg = { fg = green },
    ModeMsg = { fg = fg, bold = true },
    ErrorMsg = { fg = red, bold = true },
    WarningMsg = { fg = yellow },
    QuickFixLine = { bg = s2 },
    SpellBad = { undercurl = true, sp = red },
    SpellCap = { undercurl = true, sp = blue },
    SpellRare = { undercurl = true, sp = magenta },
    SpellLocal = { undercurl = true, sp = cyan },

    -- Syntax
    Comment = { fg = gray, italic = true },
    Constant = { fg = magenta },
    String = { fg = green },
    Character = { fg = green },
    Number = { fg = magenta },
    Boolean = { fg = magenta },
    Float = { fg = magenta },
    Identifier = { fg = fg },
    Function = { fg = blue },
    Statement = { fg = red },
    Conditional = { fg = red },
    Repeat = { fg = red },
    Label = { fg = red },
    Operator = { fg = cyan },
    Keyword = { fg = red },
    Exception = { fg = red },
    PreProc = { fg = orange },
    Include = { fg = red },
    Define = { fg = orange },
    Macro = { fg = orange },
    PreCondit = { fg = orange },
    Type = { fg = yellow },
    StorageClass = { fg = red },
    Structure = { fg = yellow },
    Typedef = { fg = yellow },
    Special = { fg = cyan },
    SpecialChar = { fg = cyan },
    Tag = { fg = blue },
    Delimiter = { fg = muted },
    SpecialComment = { fg = gray, italic = true },
    Debug = { fg = orange },
    Underlined = { underline = true },
    Error = { fg = red },
    Todo = { fg = bg, bg = yellow, bold = true },

    -- Treesitter extras (most @groups already link to the ones above)
    ["@variable"] = { fg = fg },
    ["@variable.builtin"] = { fg = magenta, italic = true },
    ["@variable.parameter"] = { fg = fg, italic = true },
    ["@variable.member"] = { fg = bblue },
    ["@property"] = { fg = bblue },
    ["@constructor"] = { fg = yellow },
    ["@function.builtin"] = { fg = bcyan },
    ["@module"] = { fg = yellow },
    ["@string.escape"] = { fg = cyan },
    ["@string.special"] = { fg = cyan },
    ["@punctuation.bracket"] = { fg = muted },
    ["@punctuation.delimiter"] = { fg = muted },
    ["@tag"] = { fg = red },
    ["@tag.attribute"] = { fg = yellow },
    ["@tag.delimiter"] = { fg = muted },
    ["@markup.heading"] = { fg = blue, bold = true },
    ["@markup.strong"] = { bold = true },
    ["@markup.italic"] = { italic = true },
    ["@markup.link"] = { fg = cyan, underline = true },
    ["@markup.raw"] = { fg = green },
    ["@comment.todo"] = { link = "Todo" },
    ["@comment.error"] = { fg = bg, bg = red, bold = true },
    ["@comment.warning"] = { fg = bg, bg = orange, bold = true },
    ["@comment.note"] = { fg = bg, bg = blue, bold = true },

    -- Diagnostics / LSP
    DiagnosticError = { fg = red },
    DiagnosticWarn = { fg = yellow },
    DiagnosticInfo = { fg = blue },
    DiagnosticHint = { fg = cyan },
    DiagnosticOk = { fg = green },
    DiagnosticVirtualTextError = { fg = red, bg = tint(red, 0.10) },
    DiagnosticVirtualTextWarn = { fg = yellow, bg = tint(yellow, 0.10) },
    DiagnosticVirtualTextInfo = { fg = blue, bg = tint(blue, 0.10) },
    DiagnosticVirtualTextHint = { fg = cyan, bg = tint(cyan, 0.10) },
    DiagnosticUnderlineError = { undercurl = true, sp = red },
    DiagnosticUnderlineWarn = { undercurl = true, sp = yellow },
    DiagnosticUnderlineInfo = { undercurl = true, sp = blue },
    DiagnosticUnderlineHint = { undercurl = true, sp = cyan },
    LspReferenceText = { bg = s2 },
    LspReferenceRead = { bg = s2 },
    LspReferenceWrite = { bg = s2, underline = true },
    LspInlayHint = { fg = muted, italic = true },
    LspSignatureActiveParameter = { fg = orange, bold = true },

    -- Diff / git
    DiffAdd = { bg = tint(green) },
    DiffChange = { bg = tint(blue, 0.12) },
    DiffDelete = { fg = tint(red, 0.6), bg = tint(red) },
    DiffText = { bg = tint(blue, 0.30) },
    Added = { fg = green },
    Changed = { fg = blue },
    Removed = { fg = red },
    diffAdded = { fg = green },
    diffRemoved = { fg = red },
    diffChanged = { fg = blue },
    GitSignsAdd = { fg = green },
    GitSignsChange = { fg = blue },
    GitSignsDelete = { fg = red },

    -- Everforest/gruvbox-style color groups, which other config links to
    Fg = { fg = fg },
    Grey = { fg = gray },
    Red = { fg = red },
    Orange = { fg = orange },
    Yellow = { fg = yellow },
    Green = { fg = green },
    Aqua = { fg = cyan },
    Blue = { fg = blue },
    Purple = { fg = magenta },

    -- Plugins
    TelescopeBorder = { link = "FloatBorder" },
    FzfLuaBorder = { link = "FloatBorder" },
    SnacksPickerBorder = { link = "FloatBorder" },
    NeoTreeNormal = { link = "Normal" },
    NeoTreeNormalNC = { link = "Normal" },
    WhichKeyBorder = { link = "FloatBorder" },
  }
  return hl
end

local function apply(p)
  vim.cmd("highlight clear")
  if vim.fn.exists("syntax_on") == 1 then vim.cmd("syntax reset") end
  vim.g.colors_name = "rex"

  -- Match 'background' to the palette. Only set when it differs: changing it
  -- makes Neovim re-source this colorscheme.
  local want = luminance(p.bg) > 0.5 and "light" or "dark"
  if vim.o.background ~= want then vim.o.background = want end

  for name, spec in pairs(highlights(p)) do
    vim.api.nvim_set_hl(0, name, spec)
  end
  for i = 0, 15 do vim.g["terminal_color_" .. i] = p[i + 1] end
end

-- Terminal queries ---------------------------------------------------------

local function send(seq)
  if vim.api.nvim_ui_send then
    vim.api.nvim_ui_send(seq)
  else
    io.stdout:write(seq)
  end
end

local pending -- in-flight query state, or nil

local function finish(reapply)
  if not pending then return end
  local got, au, timer = pending.got, pending.au, pending.timer
  pending = nil
  pcall(vim.api.nvim_del_autocmd, au)
  if timer then timer:stop(); timer:close() end

  -- Fill anything the terminal didn't answer from what we were showing.
  local base = M.palette or read_cache() or fallback
  local p = { bg = got.bg or base.bg, fg = got.fg or base.fg }
  for i = 1, 16 do p[i] = got[i] or base[i] end

  if not next(got) then return end -- the terminal answered nothing
  if same(p, M.palette) and not reapply then return end

  M.palette = p
  write_cache(p)
  if vim.g.colors_name == "rex" then
    apply(p)
    -- Let ColorScheme listeners (lualine, colorhacks, ...) pick up the change.
    vim.api.nvim_exec_autocmds("ColorScheme", { pattern = "rex", modeline = false })
  end
end

function M.refresh()
  if pending then return end
  local state = { got = {}, count = 0 }
  pending = state

  state.au = vim.api.nvim_create_autocmd("TermResponse", {
    callback = function(ev)
      if pending ~= state then return true end
      local seq = type(ev.data) == "table" and ev.data.sequence or ev.data
      if type(seq) ~= "string" then return end
      local idx, r, g, b = seq:match("^\27%]4;(%d+);rgb:(%x+)/(%x+)/(%x+)")
      if idx then
        state.got[tonumber(idx) + 1] = parse_rgb(r, g, b)
      else
        local which
        which, r, g, b = seq:match("^\27%](1[01]);rgb:(%x+)/(%x+)/(%x+)")
        if not which then return end
        state.got[which == "10" and "fg" or "bg"] = parse_rgb(r, g, b)
      end
      state.count = state.count + 1
      if state.count >= 18 then vim.schedule(finish) end
    end,
  })

  -- Give up waiting after a short while (no answer outside a capable terminal).
  state.timer = vim.uv.new_timer()
  state.timer:start(400, 0, vim.schedule_wrap(function()
    if pending == state then finish() end
  end))

  local q = { "\27]10;?\27\\", "\27]11;?\27\\" }
  for i = 0, 15 do q[#q + 1] = string.format("\27]4;%d;?\27\\", i) end
  send(table.concat(q))
end

-- Entry point for colors/rex.lua -------------------------------------------

local hooked = false

function M.load()
  M.palette = M.palette or read_cache() or fallback
  apply(M.palette)

  if not hooked then
    hooked = true
    -- Inside Rex, drop any colors a program pushed into this pane (the old
    -- SyncTermColors did this) so queries return Rex's theme, not leftovers.
    if vim.env.REX_BLOCK and vim.env.REX_BLOCK ~= "" then
      send("\27]104\27\\\27]110\27\\\27]111\27\\\27]112\27\\")
    end
    local group = vim.api.nvim_create_augroup("RexTheme", { clear = true })
    vim.api.nvim_create_autocmd({ "FocusGained", "VimResume" }, {
      group = group,
      callback = function() if vim.g.colors_name == "rex" then M.refresh() end end,
    })
    -- External nudge: `pkill -USR1 -f 'nvim --embed'` refreshes every
    -- running instance (the signal must reach the --embed server process).
    vim.api.nvim_create_autocmd("Signal", {
      group = group,
      pattern = "SIGUSR1",
      callback = function() if vim.g.colors_name == "rex" then M.refresh() end end,
    })
    vim.api.nvim_create_user_command("RexThemeRefresh", function() M.refresh() end, {})
  end

  -- Ask the terminal for its current colors; repaints only if they changed.
  -- Deferred so it doesn't run while Neovim is still starting up.
  vim.schedule(M.refresh)
end

return M
