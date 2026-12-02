-- Neovim as the terminal multiplexer. Nothing here runs in an ordinary
-- nvim.
--
-- Active only in the editor that the `dev` shell function starts with
-- `--cmd "let g:mux = 1"`: a headless server that terminals attach to with
-- --remote-ui, so the agents keep running after :detach or a closed terminal.
--
-- The agents are the point, not the editor. One tabpage per project (a
-- "space"). Each has a stack: it starts as the start screen, and claude, omp
-- and the notes file open in it as windows do in Hyprland's dwindle layout
-- (see place()). The sidebar on the left of a tab has two panels: the agents
-- panel (<leader>ma), which lists every space with its agents and what they
-- are doing, and lazygit (<leader>mg) in a git repository; <leader>ms shows
-- both, stacked. It starts hidden. A space can have several
-- tabs, for when it runs more agents than fit on one screen; the tabline
-- lists the tabs of the current space. The rest is stock vim: CTRL-W,
-- :split, :q.
if vim.g.mux then
  local api, fn = vim.api, vim.fn
  local M = { st = {}, rows = {}, last = {}, git = {} }
  _G.Mux = M
  M.W = 32 -- the sidebar's width
  -- The config this server loaded. `dev` compares it with the current one: a
  -- server that outlives a rebuild keeps running the old code.
  -- ($MYVIMRC is not set yet while the config is being sourced.)
  M.init = vim.uv.fs_realpath(fn.stdpath("config") .. "/init.lua") or ""
  local group = api.nvim_create_augroup("mux", {})
  local function now() return vim.uv.hrtime() / 1e6 end

  vim.o.showtabline = 2 -- the tabs of the current space (M.tabline)

  M.side = api.nvim_create_buf(false, true)
  api.nvim_buf_set_name(M.side, "agents")
  vim.bo[M.side].filetype = "mux"

  -- The sidebar's buffers: the agents panel and lazygit.
  local function is_panel(buf) return buf == M.side or vim.b[buf].mux_git == true end
  -- The sidebar's width in the current tab: M.W, or half the screen for
  -- lazygit alone, which then has the room for its diff beside its lists.
  local function side_width()
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_get_buf(w) == M.side then return M.W end
    end
    return math.max(M.W, math.floor(vim.o.columns / 2))
  end
  local function side_fit()
    local width = side_width()
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if is_panel(api.nvim_win_get_buf(w)) and api.nvim_win_get_width(w) ~= width then api.nvim_win_set_width(w, width) end
    end
  end
  -- Windows of a tabpage's stack: everything but the sidebar, the file tree
  -- and floats.
  local function stack_wins(tab)
    return vim.tbl_filter(function(w)
      local buf = api.nvim_win_get_buf(w)
      return not is_panel(buf) and vim.bo[buf].filetype ~= "NvimTree" and api.nvim_win_get_config(w).relative == ""
    end, api.nvim_tabpage_list_wins(tab))
  end
  -- The tabpages of a space, in order, and the one it was last seen on.
  local function space_tabs(dir)
    return vim.tbl_filter(function(tab) return vim.t[tab].mux_dir == dir end, api.nvim_list_tabpages())
  end
  local function space_tab(dir)
    local last = M.last[dir]
    if last and api.nvim_tabpage_is_valid(last) and vim.t[last].mux_dir == dir then return last end
    return space_tabs(dir)[1]
  end
  local function start_screen()
    return M.dash and api.nvim_buf_is_valid(M.dash) and M.dash or api.nvim_create_buf(true, false)
  end

  -- Puts the cursor in the stack window the next item goes in: the start screen
  -- (or an unused empty buffer) is replaced, anything else splits the last
  -- window, the newest, as Hyprland's dwindle layout splits the focused one
  -- along its longer side. On a landscape screen that alternates: the second
  -- goes right of the first, the third below the second, the fourth right of
  -- the third, and so on, each split halving the window it splits. A zoomed
  -- tab (M.zoom) gets its sizes back first. A stack closed down to nothing
  -- (:q on its last window beside the panel) starts again right of the panel.
  -- ecomono: the direction comes from the window count, not the window's
  -- shape, so a stack rearranged by hand (:q in the middle, CTRL-W) can split
  -- the short way. Upgrade: compare width and height in pixels, as dwindle does.
  local function place()
    if vim.t.mux_zoom then M.zoom() end
    local wins = stack_wins(0)
    if not wins[1] then
      vim.cmd("botright vnew")
      -- The sidebar had the whole width: back to its own (M.sidebar).
      side_fit()
      return
    end
    api.nvim_set_current_win(wins[#wins])
    local buf = api.nvim_get_current_buf()
    local unused = fn.bufname(buf) == "" and vim.bo[buf].buftype == "" and not vim.bo[buf].modified
    if #wins > 1 or not (buf == M.dash or unused) then
      -- With a size, a split halves only the window it splits ('equalalways'
      -- would even out every window of the tab).
      local vert = #wins % 2 == 1
      local half = math.floor((vert and api.nvim_win_get_width(0) or api.nvim_win_get_height(0)) / 2)
      vim.cmd("belowright " .. half .. (vert and "vnew" or "new"))
    elseif buf == M.dash then
      vim.cmd("enew")
    end
  end

  -- What the sidebar shows for an agent. "blocked" and an immediate "done" come
  -- from the agent itself (M.signal). The rest is read off its terminal, so it
  -- works for any agent: output in the last seconds is "working", and one that
  -- went quiet while you were elsewhere is "done" until you visit it.
  -- ecomono: an agent that animates while idle reads as "working" forever.
  -- Upgrade: per-agent screen patterns.
  local QUIET = 3000
  function M.status(buf)
    local s = M.st[buf]
    if not s then return "" end
    if s.state == "blocked" then return "blocked" end
    if now() - s.out < QUIET then return "working" end
    return (s.state == "done" or s.unseen) and "done" or "idle"
  end

  -- Titles are whatever a program writes to its terminal: no control bytes
  -- (C0, DEL, C1), so a label is always one line.
  local clean = Style.clean
  -- What an agent is doing: the title its program gives its terminal (claude
  -- starts with "✳ Claude Code", omp with "π > <dir>"), nil until it sets one;
  -- nvim reports the term:// name it started as until then.
  local function agent_title(buf)
    local title = clean((vim.b[buf].term_title or ""):gsub("^✳ ", ""))
    if title == "" or title:find("^term://") or title == M.st[buf].base then return nil end
    return title
  end
  -- The name of a stack buffer in the tabline and the panel, at most `max`
  -- display cells: an agent's title (or its name), a file's basename, "shell".
  function M.label(buf, max)
    local text
    if M.st[buf] then
      text = agent_title(buf) or M.st[buf].name
    elseif vim.bo[buf].buftype == "terminal" then
      text = "shell"
    else
      text = clean(fn.fnamemodify(api.nvim_buf_get_name(buf), ":t"))
    end
    if fn.strdisplaywidth(text) <= max then return text end
    local out, width = {}, 0
    for _, char in ipairs(fn.split(text, "\\zs")) do
      width = width + fn.strdisplaywidth(char)
      if width > max - 1 then break end
      out[#out + 1] = char
    end
    return table.concat(out) .. "…"
  end

  -- The agents panel gets the lines of its list (one spare), at most half the
  -- column, lazygit under it the rest of the sidebar. A longer list scrolls.
  local function fit()
    for _, w in ipairs(fn.win_findbuf(M.side)) do
      local below = api.nvim_win_call(w, function() return fn.win_getid(fn.winnr("j")) end)
      if below ~= w then
        local column = api.nvim_win_get_height(w) + api.nvim_win_get_height(below)
        api.nvim_win_set_height(w, math.min(api.nvim_buf_line_count(M.side) + 1, math.floor(column / 2)))
      end
    end
  end

  -- The branch checked out in `dir`'s repository, read from its HEAD file, not
  -- from git: the panel asks every second. nil outside a repository and on a
  -- detached HEAD. In a worktree (or a submodule) .git is a file that names
  -- the git directory.
  local function first_line(path)
    local file = io.open(path)
    if not file then return nil end
    local line = file:read("*l")
    file:close()
    return line
  end
  function M.branch(dir)
    local root = dir and vim.fs.root(dir, ".git")
    if not root then return nil end
    local gitdir = root .. "/.git"
    local link = fn.isdirectory(gitdir) == 0 and (first_line(gitdir) or ""):match("^gitdir: (.+)$")
    if link then gitdir = link:sub(1, 1) == "/" and link or root .. "/" .. link end
    local branch = (first_line(gitdir .. "/HEAD") or ""):match("^ref: refs/heads/(.+)$")
    return branch and clean(branch)
  end
  -- The git panel's winbar: its name and the branch. The winbar is statusline
  -- syntax: a "%" in the branch is doubled.
  local function git_bar(dir)
    local branch = M.branch(dir)
    return " GIT" .. (branch and " · " .. branch:gsub("%%", "%%%%") or "")
  end

  -- The agents panel: a blank line, then per space its number and directory
  -- (brighter for the current space), and per agent two rows, both targets
  -- for <CR>: what it is doing (its title, cut at the panel's width) behind a
  -- bar in its status colour, and under it its name and status. An agent
  -- without a title has its name on the first row and only its status under
  -- it. A blank line between spaces. Colours are extmarks, redone only when
  -- the text or the current space changes.
  local NS = api.nvim_create_namespace("mux")
  local function render()
    local lines, rows, marks, seen, n = { "" }, {}, {}, {}, 0
    local function mark(col, end_col, hl) marks[#marks + 1] = { #lines - 1, col, end_col or #lines[#lines], hl } end
    for _, tab in ipairs(api.nvim_list_tabpages()) do
      local dir = vim.t[tab].mux_dir
      if dir and not seen[dir] then
        seen[dir], n = true, n + 1
        if n > 1 then lines[#lines + 1] = "" end
        lines[#lines + 1] = " " .. n .. " " .. clean(vim.fs.basename(dir))
        mark(1, nil, dir == vim.t.mux_dir and "MuxSpaceCur" or "MuxSpace")
        for _, buf in ipairs(api.nvim_list_bufs()) do
          local s = M.st[buf]
          if s and s.dir == dir then
            local status = M.status(buf)
            local hl = "Mux" .. status:sub(1, 1):upper() .. status:sub(2)
            lines[#lines + 1] = " ▌ " .. M.label(buf, M.W - 4)
            rows[#lines] = { buf = buf }
            mark(1, 4, hl) -- ▌ is 3 bytes
            mark(5, nil, "MuxTitle")
            local meta = agent_title(buf) and s.name .. " · " or ""
            lines[#lines + 1] = "   " .. meta .. status
            rows[#lines] = { buf = buf }
            if meta ~= "" then mark(3, 3 + #meta, "MuxMeta") end
            mark(3 + #meta, nil, hl)
          end
        end
      end
    end
    M.rows = rows
    local text = table.concat(lines, "\n")
    if text .. "\n" .. tostring(vim.t.mux_dir) ~= M.drawn then
      M.drawn = text .. "\n" .. tostring(vim.t.mux_dir)
      if text ~= table.concat(api.nvim_buf_get_lines(M.side, 0, -1, false), "\n") then
        vim.bo[M.side].modifiable = true
        api.nvim_buf_set_lines(M.side, 0, -1, false, lines)
        vim.bo[M.side].modifiable = false
        fit()
      end
      api.nvim_buf_clear_namespace(M.side, NS, 0, -1)
      for _, m in ipairs(marks) do
        api.nvim_buf_set_extmark(M.side, NS, m[1], m[2], { end_col = m[3], hl_group = m[4] })
      end
    end
    -- The branch can change inside lazygit.
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if vim.b[api.nvim_win_get_buf(w)].mux_git then
        local bar = git_bar(vim.t.mux_dir)
        if vim.wo[w].winbar ~= bar then api.nvim_set_option_value("winbar", bar, { win = w, scope = "local" }) end
      end
    end
    vim.cmd("redrawtabline")
  end
  M.render = render
  -- Statuses change with time (working -> done), not only with events.
  M.timer = vim.uv.new_timer()
  M.timer:start(1000, 1000, vim.schedule_wrap(render))

  -- The colours, one palette for every Mux* group: Style.palette()
  -- (lua/style.lua), stylix's scheme through mini.base16, which init.lua sets
  -- up after this file: the groups are defined again at VimEnter and on every
  -- colorscheme change. Without it (-u NONE) the dither scheme stands in.
  local HL = {
    MuxPanel = { fg = "base05", bg = "base01" },
    MuxHeader = { fg = "base06", bg = "base02", bold = true },
    MuxSpace = { fg = "base04", bold = true },
    MuxSpaceCur = { fg = "base07", bold = true },
    MuxTitle = { fg = "base05" },
    MuxMeta = { fg = "base04" },
    MuxBlocked = { fg = "base0A" },
    MuxWorking = { fg = "base0C" },
    MuxDone = { fg = "base0B" },
    MuxIdle = { fg = "base04" },
    MuxNav = { fg = "base00", bg = "base0A", bold = true },
    MuxRule = { fg = "base03" },
  }
  local function highlights()
    M.pal = Style.palette()
    for name, spec in pairs(HL) do
      api.nvim_set_hl(0, name, { fg = M.pal[spec.fg], bg = spec.bg and M.pal[spec.bg], bold = spec.bold })
    end
  end
  highlights()
  api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, { group = group, callback = highlights })

  -- Two levels, as in a window manager. While navigating (M.nav) the plain
  -- h j k l move between windows and <CR> enters the focused one; inside a
  -- window they are vim's own keys again (scrolling an agent's output, moving
  -- in a file) until <Esc> in normal mode steps back out. The agents panel and
  -- the file tree are lists: j and k move in them up to their edges.
  M.nav = true
  local function set_nav(on)
    if M.nav == on then return end
    M.nav = on
    vim.schedule(function() vim.cmd("redrawtabline") end)
  end

  -- Goes to an agent: its window if it has one, else a new one in its space.
  local function focus(buf)
    set_nav(false)
    local win = fn.win_findbuf(buf)[1]
    if win then return api.nvim_set_current_win(win) end -- also switches tabpage
    local tab = space_tab(M.st[buf].dir)
    if tab then api.nvim_set_current_tabpage(tab) end
    place()
    api.nvim_set_current_buf(buf)
  end

  -- Starts `cmd` as an agent of the current space, in the stack, and returns
  -- its buffer. $MUX_BUF tells the agent's hooks which buffer to flag (M.signal).
  function M.agent(name, cmd, env)
    set_nav(false)
    place()
    local buf = api.nvim_get_current_buf()
    local dir = vim.t.mux_dir or fn.getcwd(-1, 0)
    -- A space can run several of the same agent: claude, claude 2, ...
    local n = 1
    for _, other in pairs(M.st) do
      if other.dir == dir and other.base == name then n = n + 1 end
    end
    local s = { name = n > 1 and name .. " " .. n or name, base = name, dir = dir, out = 0 }
    M.st[buf] = s
    -- The size its program was last drawn at. A folded window keeps its
    -- height, so only its width counts then.
    local function size()
      local win = fn.win_findbuf(buf)[1]
      if not win then return s.size end
      local height = api.nvim_win_get_height(win)
      if height > 0 then s.height = height end
      return api.nvim_win_get_width(win) * 10000 + (s.height or 0)
    end
    s.size = size()
    vim.bo[buf].scrollback = 100000
    fn.jobstart(cmd, {
      term = true,
      cwd = fn.getcwd(-1, 0),
      env = vim.tbl_extend("force", env or {}, { MUX_BUF = tostring(buf) }),
      -- The program's own output (unlike on_lines, not nvim reflowing the
      -- buffer) is the activity the sidebar reports.
      on_stdout = function()
        if M.st[buf] ~= s then return end
        -- A program redraws when its window changes size: that is not activity.
        if size() ~= s.size then s.size, s.resized = size(), now() end
        if now() - (s.resized or 0) < 1000 then return end
        s.out = now()
        if api.nvim_get_current_buf() ~= buf and not s.unseen then s.unseen, s.since = true, s.since or now() end
      end,
    })
    -- The folded window's status line is the item's title.
    local title = s.name .. " " .. vim.fs.basename(dir)
    if not pcall(api.nvim_buf_set_name, buf, title) then pcall(api.nvim_buf_set_name, buf, title .. " #" .. buf) end
    -- Reached through the panel and <M-a>, not the buffer list (<leader>fb).
    vim.bo[buf].buflisted = false
    vim.cmd("startinsert")
    render()
    return buf
  end

  -- Called by an agent through $NVIM (claude-notify in ../../ai): "blocked" =
  -- needs an answer now, "done" = its turn finished. Returns a number because
  -- --remote-expr prints the result.
  function M.signal(buf, state)
    local s = M.st[buf]
    if not s then return 0 end
    -- No flag for the agent that is being looked at.
    if buf == api.nvim_get_current_buf() and #api.nvim_list_uis() > 0 then return 0 end
    s.state, s.since = state, now()
    if state == "done" then s.out = 0 end -- finished: do not wait for it to go quiet
    render()
    return 1
  end

  -- Goes to the agent that has waited longest, blocked ones before finished ones.
  function M.jump()
    local best, best_rank
    for buf, s in pairs(M.st) do
      local status = M.status(buf)
      if status == "blocked" or status == "done" then
        local rank = (status == "blocked" and 0 or 1e15) + (s.since or 0)
        if not best_rank or rank < best_rank then best, best_rank = buf, rank end
      end
    end
    if not best then return vim.notify("mux: no agent is waiting") end
    focus(best)
  end

  -- The notes file of the current space, in the stack.
  -- ecomono: one fixed name per space. Upgrade: vim.g.mux_notes per project.
  function M.notes()
    set_nav(false)
    local file = fn.fnamemodify(vim.g.mux_notes or "todo.md", ":p")
    local win = fn.win_findbuf(fn.bufnr(file))[1]
    if win and api.nvim_win_get_tabpage(win) == api.nvim_get_current_tabpage() then
      api.nvim_set_current_win(win)
    else
      place()
      vim.cmd("edit " .. fn.fnameescape(file))
    end
    vim.cmd("stopinsert")
  end

  function M.shell()
    set_nav(false)
    place()
    vim.cmd("terminal")
    vim.cmd("startinsert")
  end

  -- lazygit's config, written when its job starts, so the colours are the live
  -- palette (M.pal). A lazygit already running keeps the colours it started
  -- with: 0.66.3 does not apply a rewritten config file. Its layout follows
  -- its window instead (portraitMode auto is read on every redraw): the side
  -- panels stacked over the diff at M.W columns, beside it when lazygit has
  -- the room (alone or zoomed), so a switch needs no restart. Nothing that
  -- only fits a wide screen (command log, tips, footer, panel numbers);
  -- single sharp borders; the commits panel draws the branch graph.
  -- ecomono: the user's own lazygit config is not read. Upgrade: put it first
  -- in --use-config-file.
  local function lazygit_config()
    local function color(base, bold) return '["' .. M.pal[base] .. '"' .. (bold and ", bold" or "") .. "]" end
    return {
      "disableStartupPopups: true",
      "gui:",
      "  border: single",
      "  portraitMode: auto",
      "  portraitModeAutoMaxWidth: " .. M.W,
      "  portraitModeAutoMinHeight: 0",
      "  expandFocusedSidePanel: true",
      "  showListFooter: false",
      "  showCommandLog: false",
      "  showBottomLine: false",
      "  showRandomTip: false",
      "  showPanelJumps: false",
      "  theme:",
      "    activeBorderColor: " .. color("base0A", true),
      "    inactiveBorderColor: " .. color("base04"),
      "    selectedLineBgColor: " .. color("base02"),
      "    optionsTextColor: " .. color("base0D"),
      "    defaultFgColor: " .. color("base05"),
      "    unstagedChangesColor: " .. color("base08"),
      "git:",
      "  log:",
      "    showGraph: always",
    }
  end

  -- The sidebar: the agents panel ("agents"), lazygit in a git repository
  -- ("git"), or both ("both"), stacked in one column with the agents above.
  -- Each is a toggle, like the file tree, in the current tab only: every tab
  -- starts without them. "both" opens whichever is missing, or closes both
  -- when both are shown (outside a repository: the agents panel alone).
  -- Showing or hiding a panel evens the stack out ('equalalways'). The column
  -- is M.W wide, or half the screen for lazygit alone (side_width). Hidden,
  -- lazygit keeps running, one per space; quit (q), it takes its window with
  -- it until it is shown again.
  function M.sidebar(which)
    which = which or "both"
    local agents, git
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      local buf = api.nvim_win_get_buf(w)
      if buf == M.side then agents = w elseif vim.b[buf].mux_git then git = w end
    end
    local dir = vim.t.mux_dir
    local repo = dir ~= nil and vim.fs.root(dir, ".git") ~= nil
    local show = { agents = agents ~= nil, git = git ~= nil }
    if which == "both" then
      local on = not (agents and (git or not repo))
      show.agents, show.git = on, on
    else
      show[which] = not show[which]
    end
    if show.git and not repo then
      show.git = false
      if which == "git" then vim.notify("mux: not a git repository") end
    end
    if git and not show.git then
      api.nvim_win_close(git, false)
      git = nil
    end
    if agents and not show.agents then
      api.nvim_win_close(agents, false)
      agents = nil
    end
    -- Both windows keep the column's width; a split does not copy it. The
    -- winbar is the panel's name on a band (and the branch, git_bar).
    local function sidebar_win(name, hl)
      for option, value in pairs({
        winfixwidth = true, number = false, relativenumber = false, signcolumn = "no", wrap = false, cursorline = name == "AGENTS",
        winbar = name == "GIT" and git_bar(dir) or " " .. name, winhighlight = hl .. "WinBar:MuxHeader,WinBarNC:MuxHeader,WinSeparator:MuxRule",
      }) do
        api.nvim_set_option_value(option, value, { win = 0, scope = "local" })
      end
    end
    local opened
    if show.agents and not agents then
      if git and show.git then
        api.nvim_set_current_win(git)
        vim.cmd("aboveleft split")
      else
        vim.cmd("topleft vertical " .. M.W .. " split")
      end
      api.nvim_win_set_buf(0, M.side)
      sidebar_win("AGENTS", "Normal:MuxPanel,")
      agents, opened = api.nvim_get_current_win(), api.nvim_get_current_win()
    end
    if show.git and not git then
      local where = agents and "belowright" or "topleft vertical " .. M.W
      if agents then api.nvim_set_current_win(agents) end
      local buf = M.git[dir]
      if buf and api.nvim_buf_is_valid(buf) then
        vim.cmd(where .. " split") -- :sbuffer would read the width as a buffer number
        api.nvim_win_set_buf(0, buf)
      else
        vim.cmd(where .. " new")
        buf = api.nvim_get_current_buf()
        local config = fn.tempname() .. ".yml"
        fn.writefile(lazygit_config(), config)
        local started, job = pcall(fn.jobstart, { "lazygit", "--use-config-file", config }, {
          term = true,
          cwd = dir,
          on_exit = vim.schedule_wrap(function()
            os.remove(config)
            if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
          end),
        })
        if started and job > 0 then
          M.git[dir] = buf
          vim.b[buf].mux_git = true
          vim.bo[buf].filetype = "mux-git" -- lualine's extension (neovim/default.nix) draws its rule
          vim.bo[buf].buflisted = false
          pcall(api.nvim_buf_set_name, buf, "lazygit " .. vim.fs.basename(dir))
        else
          -- lazygit missing, or the directory gone: no window, buffer or
          -- config left behind, and the next toggle tries again.
          os.remove(config)
          api.nvim_buf_delete(buf, { force = true })
          buf = nil
          vim.notify("mux: lazygit did not start" .. (started and "" or ": " .. tostring(job)), vim.log.levels.WARN)
        end
      end
      if buf then
        sidebar_win("GIT", "")
        opened = opened or api.nvim_get_current_win()
      end
    end
    -- The agents panel over lazygit keeps the height of its list (fit).
    if agents and show.agents then vim.wo[agents][0].winfixheight = true end
    side_fit()
    fit()
    if opened then api.nvim_set_current_win(opened) end
    vim.cmd("wincmd =")
    vim.cmd("stopinsert")
  end

  -- A new tab of space `dir` (default: the current space): one stack window on
  -- the start screen, without the agents panel. `reuse` takes the current tabpage.
  function M.tab(dir, reuse)
    dir = dir or vim.t.mux_dir or fn.getcwd(-1, 0)
    if not reuse then
      vim.cmd("tabnew")
      if M.dash and api.nvim_buf_is_valid(M.dash) then api.nvim_set_current_buf(M.dash) end
    end
    vim.cmd("tcd " .. fn.fnameescape(dir))
    vim.t.mux_dir = dir
    M.last[dir] = api.nvim_get_current_tabpage()
    render()
  end

  -- Tab `n` of the current space, or the one `step` tabs away from this one.
  function M.go(n, step)
    local tabs = space_tabs(vim.t.mux_dir)
    for i, tab in ipairs(tabs) do
      if step and tab == api.nvim_get_current_tabpage() then n = (i - 1 + step) % #tabs + 1 end
    end
    if tabs[n] then api.nvim_set_current_tabpage(tabs[n]) end
  end

  -- Sends the focused window to tab `n` of the space and stays here, as a
  -- window manager moves a window to another workspace. One past the last tab
  -- makes a new one.
  function M.send(n)
    local buf, win, here = api.nvim_get_current_buf(), api.nvim_get_current_win(), api.nvim_get_current_tabpage()
    local tabs = space_tabs(vim.t.mux_dir)
    if buf == M.side or vim.b[buf].mux_git or buf == M.dash or tabs[n] == here or n > #tabs + 1 then return end
    if #stack_wins(here) == 1 then api.nvim_win_set_buf(win, start_screen()) else api.nvim_win_close(win, false) end
    if tabs[n] then api.nvim_set_current_tabpage(tabs[n]) else M.tab() end
    place()
    api.nvim_set_current_buf(buf)
    api.nvim_set_current_tabpage(here)
    vim.cmd("stopinsert")
    render()
  end

  -- Hyprland's fullscreen for one window: the focused one takes the whole
  -- stack (the sidebar and the file tree keep their width; lazygit, in the
  -- sidebar, takes the whole tab) and the same call gives every window its
  -- size back. Focus can move while zoomed. A window opened by place()
  -- unzooms first; after one opened or closed some other way the exact sizes
  -- no longer apply, so unzooming evens them out.
  function M.zoom()
    local wins = table.concat(vim.tbl_filter(function(w) return api.nvim_win_get_config(w).relative == "" end, api.nvim_tabpage_list_wins(0)), " ")
    local zoom = vim.t.mux_zoom
    if zoom then
      vim.t.mux_zoom = nil
      return vim.cmd(zoom.wins == wins and zoom.cmd or "wincmd =")
    end
    if api.nvim_get_current_buf() == M.side then return end
    vim.t.mux_zoom = { cmd = fn.winrestcmd(), wins = wins }
    local fixed, col = {}, api.nvim_win_get_position(0)[2]
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      local c, width = api.nvim_win_get_position(w)[2], api.nvim_win_get_width(w)
      if vim.wo[w].winfixwidth and not (c <= col and col < c + width) then fixed[w] = width end
    end
    vim.cmd("wincmd _ | wincmd |") -- takes from fixed-width windows too
    -- Their width back, but for the column of the zoomed window (lazygit's).
    for w, width in pairs(fixed) do api.nvim_win_set_width(w, width) end
  end

  -- The window indicators: the tabs of the current space, numbered as <M-1>..
  -- <M-9> take them, each named after the window it last had focus in (an
  -- agent's title), "+N" for its other windows, with "!" while an agent in it
  -- is blocked and "*" while one is done. The marks keep the tab's background
  -- (%$...$ inherits it).
  -- The tabline does not scroll and nvim cuts a line that is too long at its
  -- start, so the line is fitted here, from what each tab really draws, and
  -- the current tab is whole from 30 columns on (its 12-cell label, number,
  -- "+N" and mark for up to 99 tabs and windows, "<", ">" and the NAV band;
  -- narrower, nvim cuts it). The labels share the room equally, 12
  -- to 48 cells; short of room the current tab keeps 12 and the others
  -- shrink to 4, then show their number alone; still short, only the tabs
  -- around the current one are drawn, "<" and ">" standing for the rest.
  function M.tabline()
    local tabs, cur = space_tabs(vim.t.mux_dir), api.nvim_get_current_tabpage()
    local items, sel = {}, 1
    for i, tab in ipairs(tabs) do
      local wins, mark = stack_wins(tab), ""
      local src = wins[1]
      for _, win in ipairs(wins) do
        local status = M.status(api.nvim_win_get_buf(win))
        if win == api.nvim_tabpage_get_win(tab) then src = win end
        if status == "blocked" then
          mark = "%$MuxBlocked$ !"
        elseif status == "done" and mark == "" then
          mark = "%$MuxDone$ *"
        end
      end
      local buf = src and api.nvim_win_get_buf(src)
      local more = #wins > 1 and " +" .. #wins - 1 or ""
      items[i] = {
        buf = buf ~= M.dash and buf or nil, more = more, mark = mark,
        hl = tab == cur and "%#TabLineSel#" or "%#TabLine#",
        -- The cells around the label: " {i} ", " +N", the mark (2).
        around = #tostring(i) + 3 + #more + (mark == "" and 0 or 2),
      }
      if tab == cur then sel = i end
    end
    local function label(item, max)
      local text = item.buf and M.label(item.buf, max) or ""
      return text == "" and "-" or text
    end
    for _, item in ipairs(items) do item.want = fn.strdisplaywidth(label(item, math.huge)) end
    -- The cells drawn with the current tab's label cut to `own` and the
    -- others' to `other` (nil: the number alone), the rules between tabs included.
    local function width(own, other)
      local total = #items - 1
      for i, item in ipairs(items) do
        local max = i == sel and own or other
        total = total + item.around + (max and math.min(item.want, max) or -1)
      end
      return total
    end
    local room = vim.o.columns - (M.nav and 5 or 0) -- the NAV band
    local own, other = 12, nil
    for max = 48, 12, -1 do
      if width(max, max) <= room then own, other = max, max break end
    end
    if not other then
      for max = 11, 4, -1 do
        if width(own, max) <= room then other = max break end
      end
    end
    local parts, widths, used = {}, {}, #items - 1
    for i, item in ipairs(items) do
      local max = i == sel and own or other
      local text = max and label(item, max)
      parts[i] = item.hl .. " " .. i .. (text and " " .. text:gsub("%%", "%%%%") or "") .. item.more .. item.mark .. " "
      widths[i] = item.around + (text and fn.strdisplaywidth(text) or -1)
      used = used + widths[i]
    end
    local first, last = 1, #parts
    if used > room then
      first, last, used = sel, sel, widths[sel] + 2 -- "<" and ">"
      local grew = true
      while grew do
        grew = false
        if widths[last + 1] and used + 1 + widths[last + 1] <= room then last, used, grew = last + 1, used + 1 + widths[last + 1], true end
        if widths[first - 1] and used + 1 + widths[first - 1] <= room then first, used, grew = first - 1, used + 1 + widths[first - 1], true end
      end
    end
    -- A rule between tabs, so neighbours do not run together.
    return (first > 1 and "%#TabLineFill#<" or "") .. table.concat(parts, "%#MuxRule#│", first, last)
      .. (last < #parts and "%#TabLineFill#>" or "") .. "%#TabLineFill#%=" .. (M.nav and "%#MuxNav# NAV " or "")
  end
  vim.o.tabline = "%!v:lua.Mux.tabline()"

  -- Entry point of `dev`, through --remote-expr: the space of project `dir`,
  -- created if missing, without the agents panel (M.tab). `spec` (letters c o
  -- v, optional) opens claude, omp and the notes right away; without it the
  -- space starts on the start screen.
  function M.open(dir, spec)
    spec = spec or ""
    if not spec:match("^[vco]*$") then error("dev: bad SPEC '" .. spec .. "' (letters v c o)") end
    local tab = space_tab(dir)
    if tab then
      api.nvim_set_current_tabpage(tab)
    else
      -- A new server has one unused tab, showing the start screen (lua/pokemon.lua).
      local unused = not next(vim.tbl_filter(function(t) return vim.t[t].mux_dir ~= nil end, api.nvim_list_tabpages()))
      if unused and vim.bo.buftype == "terminal" then M.dash = api.nvim_get_current_buf() end
      M.tab(dir, unused)
    end
    if spec:find("c") then vim.cmd("ClaudeCode") end
    if spec:find("o") then M.agent("omp", "omp") end
    if spec:find("v") then M.notes() end
    render()
    return 1
  end

  -- claudecode.nvim terminal provider (see its entry in default.nix): claude in
  -- the stack of the current space instead of an external pane.
  -- :ClaudeCode always starts one more claude, as the external provider does;
  -- the calls the plugin makes on its own reuse the one in this tab.
  -- ecomono: selections are broadcast to every claude of this editor, whatever
  -- its space. Upgrade: one editor per project.
  local function claude_buf()
    for _, win in ipairs(stack_wins(0)) do
      local buf = api.nvim_win_get_buf(win)
      if M.st[buf] and M.st[buf].base == "claude" then return buf end
    end
  end
  -- The classic main-screen renderer keeps the transcript in nvim's terminal
  -- scrollback; the fullscreen one leaves a single screenful to scroll.
  local function classic(env)
    return vim.tbl_extend("force", env or {}, { CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN = "1" })
  end
  local function claude_new(cmd, env) M.agent("claude", cmd, classic(env)) end
  local function claude_open(cmd, env, _, focused)
    local prev = api.nvim_get_current_win()
    local buf = claude_buf()
    if buf then focus(buf) else M.agent("claude", cmd, classic(env)) end
    if focused == false then
      api.nvim_set_current_win(prev)
      if not M.st[api.nvim_get_current_buf()] then vim.cmd("stopinsert") end
    end
  end
  M.claude = {
    setup = function() end,
    is_available = function() return true end,
    open = claude_open,
    simple_toggle = claude_new,
    focus_toggle = claude_new,
    close = function()
      local buf = claude_buf()
      if buf then api.nvim_buf_delete(buf, { force = true }) end
    end,
    get_active_bufnr = claude_buf,
  }

  -- claudecode.nvim reports the current buffer's name as "the file you are in"
  -- unless it is its own terminal: it skips a "term://...claude" name (agents
  -- are renamed, so never) and the one buffer get_active_bufnr answers (the
  -- first claude of this tab's stack). Any other agent ("claude 3 org", omp)
  -- or the sidebar's panel and lazygit would reach every claude as the file
  -- being edited. Called from default.nix with its selection module.
  -- ecomono: wraps the module's three entry points (update, flush, demotion);
  -- a new one in the plugin would slip through. Upgrade: a plugin option for
  -- buffers to ignore.
  function M.guard_selection(sel)
    for _, name in ipairs({ "update_selection", "flush_visual_selection", "handle_selection_demotion" }) do
      local orig = sel[name]
      sel[name] = function(...)
        local buf = api.nvim_get_current_buf()
        if not (M.st[buf] or is_panel(buf)) then return orig(...) end
        sel._cancel_demotion_timer() -- as the plugin does for its own terminal
      end
    end
  end

  -- Visiting an agent marks it seen and, unless you are only passing over it
  -- while navigating, types into it. Typing starts later, and only if the
  -- agent is still there: the file tree splits an agent's window and then
  -- puts its own buffer in the split.
  api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      local buf = api.nvim_get_current_buf()
      local s = M.st[buf]
      if not s then return end
      s.state, s.unseen, s.since = nil, false, nil
      vim.schedule(function()
        if not M.nav and api.nvim_get_current_buf() == buf then vim.cmd("startinsert") end
      end)
      render()
    end,
  })
  -- A file opened over an agent or the panel goes in the stack beside them, as
  -- the notes do: the file tree and the pickers :edit in the window they were
  -- started from. Later, so that they finish with that window first.
  api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = function(args)
      local win, prev = api.nvim_get_current_win(), fn.bufnr("#")
      -- No alternate buffer (-1): vim.b[-1] raises, and the error's hit-enter prompt
      -- held a headless server's loop for 1 s at startup.
      if prev < 0 then return end
      if not (M.st[prev] or prev == M.side or vim.b[prev].mux_git) or api.nvim_buf_get_name(args.buf) == "" then return end
      for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
        if api.nvim_win_get_buf(w) == prev then return end -- still shown here (a :split of it)
      end
      vim.schedule(function()
        if not (api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == args.buf and api.nvim_buf_is_valid(prev)) then return end
        local cursor = api.nvim_win_get_cursor(win)
        api.nvim_win_set_buf(win, prev)
        -- Already in this stack: go there, as the notes do.
        local shown = vim.tbl_filter(function(w) return api.nvim_win_get_buf(w) == args.buf end, api.nvim_tabpage_list_wins(0))[1]
        if shown then
          api.nvim_set_current_win(shown)
        else
          place()
          api.nvim_set_current_buf(args.buf)
        end
        api.nvim_win_set_cursor(0, cursor)
        vim.cmd("stopinsert")
      end)
    end,
  })
  -- The sidebar keeps its width (side_width), also after a :vsplit of one of
  -- its windows is moved away (nvim-tree opens that way from the window it is
  -- started in): with lazygit under the panel, vim widens their column for it.
  -- lazygit alone follows the screen's width.
  api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    group = group,
    callback = function()
      if not vim.t.mux_zoom then side_fit() end
    end,
  })
  -- Typing anywhere means you are inside that window.
  api.nvim_create_autocmd({ "TermEnter", "InsertEnter" }, { group = group, callback = function() set_nav(false) end })
  api.nvim_create_autocmd({ "TabEnter", "TabClosed" }, {
    group = group,
    callback = function()
      if vim.t.mux_dir then M.last[vim.t.mux_dir] = api.nvim_get_current_tabpage() end
      vim.schedule(render)
    end,
  })
  -- An agent that exits takes its window with it; the stack never empties.
  api.nvim_create_autocmd("TermClose", {
    group = group,
    callback = function(args)
      if not M.st[args.buf] then return end
      M.st[args.buf] = nil
      vim.schedule(function()
        if not api.nvim_buf_is_valid(args.buf) then return end
        for _, win in ipairs(fn.win_findbuf(args.buf)) do
          if #stack_wins(api.nvim_win_get_tabpage(win)) == 1 then api.nvim_win_set_buf(win, start_screen()) end
        end
        api.nvim_buf_delete(args.buf, { force = true })
        render()
      end)
    end,
  })

  -- Every key is <leader> plus letters or an Alt chord, as in the rest of the
  -- config. Alt chords also work while typing into an agent; <M-a> and
  -- <M-1>..<M-9> are the tab chords.
  local map = vim.keymap.set
  map("n", "<CR>", function()
    local row = M.rows[fn.line(".")]
    if row then focus(row.buf) end
  end, { buffer = M.side, desc = "Go to agent" })
  -- The navigating level (see M.nav). In a list (the panel, the tree) j and k
  -- move in it and leave it only past its last or first line, as from the
  -- panel down to lazygit.
  for _, key in ipairs({ "h", "j", "k", "l" }) do
    map("n", key, function()
      local list = api.nvim_get_current_buf() == M.side or vim.bo.filetype == "NvimTree"
      local inside = key == "j" and fn.line(".") < fn.line("$") or key == "k" and fn.line(".") > 1
      return M.nav and not (list and inside) and "<Cmd>wincmd " .. key .. "<CR>" or key
    end, { expr = true, desc = "Window " .. key .. " while navigating" })
  end
  map("n", "<CR>", function()
    if not M.nav then return "<CR>" end
    set_nav(false)
    return ""
  end, { expr = true, desc = "Enter the window while navigating" })
  map("n", "<Esc>", function()
    set_nav(true)
    return "<Esc>"
  end, { expr = true, desc = "Back to navigating between windows" })
  map({ "n", "t" }, "<M-a>", M.jump, { desc = "Agent waiting for input" })
  for i = 1, 9 do
    map({ "n", "t" }, "<M-" .. i .. ">", function() M.go(i) end, { desc = "Tab " .. i .. " of this space" })
  end
  map("n", "gt", function() M.go(nil, 1) end, { desc = "Next tab of this space" })
  map("n", "gT", function() M.go(nil, -1) end, { desc = "Previous tab of this space" })
  -- Resizing as a window manager does it: alt+shift+hjkl moves the right or
  -- the bottom edge of the focused window (the left or the top one of the
  -- last window). Opening or closing a window evens the sizes out again
  -- ('equalalways'). The stack is side by side, so J and K act only on a
  -- window that shares its column (a :split): a full-height one would hand
  -- the lines to the command line.
  local split = "if winnr('j') != winnr() || winnr('k') != winnr() | "
  for key, cmd in pairs({ H = "vertical resize -5", L = "vertical resize +5", J = split .. "resize +3 | endif", K = split .. "resize -3 | endif" }) do
    map({ "n", "t" }, "<M-" .. key .. ">", "<Cmd>" .. cmd .. "<CR>", { desc = "Resize window" })
  end
  -- 'langmap' applies inside Alt chords (lua/keymaps.lua), so alt+f is on the
  -- physical F key, the one Hyprland's super+f uses.
  map({ "n", "t" }, "<M-f>", M.zoom, { desc = "Zoom window (toggle)" })
  map("n", "<leader>mf", M.zoom, { desc = "Zoom window (toggle)" })
  map("n", "<leader>mw", M.jump, { desc = "Agent waiting for input" })
  map("n", "<leader>ma", function() M.sidebar("agents") end, { desc = "Agents panel (toggle)" })
  map("n", "<leader>mg", function() M.sidebar("git") end, { desc = "Git panel (toggle)" })
  map("n", "<leader>ms", function() M.sidebar("both") end, { desc = "Agents and git panels (toggle)" })
  map("n", "<leader>mc", function() M.tab() end, { desc = "New tab in this space" })
  for i = 1, 9 do
    map("n", "<leader>m" .. i, function() M.send(i) end, { desc = "Send window to tab " .. i })
  end
  map("n", "<leader>mn", M.notes, { desc = "Notes" })
  map("n", "<leader>mt", M.shell, { desc = "Shell" })
  map("n", "<leader>md", "<Cmd>detach<CR>", { desc = "Detach (server keeps running)" })
  map("n", "<leader>ml", function() Sessions.pick() end, { desc = "Switch to another dev session" })
  map("n", "<leader>mk", "<Cmd>Telescope keymaps<CR>", { desc = "Search keymaps" })
  -- The buffers of this space: the files under its directory (agents are unlisted).
  map("n", "<leader>fb", function() require("telescope.builtin").buffers({ cwd = vim.t.mux_dir }) end, { desc = "Buffers of this space" })
  api.nvim_create_autocmd("VimEnter", {
    group = group,
    callback = function()
      local ok, wk = pcall(require, "which-key")
      if ok then wk.add({ { "<leader>m", group = "mux" } }) end
    end,
  })
end
