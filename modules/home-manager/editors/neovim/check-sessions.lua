-- Headless check of the dev session list (lua/sessions.lua) and of its block on
-- the start screen (lua/pokemon.lua). Run from anywhere:
--   nvim --headless -u NONE -l modules/home-manager/editors/neovim/check-sessions.lua [LUA_DIR DEV_ZSH]
-- Starts real headless servers of this same nvim (-u NONE, with lua/mux.lua) in
-- a private runtime dir with a short path (a socket path over 107 characters
-- fails silently); never claude or omp. :connect is not run: vim.cmd is
-- replaced while attaching, and what it was given is asserted.
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local lua = arg[1] or here .. "/lua"
local devzsh = arg[2] or here .. "/../../shells/zsh/dev.zsh"
local api, fn, uv = vim.api, vim.fn, vim.uv
local function ok(name) io.stdout:write("ok " .. name .. "\n") end
local function wait(what, cond, ms)
  assert(vim.wait(ms or 5000, cond, 20), "timed out: " .. what)
end

local tmp = assert(uv.fs_realpath(assert(uv.fs_mkdtemp((vim.env.TMPDIR or "/tmp") .. "/s-XXXXXX"))))
vim.env.XDG_RUNTIME_DIR = tmp .. "/run"
vim.env.GIT_CONFIG_GLOBAL, vim.env.GIT_CONFIG_SYSTEM = "/dev/null", "/dev/null"
fn.mkdir(tmp .. "/run", "p")
fn.mkdir(tmp .. "/bin", "p")
local sh = fn.exepath("sh")
-- `nvim` for the servers, Sessions.new's among them: this nvim with no user
-- config and the multiplexer (with the palette it takes its colours from)
-- loaded after `--cmd 'let g:mux = 1'`.
fn.writefile({ "#!" .. sh, ("exec '%s' -u NONE \"$@\" --cmd 'luafile %s/style.lua' --cmd 'luafile %s/mux.lua'"):format(vim.v.progpath, lua, lua) }, tmp .. "/bin/nvim")
fn.writefile({ "#!" .. sh, "echo sprite" }, tmp .. "/bin/krabby")
fn.setfperm(tmp .. "/bin/nvim", "rwxr-xr-x")
fn.setfperm(tmp .. "/bin/krabby", "rwxr-xr-x")
vim.env.PATH = tmp .. "/bin:" .. vim.env.PATH

dofile(lua .. "/style.lua")
dofile(lua .. "/sessions.lua")
local S = Sessions

-- Same socket as the shell for the same directory: a git root, a subdirectory
-- of it, a symlink into it, plain directories with a space and a quote.
local A, B, C = tmp .. "/proj a", tmp .. "/it's plain", tmp .. "/new"
for _, d in ipairs({ A .. "/sub", B, C }) do fn.mkdir(d, "p") end
fn.system({ "git", "init", "-q", A })
assert(vim.v.shell_error == 0, "git init failed")
assert(uv.fs_symlink(A .. "/sub", tmp .. "/link"), "symlink failed")
for _, p in ipairs({ A, A .. "/sub", tmp .. "/link", B, C }) do
  local zid = fn.system({ "zsh", "-f", "-c", 'source "$1" && cd "$2" && _dev_project_id', "_", devzsh, p }):gsub("\n$", "")
  assert(vim.v.shell_error == 0 and zid == S.id(p), "id of " .. p .. ": shell " .. zid .. ", lua " .. S.id(p))
  local zsock = fn.system({ "zsh", "-f", "-c", 'source "$1" && _dev_sock "$2"', "_", devzsh, zid }):gsub("\n$", "")
  assert(zsock == S.sock(zid), "socket of " .. p .. ": shell " .. zsock .. ", lua " .. S.sock(zid))
end
assert(S.id(A .. "/sub") == S.id(A) and S.id(tmp .. "/link") == S.id(A) and S.id(B) ~= S.id(A), "project ids do not follow the git root")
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
  poll("server " .. sock, function() return S.alive(sock, 100) end)
  return jobs[#jobs]
end
-- Project A (opened from its subdirectory, as `dev` there does) with two
-- agents, one blocked; `dev -n foo` from B with none.
local sA, sN = S.sock(S.id(A .. "/sub")), S.sock("foo")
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
poll("the killed server's socket to go stale", function() return not S.alive(dead, 100) end)
assert(uv.fs_stat(dead), "the stale socket file is gone: nothing tested")
server(tmp .. "/run/nvim.4242.0", false)

local list = S.list()
assert(#list == 2, "expected 2 sessions: " .. vim.inspect(list))
local foo, pa = list[1], list[2]
assert(foo.sock == sN and foo.name == "foo" and foo.id == "foo" and foo.dir == B and foo.agents == 0, "named session row: " .. vim.inspect(foo))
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
cmds = {}
vim.cmd = function(c) cmds[#cmds + 1] = c end
okk, err = pcall(fn.maparg("3", "n", false, true).callback)
vim.cmd = real_cmd
assert(okk, err)
out = S.call({ sC }, "return vim.t.mux_dir", nil, 1000)
assert(out[sC] == C and cmds[1] == "connect! " .. fn.fnameescape(sC), "new session: " .. vim.inspect(out) .. vim.inspect(cmds))
ok("new-session-row-starts-the-project-server-with-its-space")

-- Inside a session <leader>ml offers the same list.
vim.g.mux = 1
dofile(lua .. "/mux.lua")
local items
vim.ui.select = function(list, opts) items = vim.tbl_map(opts.format_item, list) end
fn.maparg("<leader>ml", "n", false, true).callback()
assert(items and #items == 3 and items[2] == "  new     0 agents · idle", "switcher items: " .. vim.inspect(items))
ok("leader-ml-lists-the-sessions")

S.call({ sC }, "vim.schedule(function() vim.cmd('qa!') end) return 1")
for _, j in ipairs(jobs) do fn.jobstop(j) end
fn.delete(tmp, "rf")
