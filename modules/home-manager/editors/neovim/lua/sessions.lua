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
--
-- Agents run in these servers with their permission prompts off: a server is
-- never removed or replaced while it may run (busy is not dead), and a socket
-- of another user is never touched, nor what a server answers trusted.
do
  local api, fn, uv = vim.api, vim.fn, vim.uv
  local S = { replies = {} }
  _G.Sessions = S

  -- Socket naming, as _dev_dir, _dev_sock and _dev_project_id in dev.zsh do it
  -- (check-sessions.lua runs both on the same paths). No fallback to /tmp:
  -- nil and why when $XDG_RUNTIME_DIR is unset, not a directory of this user,
  -- or writable by its group or the world (0o22 = 18).
  function S.dir()
    local rt = vim.env.XDG_RUNTIME_DIR
    local st = rt and rt ~= "" and uv.fs_stat(rt)
    if st and st.type == "directory" and st.uid == uv.getuid() and bit.band(st.mode, 18) == 0 then return rt end
    return nil, "XDG_RUNTIME_DIR ('" .. (rt or "") .. "') is unset, not a directory of yours, or writable by others"
  end
  -- `id`: 12 hex for a project, n.NAME for `dev -n NAME`.
  function S.sock(id)
    local dir = S.dir()
    return dir and dir .. "/nvim-mux-" .. id .. ".sock"
  end
  -- The project of `dir`: its git root, else itself, symlinks resolved.
  function S.root(dir)
    local real = uv.fs_realpath(dir) or dir
    return vim.fs.root(real, ".git") or real
  end
  function S.id(dir) return fn.sha256(S.root(dir)):sub(1, 12) end
  -- A server's output, as _dev_log: one log per id, rewritten at every start.
  function S.log(id)
    local state = vim.env.XDG_STATE_HOME
    if not state or state == "" then state = vim.env.HOME .. "/.local/state" end
    return state .. "/nvim-mux/" .. id .. ".log"
  end
  -- The config a server started now would load, as `dev` names it (Mux.init).
  function S.init()
    local cfg = vim.env.XDG_CONFIG_HOME
    if not cfg or cfg == "" then cfg = vim.env.HOME .. "/.config" end
    return uv.fs_realpath(cfg .. "/nvim/init.lua") or cfg .. "/nvim/init.lua"
  end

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
  -- Whether a process listens on socket path `sock`, as _dev_listening: a
  -- line of /proc/net/unix with the listening flag, type stream, unconnected.
  -- Unreadable, it may: never call a socket stale without proof.
  local function listening(sock)
    local f = io.open("/proc/net/unix")
    if not f then return true end
    for line in f:lines() do
      local flags, kind, st, path = line:match("^%x+: %x+ %x+ (%x+) (%x+) (%x+) +%d+ (.*)$")
      if path == sock and flags == "00010000" and kind == "0001" and st == "01" then
        f:close()
        return true
      end
    end
    f:close()
    return false
  end

  local seq = 0
  -- Runs the Lua chunk `code` (`...` = `args`) on every server of `socks` at
  -- once and waits up to `ms` in all for them. Returns { [sock] = value } of
  -- those that answered, { [sock] = error } of those whose code failed, and
  -- the state of each, as _dev_state in dev.zsh: "alive" (answered), "busy"
  -- (took the connection, no answer in time), "unreachable" (no connection,
  -- while something may still listen there: never removed, and :connect to
  -- it would end this nvim), "dead" (nothing there, not a
  -- socket, or the connection refused and nobody listening: a stale socket), "foreign" (another
  -- user's: never connected to, its reply would reach this nvim's API).
  function S.call(socks, code, args, ms)
    local deadline = uv.hrtime() + (ms or 200) * 1e6
    local chans, tokens, state = {}, {}, {}
    for _, sock in ipairs(socks) do
      local st = uv.fs_stat(sock)
      if not st then
        state[sock] = "dead"
      elseif st.uid ~= uv.getuid() then
        state[sock] = "foreign"
      elseif st.type ~= "socket" then
        state[sock] = "dead"
      else
        local ok, ch = pcall(fn.sockconnect, "pipe", sock, { rpc = true })
        if ok and ch > 0 then
          seq = seq + 1
          local token = ("sessions-%d-%d"):format(uv.os_getpid(), seq)
          chans[sock], tokens[sock], state[sock] = ch, token, "busy"
          local d = vim.empty_dict()
          vim.rpcnotify(ch, "nvim_set_client_info", token, d, "msgpack-rpc", d, d)
          vim.rpcnotify(ch, "nvim_exec_lua", REMOTE, { token, code, args or {} })
        else
          -- libuv's words for a refused connection. A server whose backlog is
          -- full (busy, probed often) refuses too: it still listens. Any other
          -- failure is no proof that nothing runs there.
          local refused = tostring(ch):find("connection refused", 1, true)
          state[sock] = refused and not listening(sock) and "dead" or "unreachable"
        end
      end
    end
    vim.wait(math.max(0, (deadline - uv.hrtime()) / 1e6), function()
      for _, token in pairs(tokens) do
        if not S.replies[token] then return false end
      end
      return true
    end, 2)
    local out, errs = {}, {}
    for sock, token in pairs(tokens) do
      local r = S.replies[token]
      S.replies[token] = nil
      if r then state[sock] = "alive" end
      if r and r.ok then out[sock] = r.value elseif r then errs[sock] = r.value end
      pcall(fn.chanclose, chans[sock])
    end
    return out, errs, state
  end
  -- The probe: the state of `sock` after up to `ms`.
  function S.state(sock, ms) return select(3, S.call({ sock }, "return 1", nil, ms))[sock] end

  -- What a session shows, read off its multiplexer: the directories of its
  -- spaces, how many of its agents are in each status (Mux.status) and the
  -- config it runs. Older servers may lack any of it.
  local INFO = [[
    local r, seen = { dirs = {}, agents = 0, blocked = 0, working = 0, done = 0 }, {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
      local dir = vim.t[tab].mux_dir
      if dir and not seen[dir] then seen[dir], r.dirs[#r.dirs + 1] = true, dir end
    end
    for buf in pairs(Mux and Mux.st or {}) do
      local ok, status = pcall(Mux.status, buf)
      r.agents = r.agents + 1
      if ok and (status == "blocked" or status == "working" or status == "done") then r[status] = r[status] + 1 end
    end
    r.init = Mux and Mux.init
    return r
  ]]

  local function count(v) return type(v) == "number" and v >= 0 and v == math.floor(v) and v or nil end
  -- What is taken from a reply before hashing or resolving it: its first
  -- MAX_DIRS directories, none longer than PATH_MAX.
  local MAX_DIRS, PATH_MAX = 64, 4096
  -- The id of the session at `sock`: `legacy` for nvim-mux.sock.
  local function id_of(sock)
    local file = vim.fs.basename(sock)
    return file == "nvim-mux.sock" and "legacy" or file:match("^nvim%-mux%-(.+)%.sock$")
  end
  -- The row of the server at `sock` in `state`, from its INFO reply `r`;
  -- nil when it is not a session to show. The reply comes from another
  -- process: a field of the wrong type drops the row.
  local function row(sock, state, r)
    local id = id_of(sock)
    local s = { sock = sock, id = id, name = id:match("^n%.(.+)$") or id }
    if state == "busy" or state == "unreachable" then
      s[state] = true
      return s
    end
    if state ~= "alive" or type(r) ~= "table" or type(r.dirs) ~= "table" then return end
    for _, k in ipairs({ "agents", "blocked", "working", "done" }) do
      s[k] = count(r[k])
      if not s[k] then return end
    end
    local dirs = {}
    for i = 1, MAX_DIRS do
      local dir = r.dirs[i]
      if type(dir) == "string" and #dir <= PATH_MAX then dirs[#dirs + 1] = dir end
    end
    for _, dir in ipairs(dirs) do
      if S.id(dir) == id then
        s.dir = S.root(dir)
        s.name = vim.fs.basename(s.dir)
        break
      end
    end
    s.dir = s.dir or dirs[1]
    s.stale = r.init ~= S.init()
    return s
  end

  -- The sessions, by name: { sock, id, dir, name, agents, blocked, working,
  -- done, stale, busy, current }. `name` is the project's (the basename of
  -- its root), the one given with `dev -n`, or `legacy` for the server of
  -- the fixed name `dev` used before (nvim-mux.sock). A busy or unreachable
  -- session has only sock, id, name and that flag. All of them take at most
  -- S.list_ms in all.
  S.list_ms = 200
  function S.list()
    local dir = S.dir()
    if not dir then return {} end
    local socks, here = {}, vim.v.servername
    pcall(function()
      for file, kind in vim.fs.dir(dir) do
        if kind == "socket" and (file == "nvim-mux.sock" or file:match("^nvim%-mux%-.+%.sock$")) then
          socks[#socks + 1] = dir .. "/" .. file
        end
      end
    end)
    local info, _, state = S.call(vim.tbl_filter(function(s) return s ~= here end, socks), INFO, nil, S.list_ms)
    -- This server is not called: it would have to answer while it waits.
    if vim.g.mux and vim.tbl_contains(socks, here) then info[here], state[here] = loadstring(INFO)(), "alive" end
    local list = {}
    for _, sock in ipairs(socks) do
      local ok, s = pcall(row, sock, state[sock], info[sock])
      if ok and s then
        s.current = sock == here
        list[#list + 1] = s
      end
    end
    table.sort(list, function(a, b) return a.name < b.name or a.name == b.name and a.sock < b.sock end)
    return list
  end

  -- `nixos-config  2 agents · 1 blocked`, the name padded to `w` cells.
  -- Names come from directories: control bytes would reach the start
  -- screen's terminal as escape sequences.
  function S.text(s, w)
    local name = Style.clean(s.name)
    name = name .. string.rep(" ", (w or 0) - fn.strdisplaywidth(name)) .. "  "
    local down = s.busy and "busy" or s.unreachable and "unreachable"
    -- With its id where the name is not it: its pid file and log are named by it.
    if down then return name .. down .. (s.id ~= s.name and " · " .. s.id or "") end
    local n = s.agents
    local parts = { n == 1 and "1 agent" or n .. " agents" }
    -- The status words of the agents panel (lua/mux.lua).
    if s.blocked > 0 then parts[#parts + 1] = s.blocked .. " blocked" end
    if s.working > 0 then parts[#parts + 1] = s.working .. " working" end
    if s.done > 0 then parts[#parts + 1] = s.done .. " done" end
    if not parts[2] then parts[2] = "idle" end
    if s.stale then parts[#parts + 1] = "old config" end
    return name .. table.concat(parts, " · ")
  end

  -- The pid of the server at `sock` as its start recorded it in `pidf`, only
  -- while that process is still the one started for `sock` (as _dev_pid):
  -- never a pid reused since.
  local function pid_of(sock, pidf)
    local f = io.open(pidf)
    local pid = f and tonumber(f:read("*l") or "")
    if f then f:close() end
    local c = pid and io.open("/proc/" .. pid .. "/cmdline")
    local cmd = c and c:read("*a"):gsub("%z", " ")
    if c then c:close() end
    return cmd and cmd:find(" --listen " .. sock .. " ", 1, true) and pid or nil
  end
  -- The way back from a server that stays busy or unreachable, never removed
  -- or replaced here, as _dev_stuck: how to attach anyway or stop it.
  local function stuck(sock)
    local log = S.log(id_of(sock))
    local pidf = (log:gsub("%.log$", ".pid"))
    return ("\nIf it stays that way, attach anyway: nvim --server %s --remote-ui\nor stop it and its agents: kill %s   (pid file %s, log %s)")
      :format(sock, pid_of(sock, pidf) or "<pid>", pidf, log)
  end

  -- A server that outlived a rebuild runs the config it started with
  -- (`init`, its Mux.init): as `dev` does, use it only if the user says so.
  local function config_ok(sock, init)
    if init == S.init() then return true end
    return fn.confirm(sock .. " was started before the last rebuild and has the old config.\n"
      .. ":qa! inside it loads the new one, and stops its agents. Attach to it anyway?", "&Attach\n&Cancel", 2, "Warning") == 1
  end

  -- Moves this terminal to the session at `sock`. A failed :connect ends this
  -- nvim with no message, so only to a server that takes the connection (a
  -- busy one answers later), never to an unreachable one. :connect! also stops the server left behind, the
  -- one of a plain nvim; a dev server keeps running with its agents (plain
  -- :connect). `checked`: its config was already accepted.
  function S.attach(sock, checked)
    local warn = vim.log.levels.WARN
    if sock == vim.v.servername then return vim.notify("sessions: already in " .. sock) end
    if not vim.g.mux then
      for _, b in ipairs(api.nvim_list_bufs()) do
        if vim.bo[b].buftype == "" and vim.bo[b].modified then
          return vim.notify("sessions: unsaved changes in buffer " .. b, warn)
        end
      end
    end
    local out, _, state = S.call({ sock }, "return Mux and Mux.init", nil, 1000)
    if state[sock] == "foreign" then return vim.notify("sessions: " .. sock .. " belongs to another user, not touched", warn) end
    if state[sock] == "dead" then return vim.notify("sessions: " .. sock .. " does not answer", warn) end
    if state[sock] == "unreachable" then return vim.notify("sessions: " .. sock .. " is not accepting connections, try again" .. stuck(sock), warn) end
    if state[sock] == "alive" and not checked and not config_ok(sock, out[sock]) then return end
    vim.cmd((vim.g.mux and "connect " or "connect! ") .. fn.fnameescape(sock))
  end

  -- One start at a time per socket, shared with `dev` (flock(1) on the same
  -- file, see _dev_start): flock(2) through LuaJIT's FFI, polled so a long
  -- wait does not freeze this UI. Returns the unlock function, nil on timeout
  -- (`ms`, 10 s by default).
  local function lock(sock, ms)
    local ffi = require("ffi")
    pcall(ffi.cdef, "int flock(int fd, int operation);")
    local fd = uv.fs_open((sock:gsub("%.sock$", ".lock")), "a", 384)
    if not fd then return end
    local LOCK_EX, LOCK_NB = 2, 4
    local function take() return ffi.C.flock(fd, LOCK_EX + LOCK_NB) == 0 end
    if take() or vim.wait(ms or 10000, take, 20) then
      return function() uv.fs_close(fd) end
    end
    uv.fs_close(fd)
  end
  -- Whether no start of `sock` holds its lock now, as `flock -n` in
  -- _dev_start: taken and let go at once, never created.
  local function free(sock)
    if not uv.fs_stat((sock:gsub("%.sock$", ".lock"))) then return true end
    local unlock = lock(sock, 0)
    if unlock then unlock() end
    return unlock ~= nil
  end

  -- Under the lock: a live server at `sock`, started if nothing is there.
  -- Returns nil, or what went wrong.
  local function start(sock, id)
    local state = S.state(sock, 1000)
    if state == "alive" then return end
    if state == "foreign" then return sock .. " belongs to another user, not touched" end
    if state == "busy" then return "server busy, try again (" .. sock .. ")" .. stuck(sock) end
    if state == "unreachable" then return "server not accepting connections, try again (" .. sock .. ")" .. stuck(sock) end
    os.remove(sock)
    local log = S.log(id)
    local logs, pidf = vim.fs.dirname(log), (log:gsub("%.log$", ".pid"))
    -- Logs name directories and carry what agents print: this user's only,
    -- an existing directory too.
    fn.mkdir(logs, "p", 448)
    uv.fs_chmod(logs, 448)
    -- The logs and pids of sessions no longer running go once older than 7
    -- days, as in _dev_start: a crash's log is its only record. Never while
    -- their socket listens or a start of theirs holds its lock (it has just
    -- written them).
    pcall(function()
      for file in vim.fs.dir(logs) do
        local other = file:match("^(.+)%.log$") or file:match("^(.+)%.pid$")
        local st = other and uv.fs_stat(logs .. "/" .. file)
        other = other and vim.fs.dirname(sock) .. "/nvim-mux-" .. other .. ".sock"
        if st and os.time() - st.mtime.sec > 7 * 86400 and not listening(other) and free(other) then
          os.remove(logs .. "/" .. file)
        end
      end
    end)
    os.remove(log)
    os.remove(pidf)
    local out = uv.fs_open(log, "w", 384)
    -- Its own session, output to the log: it outlives this nvim.
    local handle, pid, exited
    handle, pid = uv.spawn("nvim", {
      args = { "--headless", "--listen", sock, "--cmd", "let g:mux = 1" },
      detached = true,
      stdio = { nil, out, out },
    }, function()
      exited = true
      handle:close()
    end)
    if out then uv.fs_close(out) end
    if not handle then return "could not start nvim: " .. tostring(pid) end
    handle:unref()
    -- Its pid where _dev_start keeps it: the way to stop it (stuck()).
    fn.writefile({ tostring(pid) }, pidf)
    -- Up to 15 s while it runs (a first start after a rebuild is slow), not
    -- a moment longer once it has exited. A starting server takes a moment
    -- to answer: a shorter probe would mostly read it as busy.
    local deadline = uv.hrtime() + 15e9
    while S.state(sock, 100) ~= "alive" do
      if exited then return "server did not start, see " .. log end
      if uv.hrtime() > deadline then
        if not exited then uv.kill(pid, "sigkill") end
        return "server did not start, see " .. log
      end
      vim.wait(20)
    end
  end

  -- What `dev` does from `dir`: the server of its project, started if
  -- missing, with the space of `dir` open, attached.
  function S.new(dir)
    local warn = vim.log.levels.WARN
    local rt, why = S.dir()
    if not rt then return vim.notify("sessions: " .. why, warn) end
    local id = S.id(dir)
    local sock = S.sock(id)
    if #sock > 107 then return vim.notify("sessions: socket path too long: " .. sock, warn) end
    local unlock = lock(sock)
    if not unlock then return vim.notify("sessions: another start of " .. sock .. " is under way, try again", warn) end
    local ok, err = pcall(start, sock, id)
    unlock()
    if not ok or err then return vim.notify("sessions: " .. tostring(err), warn) end
    local out, errs, state = S.call({ sock }, "return Mux and Mux.init", nil, 2000)
    if state[sock] ~= "alive" then return vim.notify("sessions: server not answering: " .. sock, warn) end
    if not config_ok(sock, out[sock]) then return end
    out, errs = S.call({ sock }, "return Mux.open(...)", { dir, "" }, 2000)
    if out[sock] ~= 1 then return vim.notify("sessions: no space for " .. dir .. " in " .. sock .. ": " .. tostring(errs[sock]), warn) end
    S.attach(sock, true)
  end

  -- The list inside a session, to switch to another one.
  function S.pick()
    local list = S.list()
    local w = 0
    for _, s in ipairs(list) do w = math.max(w, fn.strdisplaywidth(Style.clean(s.name))) end
    vim.ui.select(list, {
      prompt = "sessions",
      format_item = function(s) return (s.current and "● " or "  ") .. S.text(s, w) end,
    }, function(s)
      if s then S.attach(s.sock) end
    end)
  end
end
