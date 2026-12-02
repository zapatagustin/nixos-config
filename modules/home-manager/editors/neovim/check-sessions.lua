-- Headless check of the dev session list (lua/sessions.lua) and of its block on
-- the start screen (lua/pokemon.lua). Run from anywhere:
--   nvim --headless -u NONE -l modules/home-manager/editors/neovim/check-sessions.lua [LUA_DIR DEV_ZSH]
-- Starts real headless servers of this same nvim (-u NONE, with lua/mux.lua) in
-- a private runtime dir with a short path (a socket path over 107 characters
-- fails silently); never claude or omp. :connect is not run: vim.cmd is
-- replaced while attaching, and what it was given is asserted.
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local api, fn, uv = vim.api, vim.fn, vim.uv
-- Absolute: the check changes directory.
local lua = (fn.fnamemodify(arg[1] or here .. "/lua", ":p"):gsub("/$", ""))
local devzsh = fn.fnamemodify(arg[2] or here .. "/../../shells/zsh/dev.zsh", ":p")
local function ok(name) io.stdout:write("ok " .. name .. "\n") end
local function wait(what, cond, ms)
  assert(vim.wait(ms or 5000, cond, 20), "timed out: " .. what)
end

local tmp = assert(uv.fs_realpath(assert(uv.fs_mkdtemp((vim.env.TMPDIR or "/tmp") .. "/s-XXXXXX"))))
vim.env.XDG_RUNTIME_DIR = tmp .. "/run"
vim.env.GIT_CONFIG_GLOBAL, vim.env.GIT_CONFIG_SYSTEM = "/dev/null", "/dev/null"
-- The config every server here loads (Mux.init), the one `dev` and the
-- session list compare it with, and where server logs go.
vim.env.XDG_CONFIG_HOME, vim.env.XDG_STATE_HOME = tmp .. "/cfg", tmp .. "/state"
fn.mkdir(tmp .. "/run", "p", 448)
fn.mkdir(tmp .. "/bin", "p")
fn.mkdir(tmp .. "/cfg/nvim", "p")
fn.writefile({}, tmp .. "/cfg/nvim/init.lua")
local sh = fn.exepath("sh")
-- `nvim` for the servers, Sessions.new's and dev's among them: this nvim with
-- no user config and the multiplexer (with the palette it takes its colours
-- from) loaded after `--cmd 'let g:mux = 1'`. FAIL_START: a server that dies at
-- once; HANG_START: one that never answers (its pid in hang.pid); SLOW_START:
-- one that listens after 5.5 s.
fn.writefile({
  "#!" .. sh,
  '[ -n "$FAIL_START" ] && { echo boom >&2; exit 1; }',
  '[ -n "$SLOW_START" ] && sleep 5.5',
  ('[ -n "$HANG_START" ] && { echo $$ > %s/hang.pid; exec sleep 30; }'):format(tmp),
  ("exec '%s' -u NONE \"$@\" --cmd 'luafile %s/style.lua' --cmd 'luafile %s/mux.lua'"):format(vim.v.progpath, lua, lua),
}, tmp .. "/bin/nvim")
fn.writefile({ "#!" .. sh, "echo sprite" }, tmp .. "/bin/krabby")
fn.setfperm(tmp .. "/bin/nvim", "rwxr-xr-x")
fn.setfperm(tmp .. "/bin/krabby", "rwxr-xr-x")
vim.env.PATH = tmp .. "/bin:" .. vim.env.PATH

dofile(lua .. "/style.lua")
dofile(lua .. "/sessions.lua")
local S = Sessions

-- A function of dev.zsh run in zsh: { code, stdout without its last newline, stderr }.
local function zsh(script, ...)
  local r = vim.system({ "zsh", "-f", "-c", 'source "$1" && shift && ' .. script, "_", devzsh, ... }, { text = true }):wait()
  return r.code, (r.stdout:gsub("\n$", "")), r.stderr
end
local function git(...)
  local r = vim.system({ "git", "-c", "user.name=c", "-c", "user.email=c@c", "-c", "protocol.file.allow=always", ... }, { text = true }):wait()
  assert(r.code == 0, "git " .. table.concat({ ... }, " ") .. ": " .. r.stderr)
  return (r.stdout:gsub("\n$", ""))
end

