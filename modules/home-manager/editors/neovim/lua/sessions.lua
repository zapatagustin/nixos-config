-- The sessions of `dev` (shells/zsh/dev.zsh): its long-lived headless servers
-- (lua/mux.lua), listed and attached to from any nvim. Loaded in plain nvim
-- too: the start screen (lua/pokemon.lua) offers them, and <leader>ml inside a
-- session switches to another one. Attaching moves this terminal's UI to that
-- server with :connect (neovim 0.12).
--
-- A server is never sent a blocking request: a busy or hung one must not
-- freeze this UI. A call is two notifications (name this channel, run the
-- code) and the code answers with a notification to the channel of that name,
-- which the caller waits for with a timeout.
do
  local api, fn, uv = vim.api, vim.fn, vim.uv
  local S = { replies = {} }
  _G.Sessions = S

  -- Socket naming, as _dev_sock and _dev_project_id in dev.zsh do it
  -- (check-sessions.lua runs both on the same paths).
  function S.dir()
    local rt = vim.env.XDG_RUNTIME_DIR
    return rt and rt ~= "" and rt or "/tmp"
  end
  function S.sock(id) return S.dir() .. "/nvim-mux-" .. id .. ".sock" end
  -- The project of `dir`: its git root, else itself, symlinks resolved.
  function S.root(dir)
    local real = uv.fs_realpath(dir) or dir
    return vim.fs.root(real, ".git") or real
  end
  function S.id(dir) return fn.sha256(S.root(dir)):sub(1, 12) end

  local REMOTE = [[
    local token, code, args = ...
    local ok, value = pcall(loadstring(code), unpack(args))
    if not ok then value = tostring(value) end
    for _, c in ipairs(vim.api.nvim_list_chans()) do
      if c.client and c.client.name == token then
        vim.rpcnotify(c.id, "nvim_exec_lua", "local t, ok, v = ...; Sessions.replies[t] = { ok = ok, value = v }", { token, ok, value })
      end
    end
  ]]
  local seq = 0
  -- Runs the Lua chunk `code` (`...` = `args`) on every server of `socks` at
  -- once and waits up to `ms` for them. Returns { [sock] = value } of those
  -- that answered and { [sock] = error } of those whose code failed; a dead
  -- server (a stale socket refuses the connection) or a busy one is in neither.
  function S.call(socks, code, args, ms)
    local chans, tokens = {}, {}
    for _, sock in ipairs(socks) do
      local ok, ch = pcall(fn.sockconnect, "pipe", sock, { rpc = true })
      if ok and ch > 0 then
        seq = seq + 1
        local token = ("sessions-%d-%d"):format(uv.os_getpid(), seq)
        chans[sock], tokens[sock] = ch, token
        local d = vim.empty_dict()
        vim.rpcnotify(ch, "nvim_set_client_info", token, d, "msgpack-rpc", d, d)
        vim.rpcnotify(ch, "nvim_exec_lua", REMOTE, { token, code, args or {} })
      end
    end
    vim.wait(ms or 200, function()
      for _, token in pairs(tokens) do
        if not S.replies[token] then return false end
      end
      return true
    end, 2)
    local out, errs = {}, {}
    for sock, token in pairs(tokens) do
      local r = S.replies[token]
      S.replies[token] = nil
      if r and r.ok then out[sock] = r.value elseif r then errs[sock] = r.value end
      pcall(fn.chanclose, chans[sock])
    end
    return out, errs
  end
  -- The probe: an answer within `ms`.
  function S.alive(sock, ms) return next((S.call({ sock }, "return 1", nil, ms))) ~= nil end

  -- What a session shows, read off its multiplexer: the directories of its
  -- spaces and how many of its agents are in each status (Mux.status).
  local INFO = [[
    local r, seen = { dirs = {}, agents = 0, blocked = 0, working = 0, done = 0 }, {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
      local dir = vim.t[tab].mux_dir
      if dir and not seen[dir] then seen[dir], r.dirs[#r.dirs + 1] = true, dir end
    end
    for buf in pairs(Mux and Mux.st or {}) do
      local status = Mux.status(buf)
      r.agents = r.agents + 1
      if status == "blocked" or status == "working" or status == "done" then r[status] = r[status] + 1 end
    end
    return r
  ]]

  -- The live sessions, by name: { sock, id, dir, name, agents, blocked,
  -- working, done, current }. `name` is the project's (the basename of its
  -- root) or the one given with `dev -n`.
  function S.list()
    local socks, here = {}, vim.v.servername
    pcall(function()
      for file, kind in vim.fs.dir(S.dir()) do
        if kind == "socket" and file:match("^nvim%-mux%-.+%.sock$") then socks[#socks + 1] = S.dir() .. "/" .. file end
      end
    end)
    local info = S.call(vim.tbl_filter(function(s) return s ~= here end, socks), INFO)
    -- This server is not called: it would have to answer while it waits.
    if vim.g.mux and vim.tbl_contains(socks, here) then info[here] = loadstring(INFO)() end
    local list = {}
    for _, sock in ipairs(socks) do
      local r = info[sock]
      if type(r) == "table" then
        local id = fn.fnamemodify(sock, ":t"):match("^nvim%-mux%-(.+)%.sock$")
        local root
        for _, dir in ipairs(r.dirs) do
          if S.id(dir) == id then root = S.root(dir) break end
        end
        list[#list + 1] = {
          sock = sock, id = id, dir = root or r.dirs[1], name = root and vim.fs.basename(root) or id,
          agents = r.agents, blocked = r.blocked, working = r.working, done = r.done, current = sock == here,
        }
      end
    end
    table.sort(list, function(a, b) return a.name < b.name or a.name == b.name and a.sock < b.sock end)
    return list
  end

  -- `nixos-config  2 agents · 1 blocked`, the name padded to `w` cells.
  -- Names come from directories: control bytes would reach the start
  -- screen's terminal as escape sequences.
  function S.text(s, w)
    local name = s.name:gsub("%c", "?")
    local n = s.agents
    local parts = { n == 1 and "1 agent" or n .. " agents" }
    -- The status words of the agents panel (lua/mux.lua).
    if s.blocked > 0 then parts[#parts + 1] = s.blocked .. " blocked" end
    if s.working > 0 then parts[#parts + 1] = s.working .. " working" end
    if s.done > 0 then parts[#parts + 1] = s.done .. " done" end
    if not parts[2] then parts[2] = "idle" end
    return name .. string.rep(" ", (w or 0) - fn.strdisplaywidth(name)) .. "  " .. table.concat(parts, " · ")
  end

  -- Moves this terminal to the session at `sock`. A failed :connect ends this
  -- nvim with no message, so only to a server that answers. :connect! also
  -- stops the server left behind, the one of a plain nvim; a dev server keeps
  -- running with its agents (plain :connect).
  function S.attach(sock)
    local warn = vim.log.levels.WARN
    if sock == vim.v.servername then return vim.notify("sessions: already in " .. sock) end
    if not vim.g.mux then
      for _, b in ipairs(api.nvim_list_bufs()) do
        if vim.bo[b].buftype == "" and vim.bo[b].modified then
          return vim.notify("sessions: unsaved changes in buffer " .. b, warn)
        end
      end
    end
    if not S.alive(sock) then return vim.notify("sessions: " .. sock .. " does not answer", warn) end
    vim.cmd((vim.g.mux and "connect " or "connect! ") .. fn.fnameescape(sock))
  end

  -- What `dev [-n NAME]` does from `dir`: the server of its project (or the
  -- named one), started if missing, with the space of `dir` open, attached.
  function S.new(dir, name)
    local warn = vim.log.levels.WARN
    if name and not (#name <= 32 and name:match("^[A-Za-z0-9_-]+$")) then
      return vim.notify("sessions: bad name '" .. name .. "' (1 to 32 of A-Z a-z 0-9 _ -)", warn)
    end
    local sock = S.sock(name or S.id(dir))
    if #sock > 107 then return vim.notify("sessions: socket path too long: " .. sock, warn) end
    if not S.alive(sock) then
      os.remove(sock)
      -- Its own session, stdio on /dev/null (libuv's default): it outlives this nvim.
      local handle
      handle = uv.spawn("nvim", { args = { "--headless", "--listen", sock, "--cmd", "let g:mux = 1" }, detached = true }, function()
        handle:close()
      end)
      if not handle then return vim.notify("sessions: could not start nvim", warn) end
      handle:unref()
      for _ = 1, 250 do
        if S.alive(sock, 20) then break end
        vim.wait(20)
      end
    end
    local out, errs = S.call({ sock }, "return Mux.open(...)", { dir, "" }, 2000)
    if out[sock] ~= 1 then return vim.notify("sessions: no space for " .. dir .. " in " .. sock .. ": " .. tostring(errs[sock]), warn) end
    S.attach(sock)
  end

  -- The list inside a session, to switch to another one.
  function S.pick()
    local list = S.list()
    local w = 0
    for _, s in ipairs(list) do w = math.max(w, fn.strdisplaywidth(s.name)) end
    vim.ui.select(list, {
      prompt = "sessions",
      format_item = function(s) return (s.current and "● " or "  ") .. S.text(s, w) end,
    }, function(s)
      if s then S.attach(s.sock) end
    end)
  end
end
