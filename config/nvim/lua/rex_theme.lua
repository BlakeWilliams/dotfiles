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

-- Color math ----------------------------------------------------------------
--
-- Mixing and lightness changes happen in OKLab, so steps look even to the eye
-- and hues don't drift. Contrast checks use the WCAG 2 ratio on sRGB
-- luminance.

local function rgb(hex)
  hex = hex:gsub("#", "")
  return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

local function hex(r, g, b)
  local function c(x) return math.floor(math.max(0, math.min(1, x)) * 255 + 0.5) end
  return string.format("#%02x%02x%02x", c(r), c(g), c(b))
end

local function to_linear(c) return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4 end
local function to_srgb(c) return c <= 0.0031308 and c * 12.92 or 1.055 * c ^ (1 / 2.4) - 0.055 end
local function cbrt(x) return x < 0 and -((-x) ^ (1 / 3)) or x ^ (1 / 3) end

local function to_oklab(color)
  local r, g, b = rgb(color)
  r, g, b = to_linear(r), to_linear(g), to_linear(b)
  local l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  local m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  local s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
end

local function oklab_to_linear(L, a, b)
  local l = (L + 0.3963377774 * a + 0.2158037573 * b) ^ 3
  local m = (L - 0.1055613458 * a - 0.0638541728 * b) ^ 3
  local s = (L - 0.0894841775 * a - 1.2914855480 * b) ^ 3
  return 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
end

-- Back to hex; if the color falls outside sRGB, shed chroma (keeping hue and
-- lightness) until it fits.
local function from_oklab(L, a, b)
  local function fits(r, g, bl)
    local e = 1e-4
    return r >= -e and r <= 1 + e and g >= -e and g <= 1 + e and bl >= -e and bl <= 1 + e
  end
  local r, g, bl = oklab_to_linear(L, a, b)
  if not fits(r, g, bl) then
    local lo, hi = 0, 1
    for _ = 1, 20 do
      local k = (lo + hi) / 2
      if fits(oklab_to_linear(L, a * k, b * k)) then lo = k else hi = k end
    end
    r, g, bl = oklab_to_linear(L, a * lo, b * lo)
  end
  local function clamp(x) return math.max(0, math.min(1, x)) end
  return hex(to_srgb(clamp(r)), to_srgb(clamp(g)), to_srgb(clamp(bl)))
end

-- Mix color a toward b by t (0 = a, 1 = b), in OKLab.
local function blend(a, b, t)
  local L1, a1, b1 = to_oklab(a)
  local L2, a2, b2 = to_oklab(b)
  return from_oklab(L1 + (L2 - L1) * t, a1 + (a2 - a1) * t, b1 + (b2 - b1) * t)
end

-- WCAG relative luminance and contrast ratio (1 to 21).
local function luminance(color)
  local r, g, b = rgb(color)
  return 0.2126 * to_linear(r) + 0.7152 * to_linear(g) + 0.0722 * to_linear(b)
end

local function contrast(a, b)
  local la, lb = luminance(a), luminance(b)
  if la < lb then la, lb = lb, la end
  return (la + 0.05) / (lb + 0.05)
end

-- Shift fg's lightness away from bg (keeping its hue) until it reaches the
-- target contrast ratio. Leaves fg alone if it already does.
local function ensure(fg, bg, target)
  if contrast(fg, bg) >= target then return fg end
  local L, a, b = to_oklab(fg)
  local bgL = to_oklab(bg)
  local up = L >= bgL
  if up and bgL > 0.75 then up = false end -- no room above a light bg
  if not up and bgL < 0.25 then up = true end -- no room below a dark bg
  local step = up and 0.01 or -0.01
  local best = fg
  for _ = 1, 100 do
    L = L + step
    if L > 1 or L < 0 then break end
    best = from_oklab(L, a, b)
    if contrast(best, bg) >= target then return best end
  end
  -- Out of room: fall back to whichever of black/white reads better.
  return contrast("#ffffff", bg) >= contrast("#000000", bg) and "#ffffff" or "#000000"
end

-- Text to put on a solid color fill (search matches, statusline mode block).
local function on(fill, light, dark)
  local pick = contrast(light, fill) >= contrast(dark, fill) and light or dark
  return ensure(pick, fill, 4.5)
end

-- A surface between bg and fg at fraction t, nudged further if it's too
-- close to bg to see, and pulled back if body text on it would drop below
-- 4.5:1.
local function surface(bg, fg, t, min_ratio)
  local s = blend(bg, fg, t)
  local tt = t
  while contrast(s, bg) < min_ratio and tt < 0.5 do
    tt = tt + 0.01
    s = blend(bg, fg, tt)
  end
  while contrast(fg, s) < 4.5 and tt > 0.01 do
    tt = tt - 0.01
    s = blend(bg, fg, tt)
  end
  return s