-- Same socket as the shell for the same directory: a git root, a subdirectory
-- of it, a symlink into it, plain directories with a space and a quote, a
-- worktree, a submodule, a repository nested in another, the inside of .git.
local A, B, C = tmp .. "/proj a", tmp .. "/it's plain", tmp .. "/new"
for _, d in ipairs({ A .. "/sub", B, C, tmp .. "/lib" }) do fn.mkdir(d, "p") end
git("init", "-q", A)
git("-C", A, "commit", "-q", "--allow-empty", "-m", "start")
git("init", "-q", tmp .. "/lib")
git("-C", tmp .. "/lib", "commit", "-q", "--allow-empty", "-m", "start")
git("-C", A, "worktree", "add", "-q", tmp .. "/wt")
git("-C", A, "submodule", "add", "-q", tmp .. "/lib", "mod")
git("init", "-q", A .. "/sub/inner")
fn.mkdir(tmp .. "/wt/deep", "p")
fn.mkdir(A .. "/mod/deep", "p")
assert(uv.fs_symlink(A .. "/sub", tmp .. "/link"), "symlink failed")
local paths = { A, A .. "/sub", tmp .. "/link", B, C, tmp .. "/wt/deep", A .. "/mod/deep", A .. "/sub/inner", A .. "/.git/refs" }
for _, p in ipairs(paths) do
  local code, zid = zsh('cd "$1" && _dev_project_id', p)
  assert(code == 0 and zid == S.id(p), "id of " .. p .. ": shell " .. zid .. ", lua " .. S.id(p))
  local _, zsock = zsh('_dev_sock "$1"', zid)
  assert(zsock == S.sock(zid), "socket of " .. p .. ": shell " .. zsock .. ", lua " .. S.sock(zid))
end
assert(S.id(A .. "/sub") == S.id(A) and S.id(tmp .. "/link") == S.id(A) and S.id(B) ~= S.id(A), "project ids do not follow the git root")
-- Where git answers, the project root is the root git names.
for _, p in ipairs({ tmp .. "/wt/deep", A .. "/mod/deep", A .. "/sub/inner" }) do
  local top = git("-C", p, "rev-parse", "--show-toplevel")
  assert(S.root(p) == top, "root of " .. p .. ": " .. S.root(p) .. ", git " .. top)
end
-- The log of a server, with and without XDG_STATE_HOME.
for _, state in ipairs({ tmp .. "/state", "" }) do
  vim.env.XDG_STATE_HOME = state
  local _, zlog = zsh('_dev_log "$1"', "abc")
  assert(zlog == S.log("abc"), "log: shell " .. zlog .. ", lua " .. S.log("abc"))
end
vim.env.XDG_STATE_HOME = tmp .. "/state"
-- No runtime dir of this user, or one others may write to: both refuse,
-- none falls back to /tmp.
local rt = vim.env.XDG_RUNTIME_DIR
fn.mkdir(tmp .. "/loose-g", "p")
fn.mkdir(tmp .. "/loose-o", "p")
fn.setfperm(tmp .. "/loose-g", "rwxrwx---")
fn.setfperm(tmp .. "/loose-o", "rwx---rwx")
for _, bad in ipairs({ "", tmp .. "/nodir", fn.fnamemodify(vim.v.progpath, ":h"), tmp .. "/loose-g", tmp .. "/loose-o", false }) do
  vim.env.XDG_RUNTIME_DIR = bad or nil
  local code, out = zsh("_dev_sock abc")
  assert(code ~= 0 and out == "" and S.sock("abc") == nil and S.dir() == nil, "runtime dir " .. tostring(bad) .. ": shell " .. out .. ", lua " .. tostring(S.sock("abc")))
end
vim.env.XDG_RUNTIME_DIR = rt
ok("lua-and-shell-name-the-same-socket")

local jobs = {}
-- S.call waits itself: polled here, not from inside vim.wait.
local function poll(what, cond)
  for _ = 1, 100 do
    if cond() then return end
    vim.wait(50)
  end
  error("timed out: " .. what)
