vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- disable netrw so nvim-tree / oil own directory buffers (nvim-tree requires this)
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

local opt = vim.opt
opt.number = true
opt.relativenumber = true
opt.expandtab = true
opt.shiftwidth = 2
opt.tabstop = 2
opt.smartindent = true
opt.ignorecase = true
opt.smartcase = true
opt.termguicolors = true
opt.clipboard = "unnamedplus"
opt.undofile = true
opt.swapfile = false
opt.scrolloff = 8
opt.signcolumn = "yes"
opt.wrap = false
opt.splitbelow = true
opt.splitright = true
opt.completeopt = { "menuone", "noselect" }
opt.updatetime = 250
opt.ttimeoutlen = 300 -- terminal: single Esc pasa al programa, EscEsc rápido sale
-- House style (lua/style.lua): sharp single-line borders on every float that
-- does not set its own (LSP hover, diagnostics, oil, nvim-cmp), 1-cell rules
-- between windows, no `~` past the end of a buffer. Only glyphs the font
-- (PxPlus IBM VGA8) has.
opt.winborder = "single"
-- lualine shows the mode; "-- INSERT --" under it would repeat it.
opt.showmode = false
opt.fillchars = {
  vert = "│", horiz = "─", horizup = "┴", horizdown = "┬",
  vertleft = "┤", vertright = "├", verthoriz = "┼",
  eob = " ", fold = " ", foldsep = "│", foldopen = "▼", foldclose = "►", msgsep = "─",
}

-- dvorak: normal/visual/operator commands land on QWERTY physical positions;
-- insert mode, cmdline text and telescope prompts stay dvorak (langmap only
-- translates command keys). nolangremap keeps mappings from double-translating.
opt.langremap = false
opt.langmap = {
  -- row 1: ' , . p y f g c r l / =  ->  q w e r t y u i o p [ ]
  "'q", "\\,w", ".e", "pr", "yt", "fy", "gu", "ci", "ro", "lp", "/[", "=]",
  '"Q', "<W", ">E", "PR", "YT", "FY", "GU", "CI", "RO", "LP", "?{", "+}",
  -- row 2: o e u i d h t n s -  ->  s d f g h j k l ; '
  "os", "ed", "uf", "ig", "dh", "hj", "tk", "nl", "s\\;", "-'",
  "OS", "ED", "UF", "IG", "DH", "HJ", "TK", "NL", "S:", '_"',
  -- row 3: ; q j k x b w v z  ->  z x c v b n , . /
  "\\;z", "qx", "jc", "kv", "xb", "bn", "w\\,", "v.", "z/",
  ":Z", "QX", "JC", "KV", "XB", "BN", "W<", "V>", "Z?",
  -- number row tail: [ ] -> - =
  "[-", "]=", "{_", "}+",
}

-- treesitter folding, open by default
opt.foldlevel = 99
opt.foldmethod = "expr"
opt.foldexpr = "v:lua.vim.treesitter.foldexpr()"

-- prose buffers: spell-check in es, same hook as doom (editors/emacs/doom/modules/editor.el),
-- and soft wrap at word boundaries (deliberately not mirrored in doom).
-- es.utf-8.spl is built by nix (default.nix); treesitter @spell captures keep code out.
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "org", "markdown" },
  callback = function()
    vim.opt_local.spell = true
    vim.opt_local.spelllang = "es"
    vim.opt_local.wrap = true
    vim.opt_local.linebreak = true
  end,
})