end

M.contrast = contrast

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

-- Roles ---------------------------------------------------------------------
--
-- Turns the raw palette into named roles with contrast guarantees:
--   accents (syntax, diagnostics)  >= 4.5:1 against the cursorline
--   comments                       >= 3.5:1
--   muted text (line numbers ...)  >= 3.0:1
--   borders                        >= 2.0:1
--   faint marks (whitespace ...)   >= 1.5:1
--   body text on every surface     >= 4.5:1
-- Accents are checked against the cursorline (s1), the hardest common
-- background, so they also clear plain bg.

local function roles(p)
  local bg, fg = p.bg, p.fg
  fg = ensure(fg, bg, 7) -- body text: aim for AAA

  local s1 = surface(bg, fg, 0.05, 1.08) -- cursorline, statusline middle
  local s2 = surface(bg, fg, 0.10, 1.18) -- pmenu selection, references
  local s3 = surface(bg, fg, 0.18, 1.40) -- visual selection

  local function accent(c) return ensure(c, s1, 4.5) end

  -- p[1] is ANSI color 0.
  local c = {
    bg = bg, fg = fg, s1 = s1, s2 = s2, s3 = s3,
    red = accent(p[2]), green = accent(p[3]), yellow = accent(p[4]),
    blue = accent(p[5]), magenta = accent(p[6]), cyan = accent(p[7]),
    bred = accent(p[10]), bgreen = accent(p[11]), byellow = accent(p[12]),
    bblue = accent(p[13]), bmagenta = accent(p[14]), bcyan = accent(p[15]),
  }
  c.orange = accent(blend(p[2], p[4], 0.5))
  c.comment = ensure(p[9], s1, 3.5)
  c.muted = ensure(blend(bg, fg, 0.45), s1, 3.0)
  c.border = ensure(blend(bg, fg, 0.25), bg, 2.0)
  c.faint = ensure(blend(bg, fg, 0.15), bg, 1.5)

  -- A background tinted toward color, kept quiet enough that body text on
  -- it still reads at 4.5:1.
  function c.tint(color, t)
    local s = blend(bg, color, t)
    while contrast(fg, s) < 4.5 and t > 0.02 do
      t = t - 0.02
      s = blend(bg, color, t)
    end
    return s
  end

  -- Text for a solid fill of color.
  function c.on(fill) return on(fill, fg, bg) end

  return c
end

-- Highlights ---------------------------------------------------------------