end
local function server(sock, mux)
  local args = mux and { "nvim", "--headless", "--listen", sock, "--cmd", "let g:mux = 1" }
    or { vim.v.progpath, "-u", "NONE", "--headless", "--listen", sock }
  jobs[#jobs + 1] = fn.jobstart(args)
  poll("server " .. sock, function() return S.state(sock, 100) == "alive" end)
  return jobs[#jobs]
end
-- Project A (opened from its subdirectory, as `dev` there does) with two
-- agents, one blocked; `dev -n foo` from B with none.
local sA, sN = S.sock(S.id(A .. "/sub")), S.sock("n.foo")
server(sA, true)
server(sN, true)
local out, errs = S.call({ sA }, [[
  Mux.open(...)
  local b = Mux.agent("probe", { "sleep", "1000" })
  Mux.agent("probe", { "sleep", "1000" })
  return Mux.signal(b, "blocked")
]], { A .. "/sub" }, 2000)
assert(out[sA] == 1, "agents did not start: " .. vim.inspect(errs))
out, errs = S.call({ sN }, "return Mux.open(...)", { B }, 2000)
assert(out[sN] == 1, "no space in the named server: " .. vim.inspect(errs))
-- Not listed: a stale socket (its server killed) and a plain nvim.
local dead = S.sock("dead")
uv.kill(fn.jobpid(server(dead, true)), "sigkill")
poll("the killed server's socket to go stale", function() return S.state(dead, 100) == "dead" end)
assert(uv.fs_stat(dead), "the stale socket file is gone: nothing tested")
server(tmp .. "/run/nvim.4242.0", false)

local list = S.list()
assert(#list == 2, "expected 2 sessions: " .. vim.inspect(list))
local foo, pa = list[1], list[2]
assert(foo.sock == sN and foo.name == "foo" and foo.id == "n.foo" and foo.dir == B and foo.agents == 0, "named session row: " .. vim.inspect(foo))
assert(pa.sock == sA and pa.name == "proj a" and pa.dir == A and pa.agents == 2 and pa.blocked == 1 and pa.working == 0, "project session row: " .. vim.inspect(pa))
assert(not foo.current and not pa.current, "a session is current in a plain nvim")
assert(S.text(pa, 6) == "proj a  2 agents · 1 blocked" and S.text(foo, 6) == "foo     0 agents · idle", "row text: " .. S.text(pa, 6) .. " | " .. S.text(foo, 6))
ok("live-mux-servers-listed-with-dirs-and-agents-stale-and-plain-skipped")

-- Listed from inside a session, that session is the current one.
out, errs = S.call({ sA }, "dofile(...) return vim.tbl_map(function(s) return s.current end, Sessions.list())", { lua .. "/sessions.lua" }, 3000)
assert(out[sA] and #out[sA] == 2 and out[sA][1] == false and out[sA][2] == true, "current session not marked: " .. vim.inspect(out) .. vim.inspect(errs))
ok("the-current-session-is-marked")

-- attach: probe first, :connect! from a plain nvim, :connect from a session.
local cmds, real_cmd = {}, vim.cmd
local function attach(sock)
  cmds = {}
  vim.cmd = function(c) cmds[#cmds + 1] = c end
  local okk, err = pcall(S.attach, sock)
  vim.cmd = real_cmd
  assert(okk, err)
  return cmds
end
local uis = #api.nvim_list_uis()
assert(#attach(dead) == 0 and #attach(tmp .. "/run/nvim-mux-none.sock") == 0 and #api.nvim_list_uis() == uis, "attach to a dead server connected")
assert(attach(sA)[1] == "connect! " .. fn.fnameescape(sA), "attach from a plain nvim: " .. vim.inspect(cmds))
vim.g.mux = 1
assert(attach(sN)[1] == "connect " .. fn.fnameescape(sN), "attach from a session: " .. vim.inspect(cmds))
vim.g.mux = nil
local edited = api.nvim_create_buf(true, false)
api.nvim_buf_set_lines(edited, 0, -1, false, { "unsaved" })
assert(#attach(sA) == 0, "attach from a plain nvim with unsaved changes would stop it")
api.nvim_buf_delete(edited, { force = true })
ok("attach-probes-and-picks-connect-bang-only-outside-a-session")

-- Given files, plain nvim shows no start screen and maps nothing.
local before = api.nvim_get_current_buf()
dofile(lua .. "/pokemon.lua")
vim.cmd("args " .. fn.fnameescape(tmp .. "/file.txt") .. " | buffer " .. before)
api.nvim_exec_autocmds("VimEnter", {})
assert(api.nvim_get_current_buf() == before and fn.maparg("1", "n") == "" and fn.maparg("<CR>", "n") == "", "a start screen with file arguments")
vim.cmd("%argdelete")
ok("no-start-screen-with-files")

-- Without: one row per session plus the new-session row, under the hints.
vim.cmd("cd " .. fn.fnameescape(C))
api.nvim_exec_autocmds("VimEnter", {})
local screen = api.nvim_get_current_buf()
assert(vim.bo[screen].buftype == "terminal", "no start screen")
local function row(text)
  for i, l in ipairs(api.nvim_buf_get_lines(screen, 0, -1, false)) do
    if l:find(text, 1, true) then return i end
  end
end
wait("the start screen's text", function() return row("new session here") ~= nil end)
local rows = vim.tbl_filter(function(l) return l:match("^%s*%d  ") end, api.nvim_buf_get_lines(screen, 0, -1, false))
assert(#rows == 3 and row("1  foo     0 agents · idle") and row("2  proj a  2 agents · 1 blocked") and row("3  new session here"), "start screen rows: " .. vim.inspect(rows))
assert(row("sessions") and row("close") < row("sessions") and row("sessions") < row("1  foo"), "the block is not under the hints")
for i = 1, 3 do assert(fn.maparg(tostring(i), "n", false, true).buffer == 1, "key " .. i .. " is not local to the start screen") end
assert(fn.maparg("4", "n") == "", "a key for a row that does not exist")
api.nvim_win_set_cursor(0, { row("2  proj a"), 0 })
local enter = fn.maparg("<CR>", "n", false, true).callback
cmds = {}
vim.cmd = function(c) cmds[#cmds + 1] = c end
local okk, err = pcall(enter)
api.nvim_win_set_cursor(0, { row("sessions"), 0 })
pcall(enter) -- not a row: nothing
vim.cmd = real_cmd
assert(okk and #cmds == 1 and cmds[1] == "connect! " .. fn.fnameescape(sA), "enter on a row: " .. tostring(err) .. vim.inspect(cmds))
ok("start-screen-lists-sessions-and-a-new-one")

-- In a narrow window a row is cut, not wrapped: <CR> still acts on its line.
vim.cmd("vsplit")
api.nvim_win_set_width(0, 14)
api.nvim_exec_autocmds("VimEnter", {})
screen = api.nvim_get_current_buf()
wait("the narrow start screen", function() return row("1  foo") ~= nil end)
for _, l in ipairs(api.nvim_buf_get_lines(screen, 0, -1, false)) do
  assert(fn.strdisplaywidth(l) <= 14, "a line wider than the window: " .. l)
end
assert(row("2  proj a  2 …") and row("3  new sessio…"), "narrow rows: " .. vim.inspect(api.nvim_buf_get_lines(screen, 0, -1, false)))
api.nvim_win_set_cursor(0, { row("2  proj a"), 0 })
cmds = {}
vim.cmd = function(c) cmds[#cmds + 1] = c end
okk, err = pcall(fn.maparg("<CR>", "n", false, true).callback)
vim.cmd = real_cmd
assert(okk and cmds[1] == "connect! " .. fn.fnameescape(sA), "enter on a cut row: " .. tostring(err) .. vim.inspect(cmds))
vim.cmd("only")
ok("start-screen-rows-are-cut-to-the-window")

-- The new-session row ends where `dev` from C would: its project's socket,
-- the space of C open, this terminal attached.
local sC = S.sock(S.id(C))
-- Its log directory already there and open to all: tightened.
local logs = tmp .. "/state/nvim-mux"
fn.mkdir(logs, "p")
fn.setfperm(logs, "rwxr-xr-x")
cmds = {}
vim.cmd = function(c) cmds[#cmds + 1] = c end
okk, err = pcall(fn.maparg("3", "n", false, true).callback)
vim.cmd = real_cmd
assert(okk, err)
out = S.call({ sC }, "return vim.t.mux_dir", nil, 1000)
assert(out[sC] == C and cmds[1] == "connect! " .. fn.fnameescape(sC), "new session: " .. vim.inspect(out) .. vim.inspect(cmds))
-- Its log and their directory are this user's only.
local function mode(p) local st = uv.fs_stat(p) return st and bit.band(st.mode, 511) end
assert(mode(logs) == 448 and mode(S.log(S.id(C))) == 384, ("new session: log directory %o, log %o"):format(mode(logs) or 0, mode(S.log(S.id(C))) or 0))
ok("new-session-row-starts-the-project-server-with-its-space")

-- Inside a session <leader>ml offers the same list.
vim.g.mux = 1
dofile(lua .. "/mux.lua")
local items
vim.ui.select = function(list, opts) items = vim.tbl_map(opts.format_item, list) end
fn.maparg("<leader>ml", "n", false, true).callback()
assert(items and #items == 3 and items[2] == "  new     0 agents · idle", "switcher items: " .. vim.inspect(items))
ok("leader-ml-lists-the-sessions")
vim.g.mux = nil

local notes = {}
vim.notify = function(m) notes[#notes + 1] = m end
-- The :connect commands `f` runs (mux.lua, loaded above, redraws on its own).
local function cmds_of(f, ...)
  cmds = {}
  vim.cmd = function(c) if c:match("^connect") then cmds[#cmds + 1] = c end end
  local okk, e = pcall(f, ...)
  vim.cmd = real_cmd
  assert(okk, e)
  return cmds
end
local function ino(p) local st = uv.fs_stat(p) return st and st.ino end
local function gone(pid) return vim.wait(3000, function() return not uv.kill(pid, 0) end, 50) end
local function has(list, text)
  for _, l in ipairs(list) do if l:find(text, 1, true) then return true end end
end

-- What is at a socket, decided the same way by both: a live server, one too
-- busy to answer (its loop blocked; a listener that never answers), a stale
-- socket (refused), nothing, a plain file, a file of another user.
local D = tmp .. "/busy"
fn.mkdir(D, "p")
local sD, sL = S.sock(S.id(D)), S.sock("n.lis")
-- Busy: its loop blocked for a minute. Two more, for the list's deadline.
local busy = {}
for _, sock in ipairs({ sD, S.sock("n.slow2"), S.sock("n.slow3") }) do
  busy[#busy + 1] = server(sock, sock == sD)
  vim.rpcnotify(fn.sockconnect("pipe", sock, { rpc = true }), "nvim_exec_lua", "vim.uv.sleep(60000)", {})
end
local lis = fn.jobstart({ "zsh", "-fc", 'zmodload zsh/net/socket zsh/zselect && zsocket -l -- "$1" && zselect -t 6000', "_", sL })
poll("the listener", function() return uv.fs_stat(sL) ~= nil end)
-- Its backlog full: a connection is refused although it listens.
for _ = 1, 4 do pcall(fn.sockconnect, "pipe", sL, { rpc = true }) end
assert(not pcall(fn.sockconnect, "pipe", sL, { rpc = true }), "the listener's backlog is not full")
fn.writefile({}, tmp .. "/run/nvim-mux-file.sock")
-- A listener bound where its line of /proc/net/unix ends like a listening
-- line of the stale `dead` socket: that one still does not listen.
local forged = tmp .. "/f 00010000 0001 01 1 " .. dead
fn.mkdir(vim.fs.dirname(forged), "p")
local forger = fn.jobstart({ "zsh", "-fc", 'zmodload zsh/net/socket zsh/zselect && zsocket -l -- "$1" && zselect -t 6000', "_", forged })
poll("the forger", function() return vim.tbl_contains(fn.readfile("/proc/net/unix"), function(l) return vim.endswith(l, " " .. forged) end, { predicate = true }) end)
local cases = {
  { sA, "alive" }, { sD, "busy" }, { sL, "unreachable" }, { dead, "dead" }, { tmp .. "/run/nvim-mux-none.sock", "dead" },
  { tmp .. "/run/nvim-mux-file.sock", "dead" }, { vim.v.progpath, "foreign" },
}
for _, c in ipairs(cases) do
  local _, zstate = zsh('_dev_state "$1"', c[1])
  local lstate = S.state(c[1], 500)
  assert(zstate == c[2] and lstate == c[2], c[1] .. ": expected " .. c[2] .. ", shell " .. zstate .. ", lua " .. lstate)
end
os.remove(tmp .. "/run/nvim-mux-file.sock")
fn.jobstop(forger)
ok("lua-and-shell-tell-alive-busy-unreachable-dead-and-foreign-apart")

-- Without /proc/net/unix nobody can tell a refused socket has no listener:
-- neither side calls it stale. The shell's own function, on a missing table.
local real_open = io.open
io.open = function(p, ...) if p == "/proc/net/unix" then return nil, "denied" end return real_open(p, ...) end
local closed = S.state(dead, 500)
io.open = real_open
local _, zclosed = zsh('p=/proc/net/unix; functions[_dev_listening]=${functions[_dev_listening]//$p//nonexistent}; [[ $functions[_dev_listening] == */nonexistent* ]] && _dev_state "$1"', dead)
assert(closed == "unreachable" and zclosed == "unreachable", "refused without /proc/net/unix: shell " .. zclosed .. ", lua " .. closed)
ok("without-proc-net-unix-a-refused-socket-is-not-stale")

-- The kernel pads the inode to 5 columns (`%5lu`): a listening socket with an
-- inode below 10000 is still listening, on both sides.
local padded = tmp .. "/unix-padded"
fn.writefile({ "0000000000000000: 00000002 00000000 00010000 0001 01   123 " .. dead }, padded)
io.open = function(p, ...) if p == "/proc/net/unix" then p = padded end return real_open(p, ...) end
local lpad = S.state(dead, 500)
io.open = real_open
local zrc = zsh('_dev_listening "$1" "$2"', dead, padded)
assert(lpad == "unreachable", "padded inode: lua called a listening socket " .. lpad)
assert(zrc == 0, "padded inode: shell called a listening socket not listening")
ok("padded-inode-line-still-reads-as-listening")

-- Busy is not dead: neither `dev` nor the new-session row removes a busy
-- server's socket or starts a second server on it. Both name the way back:
-- attach anyway or stop it, with its pid only while the pid file names that
-- server (not this nvim, which does not listen there).
local before_ino = ino(sD)
local pidD = (S.log(S.id(D)):gsub("%.log$", ".pid"))
local function way_back(text, pid)
  return text:find("attach anyway: nvim --server " .. sD .. " --remote-ui", 1, true)
    and text:find("kill " .. pid .. "   (pid file " .. pidD .. ", log " .. S.log(S.id(D)) .. ")", 1, true)
end
for _, pid in ipairs({ uv.os_getpid(), fn.jobpid(busy[1]) }) do
  fn.writefile({ tostring(pid) }, pidD)
  local shown = pid == uv.os_getpid() and "<pid>" or tostring(pid)
  local code, _, zerr = zsh('cd "$1" && dev', D)
  assert(code ~= 0 and zerr:find("server busy, try again", 1, true) and way_back(zerr, shown), "dev on a busy server: " .. code .. " " .. zerr)
  notes = {}
  assert(#cmds_of(S.new, D) == 0 and has(notes, "server busy, try again") and way_back(notes[1], shown), "new session on a busy server: " .. vim.inspect(notes))
end
assert(ino(sD) == before_ino and uv.kill(fn.jobpid(busy[1]), 0), "the busy server's socket was replaced")
ok("a-busy-server-is-never-replaced")

-- Another user's file is never connected to or attached.
notes = {}
assert(#cmds_of(S.attach, vim.v.progpath) == 0 and has(notes, "another user"), "attach to another user's file: " .. vim.inspect(notes))
ok("another-users-socket-is-not-touched")

-- The list: a busy server as a row marked busy (attachable), the legacy
-- server as `legacy`, a server with an old config marked, and servers whose
-- reply is malformed left out, all within one deadline.
local sG = tmp .. "/run/nvim-mux.sock"
server(sG, true)
local bad = {}
-- n.many: 100 directories, one longer than PATH_MAX; only the first 64,
-- none of that length, are resolved.
local many = '(function() local d = {} for i = 1, 100 do d[i] = "/d" .. i end d[2] = "/" .. string.rep("a", 5000) return { dirs = d, agents = 0, blocked = 0, working = 0, done = 0 } end)()'
for i, reply in ipairs({ '{ dirs = "x" }', "7", '{ dirs = { 1, {} }, agents = "2", blocked = 0, working = 0, done = 0 }', many }) do
  bad[i] = S.sock(i == 4 and "n.many" or "n.bad" .. i)
  server(bad[i], true)
  out = S.call({ bad[i] }, ([[
    local real = loadstring
    _G.loadstring = function(c) if c:find("mux_dir", 1, true) then return function() return %s end end return real(c) end
    return 1
  ]]):format(reply))
  assert(out[bad[i]] == 1, "bad server " .. i)
end
out = S.call({ sN }, "Mux.init = '/old/init.lua' return 1")
assert(out[sN] == 1, "old config not set")
-- One deadline for all: three busy servers cost one wait, not three.
local real_id, resolved = S.id, {}
S.id = function(d) resolved[#resolved + 1] = d return real_id(d) end
S.list_ms = 1000
local t0 = uv.hrtime()
list = S.list()
local elapsed = (uv.hrtime() - t0) / 1e6
S.list_ms, S.id = 200, real_id
local texts = vim.tbl_map(function(s) return S.text(s, 0) end, list)
assert(elapsed < 2000, "the list took " .. elapsed .. " ms with three busy servers and a deadline of 1000")
-- With the id where the name is not it.
assert(vim.tbl_contains(texts, S.id(D) .. "  busy") and vim.tbl_contains(texts, "lis  unreachable · n.lis"), "busy and unreachable rows: " .. vim.inspect(texts))
for _, d in ipairs(resolved) do
  assert(#d <= 4096 and not (d:match("^/d(%d+)$") and tonumber(d:match("^/d(%d+)$")) > 64), "a directory past the reply's limits was resolved: " .. d:sub(1, 40))
end
assert(vim.tbl_contains(resolved, "/d64") and has(texts, "many  0 agents · idle"), "the reply within its limits was not taken: " .. vim.inspect(texts))
assert(has(texts, "legacy  0 agents · idle") and not has(texts, "legacy  0 agents · idle · old"), "legacy row: " .. vim.inspect(texts))
assert(has(texts, "foo  0 agents · idle · old config") and has(texts, "proj a  2 agents · 1 blocked") and not has(texts, "blocked · old"), "old config rows: " .. vim.inspect(texts))
for _, s in ipairs(list) do assert(not s.name:match("^bad%d$"), "a malformed reply listed: " .. vim.inspect(texts)) end
assert(cmds_of(S.attach, sD)[1] == "connect! " .. fn.fnameescape(sD), "attach to a busy server: " .. vim.inspect(cmds))
-- A server that refuses the connection is listed but never attached: a
-- failed :connect would end this nvim.
notes = {}
assert(#cmds_of(S.attach, sL) == 0 and has(notes, "not accepting connections") and has(notes, "attach anyway: nvim --server " .. sL .. " --remote-ui")
  and has(notes, "kill <pid>   (pid file " .. S.log("n.lis"):gsub("%.log$", ".pid") .. ", log " .. S.log("n.lis") .. ")"), "attach to an unreachable server: " .. vim.inspect(cmds) .. vim.inspect(notes))
assert(cmds_of(S.attach, sG)[1] == "connect! " .. fn.fnameescape(sG), "attach to the legacy server: " .. vim.inspect(cmds))
local asked, answer = 0, 2
local real_confirm = fn.confirm
fn.confirm = function() asked = asked + 1 return answer end
assert(#cmds_of(S.attach, sN) == 0 and asked == 1, "old config, cancel: " .. vim.inspect(cmds))
answer = 1
assert(cmds_of(S.attach, sN)[1] == "connect! " .. fn.fnameescape(sN) and asked == 2, "old config, attach: " .. vim.inspect(cmds))
assert(cmds_of(S.attach, sA)[1] and asked == 2, "asked about a server with the current config")
fn.confirm = real_confirm
ok("busy-unreachable-legacy-and-old-config-rows-malformed-replies-dropped")

-- The start screen is built with all of that around, and without the sprite
-- when krabby is missing or fails.
for _, krabby in ipairs({ { "#!" .. sh, "exit 1" }, false }) do
  if krabby then fn.writefile(krabby, tmp .. "/bin/krabby") else os.remove(tmp .. "/bin/krabby") end
  vim.cmd("enew")
  local blank, path = api.nvim_get_current_buf(), vim.env.PATH
  -- Missing: nowhere on PATH, the system's krabby included.
  if not krabby then vim.env.PATH = tmp .. "/bin" end
  api.nvim_exec_autocmds("VimEnter", {})
  vim.env.PATH = path
  screen = api.nvim_get_current_buf()
  assert(screen ~= blank and vim.bo[screen].buftype == "terminal", "no start screen, krabby " .. (krabby and "failing" or "missing"))
  wait("the start screen without a sprite", function() return row("new session here") ~= nil end)
  assert(row("busy") and row("legacy") and not row("sprite"), "start screen: " .. vim.inspect(api.nvim_buf_get_lines(screen, 0, -1, false)))
end
ok("start-screen-without-sprite-or-with-a-malformed-session")

-- One start at a time per socket, the same lock as dev's: held elsewhere,
-- the new-session row waits for it.
local E = tmp .. "/locked"
fn.mkdir(E, "p")
local sE = S.sock(S.id(E))
local lockfile = (sE:gsub("%.sock$", ".lock"))
-- The holder marks its end while it still holds the lock.
local holder = fn.jobstart({ "flock", lockfile, "sh", "-c", 'sleep 1; : > "$0"', tmp .. "/released" })
poll("the lock to be held", function() return vim.system({ "flock", "-n", lockfile, "true" }):wait().code ~= 0 end)
assert(fn.filereadable(tmp .. "/released") == 0, "the lock was released before the new session tried it")
assert(cmds_of(S.new, E)[1] == "connect! " .. fn.fnameescape(sE), "new session after the lock: " .. vim.inspect(notes))
assert(fn.filereadable(tmp .. "/released") == 1, "the new session did not wait for the lock")
fn.jobwait({ holder }, 3000)
ok("a-start-waits-for-the-lock-dev-uses")

-- A server that does not start: said so with its log, its process stopped.
local F = tmp .. "/fails"
fn.mkdir(F, "p")
vim.env.FAIL_START = "1"
notes = {}
t0 = uv.hrtime()
assert(#cmds_of(S.new, F) == 0 and has(notes, "server did not start, see " .. S.log(S.id(F))), "failed start: " .. vim.inspect(notes))
-- Said as soon as the server has exited, not at the end of the wait.
assert((uv.hrtime() - t0) / 1e6 < 3000, "a server that died at once was waited for")
assert(fn.readfile(S.log(S.id(F)))[1] == "boom", "the failed server's output is not in its log")
vim.env.FAIL_START, vim.env.HANG_START = nil, "1"
notes = {}
assert(#cmds_of(S.new, F) == 0 and has(notes, "server did not start"), "hung start: " .. vim.inspect(notes))
vim.env.HANG_START = nil
assert(gone(tonumber(fn.readfile(tmp .. "/hang.pid")[1])), "the server that did not start is still running")
-- One that is slow to start (a first start after a rebuild) is waited for.
local H = tmp .. "/slow"
fn.mkdir(H, "p")
vim.env.SLOW_START = "1"
notes = {}
-- Probed for long enough to answer while it starts.
local real_state, probes = S.state, {}
S.state = function(sock, ms) probes[#probes + 1] = ms return real_state(sock, ms) end
local slow_cmds = cmds_of(S.new, H)
S.state = real_state
assert(slow_cmds[1] == "connect! " .. fn.fnameescape(S.sock(S.id(H))), "slow start: " .. vim.inspect(notes))
assert(#probes > 1 and math.min(unpack(probes)) >= 100, "a starting server probed for less than 100 ms: " .. math.min(unpack(probes)))
vim.env.SLOW_START = nil
ok("a-failed-start-names-its-log-and-leaves-nothing-running")

-- `dev` itself against a real server: the config it compares is the one the
-- server reports, and a failing Mux.open fails the command.
local G = tmp .. "/real"
fn.mkdir(G, "p")
local function dev_in(dir, input)
  local r = vim.system({ "zsh", "-f", "-c", 'source "$1" && nvim() { if [[ $3 == --remote-ui ]]; then print -r -- "UI $2"; else command nvim "$@"; fi } && cd "$2" && dev',
    "_", devzsh, dir }, { text = true, stdin = input or "" }):wait()
  return r.code, r.stdout, r.stderr
end
local sR = S.sock(S.id(G))
-- The shell tightens a log directory open to all, as this user's only.
fn.setfperm(logs, "rwxr-xr-x")
local rc, sout, serr = dev_in(G)
assert(rc == 0 and sout == "UI " .. sR .. "\n" and not serr:find("old config", 1, true), "dev in a new project: " .. rc .. " " .. sout .. serr)
assert(mode(logs) == 448 and mode(S.log(S.id(G))) == 384, ("dev: log directory %o, log %o"):format(mode(logs) or 0, mode(S.log(S.id(G))) or 0))
out = S.call({ sR }, "return vim.t.mux_dir", nil, 1000)
assert(out[sR] == G, "dev opened no space: " .. vim.inspect(out))
S.call({ sR }, "Mux.open = function() error('no space here') end return 1")
rc, sout, serr = dev_in(G)
assert(rc ~= 0 and sout == "" and serr:find("no space here", 1, true), "dev with a failing Mux.open: " .. rc .. " " .. sout .. serr)
notes = {}
assert(#cmds_of(S.new, G) == 0 and has(notes, "no space for") and has(notes, "no space here"), "new session with a failing Mux.open: " .. vim.inspect(notes))
ok("dev-against-a-real-server")

-- A start, from either side, prunes the logs and pids of sessions no
-- longer running once older than 7 days, and keeps those of a live session,
-- younger ones (a crash's only record) and those of a session whose start
-- holds its lock (it has just written them).
local live_log = S.log(S.id(A))
local function pidfile(id) return (S.log(id):gsub("%.log$", ".pid")) end
local held = (S.sock("n.held"):gsub("%.sock$", ".lock"))
local holder2 = fn.jobstart({ "flock", "-o", held, "sleep", "60" })
poll("the held start lock", function() return vim.system({ "flock", "-n", held, "true" }):wait().code ~= 0 end)
local week = os.time() - 8 * 86400
for _, side in ipairs({ "lua", "shell" }) do
  local P = tmp .. "/prune-" .. side
  fn.mkdir(P, "p")
  for _, f in ipairs({ S.log("n.gone"), pidfile("n.gone"), S.log("n.held"), pidfile("n.held"), live_log }) do
    fn.writefile({}, f)
    assert(uv.fs_utime(f, week, week), "utime " .. f)
  end
  fn.writefile({}, S.log("n.young"))
  if side == "lua" then
    assert(cmds_of(S.new, P)[1], "lua start for the prune: " .. vim.inspect(notes))
  else
    assert(dev_in(P) == 0, "shell start for the prune")
  end
  assert(fn.filereadable(S.log("n.gone")) == 0 and fn.filereadable(pidfile("n.gone")) == 0, side .. ": a stopped session's log or pid was kept")
  assert(fn.filereadable(live_log) == 1 and fn.filereadable(S.log(S.id(P))) == 1, side .. ": a live session's log was pruned")
  assert(fn.filereadable(S.log("n.young")) == 1, side .. ": a log younger than 7 days was pruned")
  assert(fn.filereadable(S.log("n.held")) == 1 and fn.filereadable(pidfile("n.held")) == 1, side .. ": the log or pid of a start under way was pruned")
end
fn.jobstop(holder2)
ok("a-start-prunes-logs-of-stopped-sessions")

-- A socket path over 107 characters fails silently: refused before.
local long = tmp .. "/" .. string.rep("r", 110)
fn.mkdir(long, "p", 448)
vim.env.XDG_RUNTIME_DIR, notes = long, {}
local long_cmds = cmds_of(S.new, C)
vim.env.XDG_RUNTIME_DIR = rt
assert(#long_cmds == 0 and has(notes, "socket path too long"), "a socket path over 107 characters: " .. vim.inspect(notes))
ok("new-session-refuses-a-socket-path-over-107")

-- A session list that fails costs the start screen nothing but its rows.
local real_list = S.list
S.list = function() error("list failed") end
vim.cmd("enew")
api.nvim_exec_autocmds("VimEnter", {})
S.list = real_list
screen = api.nvim_get_current_buf()
wait("the start screen without a list", function() return row("new session here") ~= nil end)
assert(row("1  new session here") and not row("proj a"), "start screen with a failing list: " .. vim.inspect(api.nvim_buf_get_lines(screen, 0, -1, false)))
ok("start-screen-survives-a-failing-list")

-- C1 controls are stripped like C0, by the one helper the panels use too;
-- the new-session row takes the directory only.
assert(S.text({ name = "a\194\133b\27c", agents = 0, blocked = 0, working = 0, done = 0 }, 0) == "abc  0 agents · idle", "control bytes in a row")
assert(debug.getinfo(S.new, "u").nparams == 1, "Sessions.new takes more than the directory")
ok("rows-are-cleaned-and-new-takes-a-directory")

for _, j in ipairs(busy) do uv.kill(fn.jobpid(j), "sigkill") end
fn.jobstop(lis)

S.call({ sC }, "vim.schedule(function() vim.cmd('qa!') end) return 1")
for _, j in ipairs(jobs) do fn.jobstop(j) end
fn.delete(tmp, "rf")
