-- intro-style start screen: random gen 1-3 pokemon sprite (krabby) centered,
-- with version + hints below, replacing the stock :intro
vim.api.nvim_create_autocmd("VimEnter", {
  callback = function()
    if vim.fn.argc() > 0 then
      return
    end
    -- Without krabby, or when it fails, the screen has no sprite: the rest
    -- (the session list among it) stays.
    local sprite = {}
    if vim.fn.executable("krabby") == 1 then
      local out = vim.fn.system({ "krabby", "random", "1-3", "--no-mega", "--no-gmax", "--no-regional" })
      if vim.v.shell_error == 0 then sprite = vim.split(out:gsub("\n+$", ""), "\n") end
    end
    local sprite_w = 0
    for _, l in ipairs(sprite) do
      local w = vim.fn.strdisplaywidth((l:gsub("\27%[[%d;]*m", "")))
      if w > sprite_w then sprite_w = w end
    end

    -- No line may wrap: the terminal would push every later line down and
    -- <CR> would act on the row above the cursor. A sprite wider than the
    -- window is left out, a wider text line cut to end in "…".
    local win_w = vim.api.nvim_win_get_width(0)
    local win_h = vim.api.nvim_win_get_height(0)
    if sprite_w > win_w then sprite, sprite_w = {}, 0 end
    local function fit(text)
      if vim.fn.strdisplaywidth(text) <= win_w then return text end
      local cut = {}
      for _, char in ipairs(vim.fn.split(text, "\\zs")) do
        if vim.fn.strdisplaywidth(table.concat(cut) .. char) > win_w - 1 then break end
        cut[#cut + 1] = char
      end
      return table.concat(cut) .. "…"
    end

    local v = vim.version()
    local info = {
      ("NVIM v%d.%d.%d"):format(v.major, v.minor, v.patch),
      "",
      "<space>ff  find files",
      "<space>fg  grep",
      "<space>e   file tree",
      "q          close",
    }
    -- Plain nvim only (a dev server, lua/mux.lua, keeps this screen for its
    -- lifetime: a list would go stale): the dev sessions to continue and one
    -- more to start here, numbered, as one block of equal-width lines
    -- (lua/sessions.lua). rows[i] is info[first + i].
    local rows, first, S = {}, #info, _G.Sessions
    if not vim.g.mux and S then
      -- A failure there must not cost the start screen.
      local ok, list = pcall(S.list)
      if not ok then list = {} end
      local w = 0
      for _, s in ipairs(list) do w = math.max(w, vim.fn.strdisplaywidth(Style.clean(s.name))) end
      for _, s in ipairs(list) do
        rows[#rows + 1] = { text = S.text(s, w), act = function() S.attach(s.sock) end }
      end
      local here = vim.fn.getcwd()
      -- The directory as the shell names it (symlinks kept), as `dev` opens it.
      if vim.env.PWD and vim.uv.fs_realpath(vim.env.PWD) == here then here = vim.env.PWD end
      rows[#rows + 1] = { text = "new session here", act = function() S.new(here) end }
      info[#info + 1] = ""
      info[#info + 1] = "sessions"
      first = #info
      local width = 0
      for i, r in ipairs(rows) do
        r.text = fit((i <= 9 and i .. "  " or "   ") .. r.text)
        width = math.max(width, vim.fn.strdisplaywidth(r.text))
      end
      for _, r in ipairs(rows) do info[#info + 1] = r.text .. string.rep(" ", width - vim.fn.strdisplaywidth(r.text)) end
    end

    local pad = string.rep(" ", math.max(0, math.floor((win_w - sprite_w) / 2)))
    local top = math.max(1, math.floor((win_h - #sprite - #info - 2) / 2))

    local lines = {}
    for _ = 1, top do lines[#lines + 1] = "" end
    for _, l in ipairs(sprite) do lines[#lines + 1] = pad .. l end
    lines[#lines + 1] = ""
    -- Secondary text in base04 (lua/style.lua): ANSI 90 is base03 here, a
    -- line colour, close to invisible on base00.
    local pal = Style.palette()
    local function ansi(hex)
      return ("\27[38;2;%d;%d;%dm"):format(tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16))
    end
    local fg = ansi(pal.base04)
    -- The status words of a session row in the colours of the agents panel
    -- (lua/mux.lua); only after the agent count, so a project named "idle"
    -- keeps its own colour.
    local STATUS = { blocked = "base0A", working = "base0C", done = "base0B", idle = "base04" }
    local function paint(l)
      return (l:gsub("(agents? · )(.*)", function(head, tail)
        return head .. tail:gsub("%a+", function(word) return STATUS[word] and ansi(pal[STATUS[word]]) .. word .. fg end)
      end, 1))
    end
    for i, l in ipairs(info) do
      l = fit(l)
      -- The block's header starts where its rows start, not centred over them.
      local ref = i == first and #rows > 0 and info[first + 1] and fit(info[first + 1]) or l
      local ipad = string.rep(" ", math.max(0, math.floor((win_w - vim.fn.strdisplaywidth(ref)) / 2)))
      lines[#lines + 1] = ipad .. fg .. (i > first and paint(l) or l) .. "\27[0m"
    end

    local replaced = vim.api.nvim_get_current_buf()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, buf)
    -- Under `dev` (lua/mux.lua) the empty buffer this replaces would stay
    -- listed for the server's lifetime, a pick in <leader>fb that opens nothing.
    if vim.g.mux then vim.api.nvim_buf_delete(replaced, {}) end
    -- no line numbers / signcolumn on the start screen
    vim.wo.number = false
    vim.wo.relativenumber = false
    vim.wo.signcolumn = "no"
    -- terminal buffer only so krabby's ANSI colors render; no process behind it
    local chan = vim.api.nvim_open_term(buf, {})
    vim.api.nvim_chan_send(chan, table.concat(lines, "\r\n"))
    vim.bo[buf].bufhidden = "wipe"
    -- processless terminal swallows keys in terminal-insert: never allow it
    vim.api.nvim_create_autocmd("TermEnter", { buffer = buf, command = "stopinsert" })
    vim.keymap.set("n", "q", "<cmd>bd!<cr>", { buffer = buf, silent = true })
    -- A session row: <CR> on it or its number.
    local at = top + #sprite + 1 + first -- buffer line of rows[i] = at + i
    for i, r in ipairs(rows) do
      if i <= 9 then vim.keymap.set("n", tostring(i), r.act, { buffer = buf, nowait = true, desc = r.text }) end
    end
    if rows[1] then
      vim.keymap.set("n", "<CR>", function()
        local r = rows[vim.api.nvim_win_get_cursor(0)[1] - at]
        if r then r.act() end
      end, { buffer = buf, desc = "Session on this line" })
    end
    vim.schedule(function()
      if vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_win_set_cursor, 0, { 1, 0 })
      end
    end)
  end,
})