local function highlights(c)
  local bg, fg, s1, s2, s3 = c.bg, c.fg, c.s1, c.s2, c.s3
  local red, green, yellow, blue, magenta, cyan, orange =
    c.red, c.green, c.yellow, c.blue, c.magenta, c.cyan, c.orange
  local muted, comment, border, faint = c.muted, c.comment, c.border, c.faint

  local function vt(color) -- diagnostic virtual text: tinted bg, readable fg
    local b = c.tint(color, 0.10)
    return { fg = ensure(color, b, 4.5), bg = b }
  end

  local diff_add, diff_change, diff_delete, diff_text =
    c.tint(green, 0.16), c.tint(blue, 0.12), c.tint(red, 0.16), c.tint(blue, 0.28)

  return {
    -- Editor
    Normal = { fg = fg, bg = bg },
    NormalNC = { link = "Normal" },
    NormalFloat = { fg = fg, bg = bg },
    FloatBorder = { fg = border, bg = bg },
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
    VertSplit = { fg = border },
    WinSeparator = { fg = border },
    EndOfBuffer = { fg = bg },
    NonText = { fg = faint },
    Whitespace = { fg = faint },
    SpecialKey = { fg = faint },
    Conceal = { fg = muted },
    Visual = { bg = s3 },
    VisualNOS = { bg = s3 },
    Search = { fg = c.on(yellow), bg = yellow },
    IncSearch = { fg = c.on(orange), bg = orange },
    CurSearch = { link = "IncSearch" },
    Substitute = { fg = c.on(red), bg = red },
    MatchParen = { bg = s3, bold = true },
    StatusLine = { fg = fg, bg = s1 },
    StatusLineNC = { fg = muted, bg = s1 },
    TabLine = { fg = muted, bg = s1 },
    TabLineFill = { bg = s1 },
    TabLineSel = { fg = fg, bg = bg, bold = true },
    WinBar = { fg = fg, bg = bg },
    WinBarNC = { fg = muted, bg = bg },
    Pmenu = { fg = fg, bg = s1 },
    PmenuSel = { bg = s2, bold = true },
    PmenuSbar = { bg = s1 },
    PmenuThumb = { bg = border },
    PmenuBorder = { fg = border, bg = bg },
    PmenuMatch = { fg = blue, bold = true },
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
    Comment = { fg = comment, italic = true },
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
    SpecialComment = { fg = comment, italic = true },
    Debug = { fg = orange },
    Underlined = { underline = true },
    Error = { fg = red },
    Todo = { fg = c.on(yellow), bg = yellow, bold = true },

    -- Treesitter extras (most @groups already link to the ones above)
    ["@variable"] = { fg = fg },
    ["@variable.builtin"] = { fg = magenta, italic = true },
    ["@variable.parameter"] = { fg = fg, italic = true },
    ["@variable.member"] = { fg = c.bblue },
    ["@property"] = { fg = c.bblue },
    ["@constructor"] = { fg = yellow },
    ["@function.builtin"] = { fg = c.bcyan },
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
    ["@comment.error"] = { fg = c.on(red), bg = red, bold = true },
    ["@comment.warning"] = { fg = c.on(orange), bg = orange, bold = true },
    ["@comment.note"] = { fg = c.on(blue), bg = blue, bold = true },

    -- Diagnostics / LSP
    DiagnosticError = { fg = red },
    DiagnosticWarn = { fg = yellow },
    DiagnosticInfo = { fg = blue },
    DiagnosticHint = { fg = cyan },
    DiagnosticOk = { fg = green },
    DiagnosticVirtualTextError = vt(red),
    DiagnosticVirtualTextWarn = vt(yellow),
    DiagnosticVirtualTextInfo = vt(blue),
    DiagnosticVirtualTextHint = vt(cyan),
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
    DiffAdd = { bg = diff_add },
    DiffChange = { bg = diff_change },
    DiffDelete = { fg = ensure(red, diff_delete, 2.0), bg = diff_delete },
    DiffText = { bg = diff_text },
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
    Grey = { fg = comment },
    Red = { fg = red },
    Orange = { fg = orange },
    Yellow = { fg = yellow },
    Green = { fg = green },
    Aqua = { fg = cyan },
    Blue = { fg = blue },
    Purple = { fg = magenta },

    -- nvim-cmp
    CmpItemAbbr = { fg = fg },
    CmpItemAbbrDeprecated = { fg = muted, strikethrough = true },
    CmpItemAbbrMatch = { fg = blue, bold = true },
    CmpItemAbbrMatchFuzzy = { fg = blue },
    CmpItemMenu = { fg = muted },
    CmpItemKindText = { fg = muted },
    CmpItemKindFunction = { fg = blue },
    CmpItemKindMethod = { fg = blue },
    CmpItemKindConstructor = { fg = yellow },
    CmpItemKindVariable = { fg = fg },
    CmpItemKindField = { fg = c.bblue },
    CmpItemKindProperty = { fg = c.bblue },
    CmpItemKindClass = { fg = yellow },
    CmpItemKindInterface = { fg = yellow },
    CmpItemKindStruct = { fg = yellow },
    CmpItemKindModule = { fg = yellow },
    CmpItemKindEnum = { fg = yellow },
    CmpItemKindEnumMember = { fg = magenta },
    CmpItemKindConstant = { fg = magenta },
    CmpItemKindKeyword = { fg = red },
    CmpItemKindSnippet = { fg = magenta },
    CmpItemKindFile = { fg = blue },
    CmpItemKindFolder = { fg = blue },

    -- vim-illuminate (defaults to underline only)
    IlluminatedWordText = { bg = s2 },
    IlluminatedWordRead = { bg = s2 },
    IlluminatedWordWrite = { bg = s2, underline = true },

    -- incline
    InclineNormal = { fg = fg, bg = s2 },
    InclineNormalNC = { fg = muted, bg = s1 },

    -- snacks
    SnacksPickerBorder = { link = "FloatBorder" },
    SnacksPickerMatch = { fg = blue, bold = true },
    SnacksPickerDir = { fg = muted },
    SnacksPickerPathHidden = { fg = muted },
    SnacksIndent = { fg = faint },
    SnacksIndentScope = { fg = muted },
    SnacksDashboardHeader = { fg = blue },
    SnacksDashboardIcon = { fg = blue },
    SnacksDashboardKey = { fg = orange },
    SnacksDashboardDesc = { fg = fg },
    SnacksDashboardFooter = { fg = muted },

    -- which-key
    WhichKey = { fg = cyan },
    WhichKeyGroup = { fg = blue },
    WhichKeyDesc = { fg = fg },
    WhichKeySeparator = { fg = muted },
    WhichKeyValue = { fg = muted },
    WhichKeyBorder = { link = "FloatBorder" },

    -- neo-tree
    NeoTreeNormal = { link = "Normal" },
    NeoTreeNormalNC = { link = "Normal" },
    NeoTreeRootName = { fg = blue, bold = true },
    NeoTreeDirectoryName = { fg = fg },
    NeoTreeDirectoryIcon = { fg = blue },
    NeoTreeDimText = { fg = muted },
    NeoTreeIndentMarker = { fg = faint },
    NeoTreeGitAdded = { fg = green },
    NeoTreeGitModified = { fg = yellow },
    NeoTreeGitDeleted = { fg = red },
    NeoTreeGitUntracked = { fg = cyan },
    NeoTreeGitConflict = { fg = orange, bold = true },

    -- telescope
    TelescopeBorder = { link = "FloatBorder" },
    TelescopeMatching = { fg = blue, bold = true },
    TelescopeSelection = { bg = s2 },
    TelescopePromptPrefix = { fg = red },

    -- mini.indentscope, alpha
    MiniIndentscopeSymbol = { fg = muted },
    AlphaHeader = { fg = blue },
    AlphaButtons = { fg = fg },
    AlphaShortcut = { fg = orange },
    AlphaFooter = { fg = muted },
  }
