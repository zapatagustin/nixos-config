-- The light/dark switch in nvim (apps.nix), on the built config: 'background'
-- changes as foot would change it, and the palette, the highlights and the colours
-- lualine was given at setup must follow, both ways. The palette comes from the
-- environment. Run by `nix flake check` with `nvim --headless`.
local function lualine_hexes()
  local text = vim.inspect(require("lualine").get_config().options.theme):upper()
  local seen = {}
  for hex in text:gmatch("#%x%x%x%x%x%x") do seen[hex] = true end
  return seen
end

local function expect(mode)
  local bg = vim.env[mode]:upper()
  local other = vim.env[mode == "dark" and "light" or "dark"]:upper()
  local palette = MiniBase16.config.palette
  assert(palette.base00:upper() == bg, mode .. ": palette is " .. palette.base00)
  local lualine = lualine_hexes()
  assert(next(lualine), mode .. ": lualine has no colours to check")
  assert(not lualine[other], mode .. ": lualine kept the other palette's background")
  -- lua/style.lua redefines Comment on ColorScheme (base04, mini.base16 has base03).
  local comment = ("#%06X"):format(vim.api.nvim_get_hl(0, { name = "Comment", link = false }).fg)
  assert(comment == palette.base04:upper(), mode .. ": Comment is " .. comment)
end

local function run()
  expect("dark")
  vim.o.background = "light"
  expect("light")
  vim.o.background = "dark"
  expect("dark")
end

-- After startup: nvim fires no OptionSet before VimEnter.
vim.api.nvim_create_autocmd("VimEnter", {
  callback = vim.schedule_wrap(function()
    local ok, err = pcall(run)
    print(ok and "nvim follows 'background'" or err)
    vim.cmd(ok and "qall!" or "cquit!")
  end),
})
