-- The house style of everything nvim draws around the text: pickers, floats,
-- the file tree, menus, separators. Same rules as the rest of the desktop
-- (Hyprland, the multiplexer panels of lua/mux.lua): surfaces on base01,
-- titles as a band (base06 on base02), selection as a base02 background,
-- base03 only for lines, never for text that has to be read.
--
-- One palette for every group, here and in lua/mux.lua (Style.palette()).
-- stylix's neovim target hands the base16 scheme to mini.base16
-- (MiniBase16.config.palette), which init.lua sets up after this file, so
-- the groups are defined again at VimEnter and on every colorscheme change.
-- Without it (-u NONE in the checks) the dither scheme of
-- modules/theme/dither.yaml stands in.
do
  local api = vim.api
  local S = {}
  _G.Style = S

  local DITHER = {
    base00 = "#16130D", base01 = "#1F1A12", base02 = "#2B2417", base03 = "#4A3F2A",
    base04 = "#8A7B5E", base05 = "#C7B999", base06 = "#E1D8C5", base07 = "#F2EAD8",
    base08 = "#8F5B38", base09 = "#B87B3D", base0A = "#D49A38", base0B = "#798879",
    base0C = "#7FA08C", base0D = "#9A8B66", base0E = "#A97E4F", base0F = "#6B4A2E",
  }
  function S.palette()
    local mini = rawget(_G, "MiniBase16")
    return vim.tbl_extend("force", DITHER, mini and mini.config and mini.config.palette or {})
  end

  -- Text from outside (terminal titles, directory names) without control
  -- characters, C0 and DEL as well as C1 (U+0080-U+009F in UTF-8): drawn on a
  -- terminal they would act as escape sequences. lua/mux.lua, lua/sessions.lua.
  function S.clean(text) return (text:gsub("%c", ""):gsub("\194[\128-\159]", "")) end

  -- Overrides of mini.base16 and of the plugins' own defaults. Groups left
  -- out keep theirs (WhichKeyBorder -> FloatBorder, TelescopePromptNormal ->
  -- TelescopeNormal, NvimTreeNormalNC -> NvimTreeNormal, ...).
  local band = { fg = "base06", bg = "base02", bold = true }
  local HL = {
    -- floats: LSP hover, diagnostics, which-key, oil, vim.ui.select
    NormalFloat = { fg = "base05", bg = "base01" },
    FloatBorder = { fg = "base03", bg = "base01" },
    FloatTitle = band,
    FloatFooter = { fg = "base04", bg = "base01" },
    WinSeparator = { fg = "base03" },
    -- the completion menu
    Pmenu = { fg = "base05", bg = "base01" },
    PmenuSel = { fg = "base06", bg = "base02" },
    PmenuMatch = { fg = "base0A", bg = "base01", bold = true },
    PmenuMatchSel = { fg = "base0A", bg = "base02", bold = true },
    PmenuSbar = { bg = "base01" },
    PmenuThumb = { bg = "base03" },
    -- text that has to be read, base03 in mini.base16
    Comment = { fg = "base04" },
    LineNr = { fg = "base04", bg = "base01" },
    LineNrAbove = { fg = "base04", bg = "base01" },
    LineNrBelow = { fg = "base04", bg = "base01" },
    CursorLineNr = { fg = "base06", bg = "base01", bold = true },
    TabLine = { fg = "base04", bg = "base01" },
    TabLineFill = { bg = "base01" },
    TabLineSel = band,
    WhichKeyValue = { fg = "base04" },
    -- telescope: one surface, the titles as bands on its border
    TelescopeNormal = { fg = "base05", bg = "base01" },
    TelescopeBorder = { fg = "base03", bg = "base01" },
    TelescopeTitle = band,
    TelescopeSelection = { fg = "base06", bg = "base02" },
    TelescopeSelectionCaret = { fg = "base0A", bg = "base02" },
    TelescopeMultiSelection = { fg = "base0A", bg = "base01" },
    TelescopeMultiIcon = { fg = "base0A", bg = "base01" },
    TelescopeMatching = { fg = "base0A", bold = true },
    TelescopePromptPrefix = { fg = "base0A", bg = "base01" },
    TelescopePromptCounter = { fg = "base04", bg = "base01" },
    -- the file tree, a panel like the multiplexer's
    NvimTreeNormal = { fg = "base05", bg = "base01" },
    NvimTreeCursorLine = { bg = "base02" },
    NvimTreeRootFolder = { fg = "base06", bold = true },
    NvimTreeIndentMarker = { fg = "base03" },
    NvimTreeFolderArrowClosed = { fg = "base04" },
    NvimTreeFolderArrowOpen = { fg = "base04" },
  }
  local function highlights()
    local pal = S.palette()
    for name, spec in pairs(HL) do
      api.nvim_set_hl(0, name, { fg = spec.fg and pal[spec.fg], bg = spec.bg and pal[spec.bg], bold = spec.bold })
    end
  end
  highlights()
  api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
    group = api.nvim_create_augroup("style", {}),
    callback = highlights,
  })
end