end

local function lightness(p) return luminance(p.bg) > 0.18 and "light" or "dark" end

-- set_bg: also switch 'background' to match the palette. Only the refresh
-- does this. When Neovim itself changes 'background' it reloads the scheme,
-- and if that reload changed it back, Neovim would treat the scheme as broken
-- and unload it.
local function apply(p, set_bg)
  vim.cmd("highlight clear")
  if vim.fn.exists("syntax_on") == 1 then vim.cmd("syntax reset") end
  vim.g.colors_name = "rex"

  -- Changing 'background' makes Neovim re-source this scheme, which then
  -- applies M.palette (already updated) without touching 'background'.
  if set_bg and vim.o.background ~= lightness(p) then vim.o.background = lightness(p) end

  local c = roles(p)
  M.colors = c
  for name, spec in pairs(highlights(c)) do
    vim.api.nvim_set_hl(0, name, spec)
  end
  for i = 0, 15 do vim.g["terminal_color_" .. i] = p[i + 1] end
end

-- True while rex is the scheme in use. Also true if Neovim dropped
-- g:colors_name without another scheme loading, so a refresh can recover.
local chosen = false
function M.active()
  return vim.g.colors_name == "rex" or (chosen and vim.g.colors_name == nil)
end

-- lualine ------------------------------------------------------------------
--
-- A lualine theme from the same roles. lualine calls the theme function in
-- status.lua again on every ColorScheme event, so this tracks theme changes.

function M.lualine()
  local c = M.colors
  if not c then return "auto" end

  local function mode(color)
    return {
      a = { fg = c.on(color), bg = color, gui = "bold" },
      -- b sits on s2; keep the mode color only if it still reads there.
      b = { fg = contrast(color, c.s2) >= 4.5 and color or c.fg, bg = c.s2 },
      c = { fg = c.fg, bg = c.s1 },
    }
  end

  return {
    normal = mode(c.blue),
    insert = mode(c.green),
    visual = mode(c.magenta),
    replace = mode(c.red),
    command = mode(c.yellow),
    terminal = mode(c.cyan),
    inactive = {
      a = { fg = c.muted, bg = c.s1, gui = "bold" },
      b = { fg = c.muted, bg = c.s1 },
      c = { fg = c.muted, bg = c.s1 },
    },
  }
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
  if same(p, M.palette) and vim.o.background == lightness(p) and not reapply then return end

  M.palette = p
  write_cache(p)
  if M.active() then
    apply(p, true)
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
  chosen = true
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
      callback = function() if M.active() then M.refresh() end end,
    })
    -- External nudge: `pkill -USR1 -f 'nvim --embed'` refreshes every
    -- running instance (the signal must reach the --embed server process).
    vim.api.nvim_create_autocmd("Signal", {
      group = group,
      pattern = "SIGUSR1",
      callback = function() if M.active() then M.refresh() end end,
    })
    vim.api.nvim_create_autocmd("ColorScheme", {
      group = group,
      callback = function(ev) if ev.match ~= "rex" then chosen = false end end,
    })
    vim.api.nvim_create_user_command("RexThemeRefresh", function() M.refresh() end, {})
  end

  -- Ask the terminal for its current colors; repaints only if they changed.
  -- Deferred so it doesn't run while Neovim is still starting up.
  vim.schedule(M.refresh)
end

return M
