{ pkgs, lib, ... }:
let
  luaFile = name: lib.fileContents (./lua + "/${name}");
  # Neovim ships only the en spell file. Build es from the same hunspell dict
  # emacs uses (editors/emacs/default.nix): mkspell reads <in>.aff/.dic from cwd
  # and writes <out>.<encoding>.spl, so this yields es.utf-8.spl.
  spellEs = pkgs.runCommand "nvim-spell-es" { nativeBuildInputs = [ pkgs.neovim-unwrapped ]; } ''
    cp ${pkgs.hunspellDicts.es_AR}/share/hunspell/es_AR.{aff,dic} .
    mkdir -p $out
    HOME=$TMPDIR nvim --headless -c "mkspell! $out/es es_AR" -c "qa!"
    test -s $out/es.utf-8.spl
  '';
in
{
  # on runtimepath via ~/.config/nvim; `zg` additions land next to it as es.utf-8.add
  xdg.configFile."nvim/spell/es.utf-8.spl".source = "${spellEs}/es.utf-8.spl";

  # stylix neovim target is enabled in ../../stylix.nix (central HM instance).
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;

    # LSP servers + formatters on Neovim's PATH. No Mason.
    extraPackages = with pkgs; [
      # LSP
      nixd
      rust-analyzer
      pyright
      ruff
      typescript-language-server
      vscode-langservers-extracted # eslint, cssls, jsonls, html
      tailwindcss-language-server
      clang-tools # clangd + clang-format
      lua-language-server
      # formatters (conform)
      nixpkgs-fmt
      stylua
      rustfmt
      prettier
      # startup pokemon sprite (lua/pokemon.lua)
      krabby
      # git in the sidebar of `dev` (lua/mux.lua)
      lazygit
    ];

    plugins = with pkgs.vimPlugins; [
      # deps, no config. No nvim-web-devicons: its icons are Nerd Font glyphs,
      # which the font (PxPlus IBM VGA8) does not have; without it telescope,
      # oil and lualine draw no icons.
      plenary-nvim

      # snacks.nvim: unused since claudecode runs claude in a zellij pane
      # (terminal.provider = "external"); kept as the in-editor fallback provider.
      {
        plugin = snacks-nvim;
        type = "lua";
        config = ''
          require("snacks").setup({
            terminal = { enabled = true },
            -- disable unused components
            bigfile = { enabled = false },
            dashboard = { enabled = false },
            explorer = { enabled = false },
            indent = { enabled = false },
            input = { enabled = false },
            notifier = { enabled = false },
            picker = { enabled = false },
            quickfile = { enabled = false },
            scope = { enabled = false },
            scroll = { enabled = false },
            statuscolumn = { enabled = false },
            words = { enabled = false },
            zen = { enabled = false },
          })
        '';
      }
      cmp-nvim-lsp
      cmp-buffer
      cmp-path
      cmp_luasnip
      friendly-snippets

      # colorscheme driven by stylix.targets.neovim (enabled in modules/theme/stylix.nix)
      {
        plugin = nvim-treesitter.withAllGrammars;
        type = "lua";
        # main-branch rewrite: no more nvim-treesitter.configs; highlight/indent
        # are enabled per-buffer (parsers preinstalled by nix, start never downloads)
        config = ''
          vim.api.nvim_create_autocmd("FileType", {
            callback = function(args)
              if not pcall(vim.treesitter.start, args.buf) then return end
              -- take over indent only where a query exists; otherwise the
              -- ftplugin's indentexpr stays (orgmode ships its own, no indents.scm)
              local ok, query = pcall(vim.treesitter.query.get, vim.treesitter.get_parser(args.buf):lang(), "indents")
              if ok and query then
                vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
              end
            end,
          })
        '';
      }
      telescope-fzf-native-nvim # built by nix, no :make
      {
        plugin = telescope-nvim;
        type = "lua";
        config = ''
          require("telescope").setup({
            defaults = {
              -- sharp corners (house style, lua/style.lua) instead of its round ones
              borderchars = { "─", "│", "─", "│", "┌", "┐", "┘", "└" },
              -- the prompt on top, results right under it (not at the far end of a tall pane)
              sorting_strategy = "ascending",
              layout_config = { prompt_position = "top" },
            },
          })
          pcall(require("telescope").load_extension, "fzf")
        '';
      }
      {
        plugin = luasnip;
        type = "lua";
        config = ''require("luasnip.loaders.from_vscode").lazy_load()'';
      }
      {
        plugin = nvim-cmp;
        type = "lua";
        config = ''
          local cmp = require("cmp")
          local luasnip = require("luasnip")
          cmp.setup({
            snippet = { expand = function(args) luasnip.lsp_expand(args.body) end },
            -- Borders come from 'winborder' (lua/options.lua), drawn in FloatBorder
            -- (lua/style.lua) instead of the text colour.
            window = {
              completion = { winhighlight = "Normal:Pmenu,FloatBorder:FloatBorder,CursorLine:PmenuSel,Search:None" },
              documentation = { winhighlight = "FloatBorder:FloatBorder" },
            },
            mapping = cmp.mapping.preset.insert({
              ["<C-Space>"] = cmp.mapping.complete(),
              ["<CR>"] = cmp.mapping.confirm({ select = true }),
              ["<Tab>"] = cmp.mapping.select_next_item(),
              ["<S-Tab>"] = cmp.mapping.select_prev_item(),
            }),
            sources = {
              { name = "nvim_lsp" },
              { name = "luasnip" },
              { name = "orgmode" },
              { name = "buffer" },
              { name = "path" },
            },
          })
        '';
      }
      {
        plugin = gitsigns-nvim;
        type = "lua";
        # The default signs ┃ ┆ ▔ are not in the font.
        config = ''
          require("gitsigns").setup({
            signs = { add = { text = "│" }, change = { text = "│" }, topdelete = { text = "‾" }, untracked = { text = "¦" } },
            signs_staged = { add = { text = "│" }, change = { text = "│" }, topdelete = { text = "‾" } },
          })
        '';
      }
      {
        plugin = lualine-nvim;
        type = "lua";
        # The palette of lua/style.lua: a mode segment in its colour, plain │
        # between components, no powerline separators, no Nerd Font icons.
        config = ''
          local p = Style.palette()
          local function mode(bg)
            return {
              a = { fg = p.base00, bg = p[bg], gui = "bold" },
              b = { fg = p.base05, bg = p.base02 },
              c = { fg = p.base04, bg = p.base01 },
            }
          end
          -- An agent's window reads `{name} · {title}` (Mux.label, as in the
          -- tabline and the panel); every other window keeps the filename.
          local function agent_label(str)
            local mux = rawget(_G, "Mux")
            local buf = vim.api.nvim_get_current_buf()
            local s = mux and mux.st[buf]
            if not s then return str end
            -- The title gives way to the window: it is cut on the right (Mux.label
            -- ends it in "…") to what is left after the name and the cursor
            -- position, which keeps the name and the position on screen.
            -- The focused window also draws the mode, branch, format and
            -- progress (about 50 cells), the others only the position.
            -- (nvim makes the drawn window current while it evaluates the
            -- statusline: the focused one is g:actual_curwin.)
            local win = vim.g.statusline_winid
            win = win and win ~= 0 and win or vim.api.nvim_get_current_win()
            local rest = win == tonumber(vim.g.actual_curwin) and 50 or 16
            local room = vim.api.nvim_win_get_width(win) - rest - vim.fn.strdisplaywidth(s.name .. " · ")
            local label = mux.label(buf, math.max(room, 1))
            local text = s.name .. (label ~= s.name and room >= 2 and " · " .. label or "")
            return (text:gsub("%%", "%%%%"))
          end
          -- The sidebar panels (lua/mux.lua: filetypes mux and mux-git) get a
          -- plain rule in MuxRule's colour instead of a statusline.
          local function rule()
            return string.rep("─", vim.api.nvim_win_get_width(vim.g.statusline_winid or 0))
          end
          local panel = { { rule, padding = 0, color = { fg = p.base03, bg = p.base01 } } }
          require("lualine").setup({
            sections = { lualine_c = { { "filename", fmt = agent_label } } },
            inactive_sections = { lualine_c = { { "filename", fmt = agent_label } } },
            extensions = {
              { sections = { lualine_c = panel }, inactive_sections = { lualine_c = panel }, filetypes = { "mux", "mux-git" } },
            },
            options = {
              theme = {
                normal = mode("base0D"),
                insert = mode("base0B"),
                visual = mode("base0E"),
                replace = mode("base08"),
                command = mode("base0A"),
                terminal = mode("base0C"),
                inactive = {
                  a = { fg = p.base04, bg = p.base01 },
                  b = { fg = p.base04, bg = p.base01 },
                  c = { fg = p.base04, bg = p.base01 },
                },
              },
              icons_enabled = false,
              component_separators = { left = "│", right = "│" },
              section_separators = { left = "", right = "" },
            },
          })
        '';
      }
      {
        plugin = which-key-nvim;
        type = "lua";
        # Group names: without one a prefix shows as "+N keymaps".
        config = ''
          -- Sharp border (which-key ignores 'winborder'), plain key names
          -- instead of its Nerd Font ones, no icons.
          local keys = { C = "C-", M = "M-", D = "D-", S = "S-" }
          for _, k in ipairs({ "Up", "Down", "Left", "Right", "CR", "Esc", "ScrollWheelDown", "ScrollWheelUp", "NL", "BS", "Space", "Tab" }) do
            keys[k] = "<" .. k .. ">"
          end
          for i = 1, 12 do keys["F" .. i] = "<F" .. i .. ">" end
          require("which-key").setup({
            win = { border = "single" },
            icons = { mappings = false, rules = false, separator = "→", keys = keys },
          })
          require("which-key").add({
            { "<leader>f", group = "find" },
            { "<leader>a", group = "agents" },
            { "<leader>o", group = "org" },
          })
          -- After a trigger (<leader>, g, z, ...) which-key reads the next keys itself
          -- with getcharstr(), which skips 'langmap', and replays a miss as typed keys
          -- while 'timeoutlen' runs again: with the Dvorak langmap (lua/options.lua)
          -- physical <leader>ff or gg missed whenever the popup was up. So the keys it
          -- reads go through 'langmap' here, and it feeds them back as not typed, which
          -- 'nolangremap' then leaves alone instead of translating them twice.
          -- Cost: this overrides two internals (state.getchar, state.execute), not API.
          -- If an update changes the lines it relies on, which-key is left untouched
          -- with a warning, and check-langmap.lua (flake check nvim-which-key-langmap)
          -- fails. Only the "ab,cd" pairs form of 'langmap' is parsed.
          local function langmap_which_key()
            if vim.o.langmap == "" or vim.o.langremap then return end
            local S = require("which-key.state")
            local ok, src = pcall(function()
              return table.concat(vim.fn.readfile(debug.getinfo(S.execute, "S").source:sub(2)), "\n")
            end)
            for _, line in ipairs({
              "local ok, char = M.getchar()",
              "return pcall(vim.fn.getcharstr)",
              "M.execute(state, key, node)",
              'vim.api.nvim_feedkeys(feed, "mit", false)',
            }) do
              if not (ok and src:find(line, 1, true)) then
                return vim.notify("which-key internals changed: 'langmap' fix not applied (see neovim/default.nix)",
                  vim.log.levels.WARN)
              end
            end
            local lm = {}
            -- split at "," not preceded by "\" (vim.opt.langmap:get() splits "\,w" apart)
            for _, item in ipairs(vim.fn.split(vim.o.langmap, [[[^\\]\zs,]])) do
              local s = item:gsub("\\(.)", "%1")
              lm[s:sub(1, 1)] = s:sub(2, 2)
            end
            local getchar, execute, feedkeys = S.getchar, S.execute, vim.api.nvim_feedkeys
            S.getchar = function()
              local got, c = getchar()
              return got, got and lm[c] or c
            end
            S.execute = function(...)
              vim.api.nvim_feedkeys = function(k, m, e) return feedkeys(k, (m:gsub("t", "")), e) end
              local done, r = pcall(execute, ...)
              vim.api.nvim_feedkeys = feedkeys
              if not done then error(r, 0) end
              return r
            end
          end
          langmap_which_key()
        '';
      }
      {
        plugin = nvim-tree-lua;
        type = "lua";
        # No Nerd Font glyphs: no file or folder icons, ► ▼ for folders, indent
        # lines for the hierarchy, plain git marks.
        config = ''
          require("nvim-tree").setup({
            renderer = {
              root_folder_label = ":t", -- the directory's name, not a clipped absolute path
              indent_markers = { enable = true },
              icons = {
                symlink_arrow = " → ",
                show = { file = false, folder = false },
                glyphs = {
                  bookmark = "▪",
                  folder = { arrow_closed = "►", arrow_open = "▼" },
                  git = { unstaged = "×", staged = "✓", unmerged = "=", renamed = "»", untracked = "?", deleted = "-", ignored = "·" },
                },
              },
            },
          })
        '';
      }
      {
        plugin = oil-nvim;
        type = "lua";
        config = ''require("oil").setup()'';
      }
      {
        plugin = nvim-autopairs;
        type = "lua";
        config = ''require("nvim-autopairs").setup()'';
      }
      {
        plugin = comment-nvim;
        type = "lua";
        config = ''require("Comment").setup()'';
      }
      {
        plugin = nvim-surround;
        type = "lua";
        config = ''require("nvim-surround").setup()'';
      }
      {
        plugin = conform-nvim;
        type = "lua";
        config = ''
          require("conform").setup({
            format_on_save = { timeout_ms = 2000, lsp_format = "fallback" },
            formatters_by_ft = {
              nix = { "nixpkgs_fmt" },
              lua = { "stylua" },
              python = { "ruff_format" },
              rust = { "rustfmt" },
              javascript = { "prettier" },
              typescript = { "prettier" },
              javascriptreact = { "prettier" },
              typescriptreact = { "prettier" },
              css = { "prettier" },
              html = { "prettier" },
              json = { "prettier" },
            },
          })
        '';
      }
      # org-mode, counterpart of doom's (org +pretty) (editors/emacs/doom/init.el).
      # nixpkgs builds this from luarocks and patches the tree-sitter-org grammar
      # in (luaPackages.orgmode), so nothing compiles at runtime. Same ~/org as
      # doom (doom/modules/lang.el). Completion source self-registers with cmp.
      {
        plugin = orgmode;
        type = "lua";
        config = ''
          require("orgmode").setup({
            org_agenda_files = "~/org/**/*",
            org_default_notes_file = "~/org/todo.org",
            -- +pretty
            org_startup_indented = true,
            org_hide_leading_stars = true,
            org_hide_emphasis_markers = true,
          })
        '';
      }
      # +pretty: headline bullets + background (org-superstar analog). Parses
      # its org query at load, so it must come after orgmode registers the parser.
      {
        plugin = headlines-nvim;
        type = "lua";
        config = ''require("headlines").setup()'';
      }
      # Claude Code Neovim IDE integration. nvim only runs the websocket server;
      # claude itself lives in a zellij pane or foot window beside nvim (not in :terminal), so Esc,
      # scroll and resize behave like a real terminal. Each :ClaudeCode spawns one
      # more pane wired to THIS nvim via CLAUDE_CODE_SSE_PORT, so several claude
      # sessions per editor work and never cross between tabs/repos.
      {
        plugin = claudecode-nvim;
        type = "lua";
        config = ''
          require("claudecode").setup({
            terminal_cmd = "claude --dangerously-skip-permissions", -- same as the `cl` alias
            terminal = {
              -- Mux exists only under `dev` (lua/mux.lua): claude in its stack.
              provider = Mux and Mux.claude or "external",
              provider_opts = {
                external_terminal_cmd = function(cmd, env)
                  -- ecomono: splitting on single spaces means a quoted or
                  -- space-containing argument is cut apart, in BOTH branches below
                  -- (kept equal on purpose). Upgrade: parse shell words with
                  -- vim.fn.shellsplit-style quoting in this one place.
                  local words = vim.split(cmd, " ")
                  -- No --direction: an explicit split bypasses the swap layouts in
                  -- layouts/dev.kdl (verified); without it the pane lands in the right
                  -- column / stack. Outside zellij fall back to a foot window instead.
                  local argv = vim.env.ZELLIJ
                      and { "zellij", "run", "-n", "claude", "-c", "--" }
                      or { "foot" }
                  -- env goes in argv: zellij panes inherit the server's env, not the client's.
                  argv[#argv + 1] = "env"
                  for k, v in pairs(env) do argv[#argv + 1] = k .. "=" .. v end
                  return vim.list_extend(argv, words)
                end,
              },
            },
          })
          -- Agents and the sidebar are not "the file you are in" (lua/mux.lua).
          if Mux then Mux.guard_selection(require("claudecode.selection")) end
        '';
      }

      # LSP setup last (servers configured from lua/lsp.lua)
      {
        plugin = nvim-lspconfig;
        type = "lua";
        config = luaFile "lsp.lua";
      }
    ];

    # options + keymaps: no plugin-load-order dependency (command-style maps)
    initLua = ''
      ${luaFile "options.lua"}
      ${luaFile "style.lua"}
      ${luaFile "keymaps.lua"}
      ${luaFile "sessions.lua"}
      ${luaFile "pokemon.lua"}
      ${luaFile "mux.lua"}
    '';
  };
}
