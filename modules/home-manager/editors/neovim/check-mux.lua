-- Headless check for the multiplexer prototype (lua/mux.lua). Run from anywhere:
--   nvim --headless -u NONE -l modules/home-manager/editors/neovim/check-mux.lua
-- Starts only `sh`, `sleep` and this same nvim as an RPC client; never claude or omp.
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local api, fn = vim.api, vim.fn
local function ok(name) io.stdout:write("ok " .. name .. "\n") end
-- A generous deadline: a loaded machine (a concurrent build) starts and
-- schedules the jobs late, and a condition that holds returns at once.
local function wait(what, cond, ms)
  assert(vim.wait(ms or 30000, cond, 20), "timed out: " .. what)
end

-- The palette mux.lua takes its colours from, loaded before it in init.lua.
dofile(here .. "/lua/style.lua")

-- Without g:mux the file defines nothing.
dofile(here .. "/lua/mux.lua")
assert(Mux == nil, "Mux defined outside dev")
ok("inert-without-g-mux")

vim.g.mux = 1
dofile(here .. "/lua/mux.lua")
-- claudecode.nvim is not loaded here: its command is the provider's toggle.
api.nvim_create_user_command("ClaudeCode", function() Mux.claude.simple_toggle("sleep 1001", {}) end, {})

-- The functions claudecode.nvim requires of a provider table (terminal.lua).
for _, f in ipairs({ "setup", "open", "close", "simple_toggle", "focus_toggle", "get_active_bufnr", "is_available" }) do
  assert(type(Mux.claude[f]) == "function", "provider lacks " .. f)
end
ok("claude-provider-has-the-required-functions")

-- At the headless 80 columns the stack's windows are narrower than
-- 'winwidth', so focusing one resizes the others, and the
-- watcher ignores an agent's output for a second after a resize. The width of
-- the E2E terminal instead. Without a UI the window takes the new width only
-- when the windows are evened out.
vim.o.columns = 160
-- Lines enough for the agents panel to show most of its list (two rows per
-- agent, at most half the column) over lazygit, as on that terminal.
vim.o.lines = 60
vim.cmd("wincmd =")
local tmp = fn.resolve(fn.tempname())
local a, b, c = tmp .. "/a", tmp .. "/b b", tmp .. "/c"
for _, dir in ipairs({ a, b, c }) do fn.mkdir(dir, "p") end
local function stack() -- windows of the current tab that are not the sidebar
  return vim.tbl_filter(function(w) return api.nvim_win_get_buf(w) ~= Mux.side end, api.nvim_tabpage_list_wins(0))
end
local function sidebar_text()
  Mux.render()
  return table.concat(api.nvim_buf_get_lines(Mux.side, 0, -1, false), "\n")
end
local function has(text) return sidebar_text():find(text, 1, true) ~= nil end
-- The highlight groups of the panel's line `lnum` (extmarks), in column order.
local function groups(lnum)
  local ns = api.nvim_get_namespaces().mux
  local out = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(Mux.side, ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })) do
    out[#out + 1] = m[4].hl_group
  end
  return table.concat(out, " ")
end

-- A new space: one stack window, nothing started, the sidebar hidden until
-- <leader>ms shows it on the left.
Mux.open(a)
assert(#api.nvim_list_tabpages() == 1 and fn.getcwd(-1, 0) == a, "first space did not reuse the unused tab")
assert(#api.nvim_tabpage_list_wins(0) == 1 and #stack() == 1 and api.nvim_get_current_win() == stack()[1], "the space does not start as one focused window without the sidebar")
assert(next(Mux.st) == nil and has("\n 1 a") and groups(2) == "MuxSpaceCur", "a new space started an agent or is not listed: " .. sidebar_text())
fn.maparg("<leader>ms", "n", false, true).callback()
local side = vim.tbl_filter(function(w) return api.nvim_win_get_buf(w) == Mux.side end, api.nvim_tabpage_list_wins(0))[1]
assert(side and api.nvim_win_get_position(side)[2] == 0 and api.nvim_win_get_width(side) == Mux.W, "<leader>ms did not show a sidebar of Mux.W columns on the left")
api.nvim_set_current_win(stack()[1])
ok("open-starts-without-the-sidebar-and-leader-ms-shows-it")

-- Navigating: plain hjkl move between windows until <CR> enters one, and
-- <Esc> steps back out. In the panel j and k are list motions up to its
-- edges, here its two lines (a blank one and the space).
local function press(lhs) return fn.maparg(lhs, "n", false, true).callback() end
assert(Mux.nav == true and press("h"):find("wincmd h") and press("j"):find("wincmd j"), "a new mux does not start navigating")
press("<CR>")
assert(Mux.nav == false and press("h") == "h" and press("<CR>") == "<CR>", "enter did not hand the keys back to vim")
press("<Esc>")
assert(Mux.nav == true and Mux.tabline():find("%#MuxNav# NAV ", 1, true), "escape did not step back out, or the tabline does not say so")
api.nvim_set_current_win(side)
api.nvim_win_set_cursor(side, { 2, 0 })
assert(press("j"):find("wincmd j") and press("l"):find("wincmd l"), "j past the panel's last line does not leave it")
api.nvim_win_set_cursor(side, { 1, 0 })
assert(press("k"):find("wincmd k"), "k past the panel's first line does not leave it")
api.nvim_set_current_win(stack()[1])
ok("navigate-with-hjkl-enter-and-escape")

-- Launching: the first item takes the start window, the next ones split the
-- newest window as Hyprland's dwindle layout does; the panel keeps its Mux.W columns.
vim.cmd("ClaudeCode")
local claude_a = api.nvim_get_current_buf()
assert(#stack() == 1 and Mux.st[claude_a].name == "claude" and Mux.claude.get_active_bufnr() == claude_a, "claude did not take the start window")
assert(Mux.nav == false, "launching an agent did not put you inside it")
local probe = Mux.agent("probe", { "sh", "-c", 'echo "$MUX_BUF" >"$0/buf"; pwd >"$0/pwd"; sleep 1002', tmp })
-- A file is there before what is written to it: until its line is.
wait("probe output", function() return fn.filereadable(tmp .. "/pwd") == 1 and #fn.readfile(tmp .. "/pwd") > 0 end)
assert(fn.readfile(tmp .. "/buf")[1] == tostring(probe), "MUX_BUF is not the terminal's buffer")
assert(fn.readfile(tmp .. "/pwd")[1] == a, "agent did not start in the space's directory")
local claude_win = fn.win_findbuf(claude_a)[1]
-- 2, 3 and 4 windows as dwindle opens them: right of the first at full
-- height, below the second at half its height, right of the third at half its width.
local function box(w) local p = api.nvim_win_get_position(w) return p[1], p[2], api.nvim_win_get_width(w), api.nvim_win_get_height(w) end
local probe_win = api.nvim_get_current_win()
local cr, cc, cw, ch = box(claude_win)
local pr, pc, pw, ph = box(probe_win)
assert(pc > cc + cw and pr == cr and ph == ch, "2: the second window is not right of the first at full height")
assert(#stack() == 2 and api.nvim_win_get_position(0)[2] > api.nvim_win_get_position(claude_win)[2], "second item is not right of the first")
-- Halves of what the sidebar leaves (one column per separator), at the
-- sidebar's live width.
local function sidew()
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_position(w)[2] == 0 and (api.nvim_win_get_buf(w) == Mux.side or vim.b[api.nvim_win_get_buf(w)].mux_git) then return api.nvim_win_get_width(w) end
  end
  return -1 -- no sidebar: no separator either
end
local function halves(w1, w2) return math.abs(w1 - w2) <= 1 and w1 + w2 + 1 == vim.o.columns - sidew() - 1 end
assert(halves(api.nvim_win_get_width(claude_win), api.nvim_win_get_width(0)) and api.nvim_win_get_width(side) == Mux.W, "the two items do not split the width beside the panel")
Mux.notes()
assert(#stack() == 3 and api.nvim_buf_get_name(0) == a .. "/todo.md" and Mux.st[api.nvim_get_current_buf()] == nil, "notes did not open in the stack")
local notes_win = api.nvim_get_current_win()
local nr, nc, nw, nh = box(notes_win)
local pr3, _, _, ph3 = box(probe_win)
assert(nc == pc and nw == pw and pr3 == pr and nr == pr + ph3 + 1 and math.abs(nh - ph3) <= 1 and ph3 + nh + 1 == ph, "3: the third window is not below the second at half its height")
Mux.notes()
assert(#stack() == 3, "reopening the notes added a window")
-- :ClaudeCode starts one more claude; the plugin's own open() reuses the tab's.
vim.cmd("ClaudeCode")
assert(#stack() == 4 and Mux.st[api.nvim_get_current_buf()].name == "claude 2", "a second :ClaudeCode did not start claude 2")
local r4, c4, w4, h4 = box(0)
local nr2, nc2, nw2, nh2 = box(notes_win)
assert(r4 == nr2 and c4 > nc2 + nw2 and h4 == nh2 and math.abs(w4 - nw2) <= 1 and nw2 + w4 + 1 == pw and select(4, box(probe_win)) == ph3, "4: the fourth window is not right of the third at half its width")
ok("stack-opens-2-3-4-windows-as-hyprland-dwindle")
Mux.claude.open("sleep 1005", {})
assert(#stack() == 4 and api.nvim_get_current_buf() == claude_a, "the provider's open() did not reuse the tab's claude")
ok("launch-claude-agent-notes-and-a-second-claude")

-- A second space (a directory with a space), without the sidebar.
Mux.open(b, "c")
local claude_b = api.nvim_get_current_buf()
assert(#api.nvim_list_tabpages() == 2 and fn.getcwd(-1, 0) == b and Mux.st[claude_b].dir == b, "second space is wrong")
assert(#api.nvim_tabpage_list_wins(0) == 1 and #stack() == 1, "second space is not claude alone")
assert(sidebar_text() == "\n 1 a\n ▌ claude\n   idle\n ▌ probe\n   idle\n ▌ claude 2\n   idle\n\n 2 b b\n ▌ claude\n   idle", "sidebar: " .. sidebar_text())
assert(groups(2) == "MuxSpace" and groups(10) == "MuxSpaceCur" and groups(3) == "MuxIdle MuxTitle" and groups(4) == "MuxIdle", "panel colours: " .. groups(2) .. "|" .. groups(10) .. "|" .. groups(3) .. "|" .. groups(4))
Mux.open(a)
assert(#api.nvim_list_tabpages() == 2 and fn.getcwd(-1, 0) == a, "reopening a space made a new tab")
assert(not pcall(Mux.open, tmp, "x"), "bad SPEC accepted")
ok("spaces-listed-with-their-agents-and-reopen-switches")

-- The watcher: output while you look elsewhere is "working"; once it goes
-- quiet the agent is "done" until you visit it.
local chatty = Mux.agent("chatty", { "sh", "-c", "sleep 1.5; for i in 1 2 3 4 5; do echo line $i; sleep 0.2; done; sleep 1003" })
Mux.notes()
wait("working", function() return Mux.status(chatty) == "working" end)
assert(has(" ▌ chatty\n   working"), "sidebar: " .. sidebar_text())
wait("done after going quiet", function() return Mux.status(chatty) == "done" end)
api.nvim_set_current_win(fn.win_findbuf(chatty)[1])
assert(Mux.status(chatty) == "idle", "visiting did not clear the agent")
ok("watcher-working-then-done-then-idle-after-a-visit")

-- What a hook does: reach this editor through $NVIM and flag its own buffer.
local hook = string.format([["%s" --server "$NVIM" --remote-expr "v:lua.Mux.signal($MUX_BUF, 'blocked')"; sleep 1004]], vim.v.progpath)
local hooked = Mux.agent("hooked", { "sh", "-c", hook })
Mux.notes()
wait("signal through $NVIM", function() return Mux.status(hooked) == "blocked" end)
assert(has(" ▌ hooked\n   blocked"), "sidebar: " .. sidebar_text())
ok("hook-signals-its-buffer-through-NVIM")

-- The jump: blocked first, then finished; and the sidebar rows are targets.
assert(Mux.signal(claude_b, "done") == 1 and Mux.status(claude_b) == "done")
Mux.jump()
assert(api.nvim_get_current_buf() == hooked and Mux.status(hooked) ~= "blocked", "jump did not go to the blocked agent")
Mux.jump()
assert(api.nvim_get_current_buf() == claude_b and api.nvim_tabpage_get_number(0) == 2, "jump did not cross to the other space")
Mux.jump() -- nothing is waiting: stays put
assert(api.nvim_get_current_buf() == claude_b)
local function panel() -- the agents panel's window in the current tab, if open
  return vim.tbl_filter(function(w) return api.nvim_win_get_buf(w) == Mux.side end, api.nvim_tabpage_list_wins(0))[1]
end
Mux.sidebar()
sidebar_text()
for lnum, row in pairs(Mux.rows) do
  if row.buf == probe then api.nvim_win_set_cursor(0, { lnum, 0 }) end
end
fn.maparg("<CR>", "n", false, true).callback()
assert(api.nvim_get_current_buf() == probe and api.nvim_tabpage_get_number(0) == 1, "enter on a panel row did not go to that agent")
ok("jump-order-and-panel-rows-go-to-agents-across-spaces")

-- What each agent is doing: the title its program gives the terminal (OSC 0
-- or 2) on its first row, its name and status under it, kept current by the
-- panel's timer; both rows are targets. Its name (no term:// name) before
-- the program sets one.
local titled = Mux.agent("titled", { "sh", "-c", [[sleep 0.5; printf '\033]0;First topic\007'; while [ ! -e "$0/t2" ]; do sleep 0.1; done; printf '\033]2;Second topic\007'; sleep 1009]], tmp })
assert(sidebar_text():find(" ▌ titled\n   %a+\n") and not has("term://"), "an agent without a title shows one: " .. sidebar_text())
local function line_of(text) -- in the panel as the timer left it
  for lnum, line in ipairs(api.nvim_buf_get_lines(Mux.side, 0, -1, false)) do
    if line == text then return lnum end
  end
end
wait("the first title", function() return line_of(" ▌ First topic") end)
local first = line_of(" ▌ First topic")
assert(api.nvim_buf_get_lines(Mux.side, first, first + 1, false)[1]:find("^   titled · %a+$") and Mux.rows[first].buf == titled and Mux.rows[first + 1].buf == titled, "the name is not under its agent's title, or a row is not its target: " .. sidebar_text())
fn.writefile({}, tmp .. "/t2")
wait("the changed title", function() return line_of(" ▌ Second topic") and not line_of(" ▌ First topic") end)
api.nvim_set_current_win(panel())
api.nvim_win_set_cursor(0, { line_of(" ▌ Second topic"), 0 })
fn.maparg("<CR>", "n", false, true).callback()
assert(api.nvim_get_current_buf() == titled, "enter on the title line did not go to its agent")
fn.jobstop(vim.b[titled].terminal_job_id)
wait("the titled agent to go", function() return not api.nvim_buf_is_valid(titled) end)
ok("panel-shows-each-agents-terminal-title-and-follows-it")

-- Several tabs in one space: listed once in the panel, each in the tabline.
Mux.tab()
local tab2 = api.nvim_get_current_tabpage()
assert(#api.nvim_list_tabpages() == 3 and vim.t.mux_dir == a and not panel() and #stack() == 1, "new tab is not a second tab of the space, without the panel")
assert(select(2, sidebar_text():gsub("%d a\n", "")) == 1, "the space is listed more than once: " .. sidebar_text())
local extra = Mux.agent("extra", { "sleep", "1006" })
assert(has(" ▌ extra\n   idle") and Mux.tabline():find("%%#TabLineSel# 2 extra "), "tabline: " .. Mux.tabline())
-- A tab is named after the window it last had focus in, "+N" for the rest.
api.nvim_tabpage_set_win(api.nvim_list_tabpages()[1], fn.win_findbuf(probe)[1])
assert(Mux.tabline():find(" 1 probe +5 ", 1, true), "tabline: " .. Mux.tabline())
Mux.go(1)
assert(api.nvim_tabpage_get_number(0) == 1, "tab 1 of the space is not the first tabpage")
Mux.go(nil, 1)
assert(api.nvim_get_current_tabpage() == tab2, "next tab of the space is not its second tab")
Mux.go(nil, 1)
Mux.open(b)
Mux.open(a)
assert(api.nvim_tabpage_get_number(0) == 1, "returning to a space did not land on the tab it was left on")
ok("several-tabs-per-space-with-tabline-and-switching")

-- Sending a window to another tab of the space, as a window manager would:
-- it moves, you stay. One past the last tab makes a new one.
api.nvim_set_current_win(fn.win_findbuf(probe)[1])
local before = #stack()
Mux.send(2)
assert(api.nvim_tabpage_get_number(0) == 1 and #stack() == before - 1, "send did not take the window away and stay here")
assert(#fn.win_findbuf(probe) == 1 and api.nvim_win_get_tabpage(fn.win_findbuf(probe)[1]) == tab2, "the window is not in tab 2")
assert(Mux.st[probe] and has(" ▌ probe\n"), "the agent did not survive the move")
Mux.send(9) -- neither an existing tab nor the next one
assert(#stack() == before - 1 and #api.nvim_list_tabpages() == 3, "send to a tab that cannot exist did something")
api.nvim_set_current_win(fn.win_findbuf(claude_a)[1])
Mux.send(3)
assert(#api.nvim_list_tabpages() == 4 and api.nvim_tabpage_get_number(0) == 1 and vim.t[api.nvim_win_get_tabpage(fn.win_findbuf(claude_a)[1])].mux_dir == a, "send to the next number did not make a new tab of the space")
assert(type(Mux.init) == "string", "the server does not record the config it loaded")
ok("send-window-to-another-tab-and-stay")

-- The panel opens and closes with one call, like the file tree; keys are
-- <leader> or Alt chords only.
Mux.sidebar()
assert(not panel(), "the panel did not close")
Mux.sidebar()
assert(panel() and api.nvim_get_current_win() == panel(), "the panel did not reopen")
for _, key in ipairs({ "c", "o", "n", "t" }) do
  assert(fn.maparg(key, "n") == "", "bare key " .. key .. " is mapped in the panel")
end
for _, key in ipairs({ "<M-H>", "<M-J>", "<M-K>", "<M-L>", "<M-a>", "<M-2>" }) do
  assert(fn.maparg(key, "n") ~= "" or fn.maparg(key, "n", false, true).callback, key .. " is not mapped in normal mode")
  assert(fn.maparg(key, "t") ~= "" or fn.maparg(key, "t", false, true).callback, key .. " is not mapped in terminal mode")
end
ok("panel-toggles-and-keys-are-leader-or-alt-chords")

assert(Mux.signal(99999, "done") == 0 and Mux.signal(Mux.side, "done") == 0, "signal accepted a buffer that is not an agent")
ok("signal-ignores-buffers-that-are-not-agents")

-- An agent that exits leaves; a stack that loses its only item keeps a window.
Mux.open(c)
local gone = Mux.agent("gone", { "true" })
wait("exited agent's buffer to go", function() return not api.nvim_buf_is_valid(gone) end)
assert(Mux.st[gone] == nil and #stack() == 1 and #api.nvim_tabpage_list_wins(0) == 1, "the stack did not survive its last agent")
assert(not has("gone"), "the exited agent is still listed")
ok("agent-exit-leaves-and-the-stack-keeps-a-window")
Mux.sidebar()

-- A file opened over an agent or the panel goes in the stack beside them: the
-- file tree and the pickers :edit in the window they were started from.
local busy = Mux.agent("busy", { "sleep", "1007" })
vim.cmd("stopinsert | edit " .. fn.fnameescape(c .. "/notes.txt"))
wait("the agent to get its window back", function() return #fn.win_findbuf(busy) == 1 and #stack() == 2 end)
local busy_win = fn.win_findbuf(busy)[1]
assert(api.nvim_buf_get_name(0) == c .. "/notes.txt" and api.nvim_win_get_position(0)[2] > api.nvim_win_get_position(busy_win)[2], "the file is not right of the agent")
assert(halves(api.nvim_win_get_width(busy_win), api.nvim_win_get_width(0)) and api.nvim_win_get_width(panel()) == Mux.W, "the file and the agent do not split the width beside the panel")
api.nvim_set_current_win(panel())
vim.cmd("edit " .. fn.fnameescape(c .. "/other.txt"))
wait("the panel to get its window back", function() return panel() ~= nil and #stack() == 3 end)
assert(api.nvim_buf_get_name(0) == c .. "/other.txt" and #fn.win_findbuf(busy) == 1, "the file opened from the panel is not in the stack")
ok("a-file-opened-over-an-agent-or-the-panel-stacks-beside-them")

-- A panel row reaches its agent also when the stack was closed down to
-- nothing (:q on its last window): it starts again right of the panel.
for _, win in ipairs(stack()) do api.nvim_win_close(win, true) end
assert(#api.nvim_tabpage_list_wins(0) == 1 and panel(), "the stack did not close")
sidebar_text()
for lnum, row in pairs(Mux.rows) do
  if row.buf == busy then api.nvim_win_set_cursor(0, { lnum, 0 }) end
end
local went, err = pcall(fn.maparg("<CR>", "n", false, true).callback)
assert(went, "enter on the row of an agent without a window: " .. tostring(err))
assert(api.nvim_get_current_buf() == busy and #stack() == 1 and api.nvim_win_get_width(panel()) == Mux.W, "the agent is not back right of a Mux.W-column panel")
ok("a-panel-row-reaches-its-agent-after-the-stack-was-closed")

-- <leader>fb lists the files of this space (telescope stubbed: not loaded
-- here) and no agents; the empty buffer the start screen replaces is gone.
local picked
package.loaded["telescope.builtin"] = { buffers = function(opts) picked = opts end }
fn.maparg("<leader>fb", "n", false, true).callback()
assert(picked and picked.cwd == c and not vim.bo[busy].buflisted, "fb does not list only this space's files: " .. vim.inspect(picked))
vim.cmd("tabnew")
local replaced = api.nvim_get_current_buf()
fn.mkdir(tmp .. "/bin", "p")
fn.writefile({ "#!/bin/sh", "echo sprite" }, tmp .. "/bin/krabby")
fn.setfperm(tmp .. "/bin/krabby", "rwxr-xr-x")
vim.env.PATH = tmp .. "/bin:" .. vim.env.PATH
dofile(here .. "/lua/pokemon.lua")
api.nvim_exec_autocmds("VimEnter", {})
assert(vim.bo.buftype == "terminal" and not api.nvim_buf_is_valid(replaced), "the buffer the start screen replaced is still there")
vim.cmd("tabclose")
ok("fb-lists-only-this-spaces-files-and-no-leftover-empty-buffer")

-- A file opened over an agent that the stack already shows is gone to, as
-- the notes are: the buffer list offers the files that are open.
local notes_txt = c .. "/notes.txt"
api.nvim_set_current_win(fn.win_findbuf(busy)[1])
vim.cmd("stopinsert | edit " .. fn.fnameescape(notes_txt))
wait("the file to stack", function() return #fn.win_findbuf(busy) == 1 and #stack() == 2 end)
api.nvim_set_current_win(fn.win_findbuf(busy)[1])
vim.cmd("stopinsert | edit " .. fn.fnameescape(notes_txt))
wait("the agent to get its window back", function() return #fn.win_findbuf(busy) == 1 and api.nvim_buf_get_name(0) == notes_txt end)
assert(#stack() == 2, "a file the stack already shows got a second window")
ok("a-file-already-in-the-stack-is-gone-to-not-opened-twice")

-- Zoom, as Hyprland's fullscreen: the focused window takes the whole stack
-- beside the panel and the same key gives back the exact sizes. A
-- window opened while zoomed unzooms first; after one closed, unzooming
-- evens the sizes out.
assert(Mux.zoom and fn.maparg("<M-f>", "n", false, true).callback == Mux.zoom and fn.maparg("<M-f>", "t", false, true).callback == Mux.zoom, "alt+f does not zoom in normal and terminal mode")
busy_win = fn.win_findbuf(busy)[1]
api.nvim_set_current_win(busy_win)
local sizes, busy_width = fn.winrestcmd(), api.nvim_win_get_width(busy_win)
fn.maparg("<leader>mf", "n", false, true).callback()
assert(api.nvim_win_get_width(0) == vim.o.columns - sidew() - 3 and api.nvim_win_get_width(panel()) == Mux.W, "the zoomed window does not take the stack: " .. api.nvim_win_get_width(0))
fn.maparg("<leader>mf", "n", false, true).callback()
assert(fn.winrestcmd() == sizes and vim.t.mux_zoom == nil, "unzooming did not give the sizes back")
Mux.zoom()
local z = Mux.agent("z", { "sleep", "1010" })
assert(vim.t.mux_zoom == nil and api.nvim_win_get_width(busy_win) == busy_width, "a window opened while zoomed did not unzoom first")
api.nvim_set_current_win(busy_win)
Mux.zoom()
api.nvim_win_close(fn.win_findbuf(z)[1], true)
Mux.zoom()
local stacked = stack()
assert(vim.t.mux_zoom == nil and #stacked == 2 and halves(api.nvim_win_get_width(stacked[1]), api.nvim_win_get_width(stacked[2])), "unzooming after a window closed did not even out the sizes")
ok("zoom-toggles-the-focused-window-and-restores-the-sizes")

-- lazygit under the agents panel in a git repository (a stand-in here): in the
-- sidebar's column, not an agent, not in the stack, a target for hjkl, kept
-- running while hidden with the sidebar, zoomed over the whole tab, and a
-- file opened over it goes to the stack. No window outside a repository.
local g = tmp .. "/g"
fn.mkdir(g .. "/.git", "p")
fn.mkdir(tmp .. "/lgbin", "p")
fn.writefile({ "#!/bin/sh", 'pwd >"' .. tmp .. '/lg"; for a; do echo "$a"; done >>"' .. tmp .. '/lg"; exec sleep 1012' }, tmp .. "/lgbin/lazygit")
fn.setfperm(tmp .. "/lgbin/lazygit", "rwxr-xr-x")
vim.env.PATH = tmp .. "/lgbin:" .. vim.env.PATH
Mux.open(g)
local work = Mux.agent("work", { "sleep", "1013" })
assert(not panel() and Mux.git[g] == nil, "lazygit runs before the sidebar is shown")
Mux.sidebar()
local lg = Mux.git[g]
local lg_win = lg and fn.win_findbuf(lg)[1]
wait("lazygit to start", function() return fn.filereadable(tmp .. "/lg") == 1 and #fn.readfile(tmp .. "/lg") >= 3 end)
local started = fn.readfile(tmp .. "/lg")
assert(lg_win and api.nvim_win_get_position(lg_win)[2] == 0 and api.nvim_win_get_width(lg_win) == Mux.W and api.nvim_win_get_position(lg_win)[1] > api.nvim_win_get_position(panel())[1] and vim.wo[lg_win].winfixwidth, "no lazygit under the panel in its column, at its fixed width")
-- Its config: sharp single borders, the layout following the window's width
-- (stacked at Mux.W, side by side wider), the palette's colours, the graph.
local lg_config = table.concat(fn.readfile(started[3]), "\n")
local function config_has(text) return lg_config:find(text, 1, true) ~= nil end
assert(started[1] == g and started[2] == "--use-config-file" and config_has("border: single") and config_has("portraitMode: auto") and config_has("portraitModeAutoMaxWidth: " .. Mux.W) and config_has("expandFocusedSidePanel: true") and config_has("showListFooter: false") and config_has("showGraph: always"), "lazygit did not start in the space with its config: " .. vim.inspect(started) .. "\n" .. lg_config)
for key, value in pairs({ activeBorderColor = '["#D49A38", bold]', inactiveBorderColor = '["#8A7B5E"]', selectedLineBgColor = '["#2B2417"]', optionsTextColor = '["#9A8B66"]', defaultFgColor = '["#C7B999"]', unstagedChangesColor = '["#8F5B38"]' }) do
  assert(config_has("    " .. key .. ": " .. value), "lazygit's " .. key .. " is not " .. value .. ":\n" .. lg_config)
end
assert(select(2, lg_config:gsub("border:", "")) == 1, "lazygit sets a second border style:\n" .. lg_config)
-- Its list (one spare line), up to half the column.
local fits = math.min(api.nvim_buf_line_count(Mux.side) + 1, math.floor((api.nvim_win_get_height(panel()) + api.nvim_win_get_height(lg_win)) / 2))
assert(api.nvim_win_get_height(panel()) == fits, "the panel does not fit its list: " .. api.nvim_win_get_height(panel()) .. " for " .. api.nvim_buf_line_count(Mux.side))
assert(not Mux.st[lg] and not vim.bo[lg].buflisted and not has("lazygit") and not Mux.tabline():find("lazygit", 1, true), "lazygit is listed as an agent, a buffer or a stack window")
for _, row in pairs(Mux.rows) do assert(row.buf ~= lg, "a panel row goes to lazygit") end
api.nvim_set_current_win(panel())
api.nvim_win_set_cursor(0, { 1, 0 })
press("<Esc>")
assert(press("j") == "j", "j on the panel's first line is not a list motion")
api.nvim_win_set_cursor(0, { api.nvim_buf_line_count(Mux.side), 0 })
assert(press("j"):find("wincmd j"), "j on the panel's last line does not leave it")
vim.cmd("wincmd j")
assert(api.nvim_get_current_win() == lg_win and press("k"):find("wincmd k"), "j past the panel's last line does not reach lazygit")
-- nvim-tree opening from the panel: a :vsplit of it moved to the far left.
api.nvim_set_current_win(panel())
vim.cmd("vsplit | wincmd H | vertical resize 30")
local tree_win = api.nvim_get_current_win()
-- What vim does after the resize; nvim -l never reaches the loop that fires it.
api.nvim_exec_autocmds("WinResized", {})
assert(api.nvim_win_get_width(panel()) == Mux.W and api.nvim_win_get_width(lg_win) == Mux.W, "a split moved out of the sidebar widened it to " .. api.nvim_win_get_width(lg_win))
api.nvim_win_close(tree_win, true)
api.nvim_set_current_win(lg_win)
local bar = fn.winrestcmd()
Mux.zoom()
assert(api.nvim_win_get_width(lg_win) == vim.o.columns - 2 and api.nvim_win_get_height(lg_win) >= vim.o.lines - 6, "zoomed lazygit does not take the tab")
Mux.zoom()
assert(fn.winrestcmd() == bar, "unzooming lazygit did not give the sidebar back")
vim.cmd("edit " .. fn.fnameescape(g .. "/f.txt"))
wait("lazygit to get its window back", function() return api.nvim_win_get_buf(lg_win) == lg end)
assert(api.nvim_buf_get_name(0) == g .. "/f.txt" and #fn.win_findbuf(work) == 1, "the file opened over lazygit is not in the stack")
Mux.sidebar()
assert(not panel() and #fn.win_findbuf(lg) == 0 and api.nvim_buf_is_valid(lg), "lazygit did not hide with the sidebar, or stopped")
Mux.sidebar()
assert(Mux.git[g] == lg and #fn.win_findbuf(lg) == 1, "showing the sidebar again did not bring the same lazygit back")
fn.jobstop(vim.b[lg].terminal_job_id)
wait("lazygit to go when it quits", function() return not api.nvim_buf_is_valid(lg) end)
assert(panel() and #api.nvim_tabpage_list_wins(0) == #stack() + 1, "lazygit quitting closed more than its window")
assert(fn.filereadable(started[3]) == 0, "lazygit's config file outlived it")
Mux.open(tmp)
Mux.sidebar()
assert(panel() and #api.nvim_tabpage_list_wins(0) == #stack() + 1 and not Mux.git[tmp], "a sidebar outside a repository has lazygit")
ok("lazygit-under-the-panel-in-a-repository-hides-with-it-and-is-no-agent")

-- Entering an agent types into it only if the window still shows it: the
-- file tree splits the agent's window, then puts its own buffer in the split.
local child = fn.jobstart({ vim.v.progpath, "--embed", "--headless", "-u", "NONE", "--cmd", "let g:mux = 1" }, { rpc = true })
fn.rpcrequest(child, "nvim_command", "luafile " .. fn.fnameescape(here .. "/lua/style.lua"))
fn.rpcrequest(child, "nvim_command", "luafile " .. fn.fnameescape(here .. "/lua/mux.lua"))
fn.rpcrequest(child, "nvim_exec_lua", "Mux.open(...) Mux.agent('sleeper', { 'sleep', '1008' })", { c })
fn.rpcrequest(child, "nvim_input", "<C-\\><C-n>:topleft vsplit | enew<CR>")
-- No fixed sleep: until the split is made, then until what it scheduled has
-- run (a callback scheduled after it runs after it).
wait("the split in the child", function() return #fn.rpcrequest(child, "nvim_list_wins") == 2 end)
local mode = fn.rpcrequest(child, "nvim_exec_lua", [[
  local done
  vim.schedule(function() done = true end)
  vim.wait(30000, function() return done end)
  return vim.api.nvim_get_mode().mode
]], {})
fn.jobstop(child)
assert(mode == "n", "a split of an agent's window that shows something else is in mode " .. mode)
ok("no-insert-mode-in-a-split-that-stops-showing-the-agent")

-- claude started through the provider forces the classic renderer and keeps
-- the env the plugin passes; the stand-in job reports what it was given. Any
-- agent terminal keeps 100000 lines of scrollback.
local envfile = tmp .. "/claude-env"
Mux.claude.simple_toggle("sh -c 'echo $CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN $KEPT > " .. envfile .. "; sleep 1014'", { KEPT = "yes" })
wait("the claude stand-in to report its env", function() return fn.filereadable(envfile) == 1 and #fn.readfile(envfile) > 0 end)
assert(fn.readfile(envfile)[1] == "1 yes", "claude job env forces the classic renderer: " .. fn.readfile(envfile)[1])
ok("claude-job-env-forces-the-classic-renderer")
assert(vim.bo[api.nvim_get_current_buf()].scrollback == 100000, "agent terminal scrollback is " .. vim.bo.scrollback)
ok("agent-terminal-scrollback-is-100000")

-- Tab names are titles, which programs set: untrusted text. A "%" is shown,
-- not read as a tabline item; control bytes go; wide characters are measured
-- in cells and a long title ends in "…"; no title is the agent's name.
Mux.tab()
local named = Mux.agent("named", { "sleep", "1015" })
local function label(title) vim.b[named].term_title = title return Mux.label(named, 22) end
local function shown() return api.nvim_eval_statusline(Mux.tabline(), { use_tabline = true }).str end
assert(label("") == "named" and label("term://x//1:sleep") == "named" and label("named") == "named", "no title is not the agent's name")
assert(label("✳ Claude Code") == "Claude Code", "claude's mark is not dropped")
label("50%d %{x} %#Err#")
assert(shown():find(" 50%d %{x} %#Err# ", 1, true), "a % in a title is read as a tabline item: " .. shown())
assert(label("one\ntwo\27[31m\tthree\194\155") == "onetwo[31mthree", "control bytes stay in the label: " .. label("one\ntwo\27[31m\tthree\194\155"))
assert(label(string.rep("a", 30)) == string.rep("a", 21) .. "…", "a long title is not cut to 22 cells with …")
local wide = label(string.rep("日", 15))
assert(wide:sub(-3) == "…" and fn.strdisplaywidth(wide) <= 22 and fn.strdisplaywidth(wide) >= 21, "a wide title is not measured in cells: " .. wide)
Mux.notes()
assert(shown():find(" todo.md +1 ", 1, true), "the tab does not name its focused window and count the other: " .. shown())
Mux.signal(named, "blocked")
assert(Mux.tabline():find("+1%$MuxBlocked$ ! ", 1, true) and shown():find(" todo.md +1 ! ", 1, true), "a blocked agent does not mark its tab: " .. shown())
ok("tab-labels-are-titles-escaped-cleaned-and-cut")

-- Both rows of an agent in the panel go to it; a space's header and the
-- blank lines go nowhere.
local rowed = Mux.agent("rowed", { "sleep", "1016" })
vim.b[rowed].term_title = "Row title"
Mux.sidebar("agents")
sidebar_text()
local title_row = line_of(" ▌ Row title")
assert(title_row and api.nvim_buf_get_lines(Mux.side, title_row, title_row + 1, false)[1]:find("^   rowed · %a+$"), "panel: " .. sidebar_text())
for _, lnum in ipairs({ title_row, title_row + 1 }) do
  api.nvim_set_current_win(panel())
  api.nvim_win_set_cursor(0, { lnum, 0 })
  fn.maparg("<CR>", "n", false, true).callback()
  assert(api.nvim_get_current_buf() == rowed, "enter on row " .. lnum .. " did not go to its agent")
end
api.nvim_set_current_win(panel())
for lnum, line in ipairs(api.nvim_buf_get_lines(Mux.side, 0, -1, false)) do
  if line == "" or line:find("^ %d") then
    api.nvim_win_set_cursor(0, { lnum, 0 })
    fn.maparg("<CR>", "n", false, true).callback()
    assert(api.nvim_get_current_win() == panel() and not Mux.rows[lnum], "enter on '" .. line .. "' did something")
  end
end
ok("enter-on-both-rows-of-an-agent-goes-to-it-and-headers-do-nothing")

-- The two panels open alone or stacked, each with its own key, at the
-- sidebar's width, each with its name on a band; zooming a stack window
-- gives every layout back.
for _, key in ipairs({ "<leader>ma", "<leader>mg", "<leader>ms" }) do
  assert(fn.maparg(key, "n", false, true).callback, key .. " is not mapped")
end
Mux.open(g)
Mux.tab()
Mux.agent("zz", { "sleep", "1017" })
Mux.notes()
local function git_win()
  local lgb = Mux.git[g]
  if not (lgb and api.nvim_buf_is_valid(lgb)) then return nil end
  return vim.tbl_filter(function(w) return api.nvim_win_get_tabpage(w) == api.nvim_get_current_tabpage() end, fn.win_findbuf(lgb))[1]
end
local function layout(name, agents, git)
  local p, gw = panel(), git_win()
  local n = #vim.tbl_filter(function(w) return w ~= p and w ~= gw end, api.nvim_tabpage_list_wins(0))
  assert(n == 2 and (p ~= nil) == agents and (gw ~= nil) == git and #api.nvim_tabpage_list_wins(0) == 2 + (agents and 1 or 0) + (git and 1 or 0), name .. ": wrong windows")
  -- Mux.W columns, but half the screen for lazygit alone (its diff beside its lists).
  local width = p and Mux.W or math.max(Mux.W, math.floor(vim.o.columns / 2))
  for _, w in ipairs(vim.tbl_filter(function(w) return w end, { p or false, gw or false })) do
    assert(api.nvim_win_get_width(w) == width and api.nvim_win_get_position(w)[2] == 0, name .. ": a panel is not " .. width .. " columns on the left: " .. api.nvim_win_get_width(w))
  end
  assert(not p or vim.wo[p].winbar == " AGENTS" and vim.wo[p].winhighlight:find("Normal:MuxPanel", 1, true) and vim.wo[p].cursorline, name .. ": agents window")
  assert(not gw or vim.wo[gw].winbar == " GIT" and vim.wo[gw].winhighlight:find("WinBar:MuxHeader", 1, true), name .. ": git window")
  assert(not (p and gw) or api.nvim_win_get_position(gw)[1] > api.nvim_win_get_position(p)[1], name .. ": lazygit is not under the agents panel")
  api.nvim_set_current_win(fn.win_findbuf(fn.bufnr(g .. "/todo.md"))[1])
  local sizes = fn.winrestcmd()
  Mux.zoom()
  local zoomed = (agents or git) and vim.o.columns - sidew() - 3 or vim.o.columns - 2
  assert(api.nvim_win_get_width(0) == zoomed, name .. ": zoomed width " .. api.nvim_win_get_width(0))
  Mux.zoom()
  assert(fn.winrestcmd() == sizes, name .. ": unzooming did not give the layout back")
end
layout("none", false, false)
Mux.sidebar("agents")
layout("agents only", true, false)
Mux.sidebar("git")
layout("both from agents", true, true)
Mux.sidebar("agents")
layout("git only", false, true)
Mux.sidebar("both")
layout("both from git", true, true)
Mux.sidebar("both")
layout("both closed", false, false)
Mux.sidebar("git")
layout("git alone", false, true)
Mux.sidebar("git")
layout("git closed", false, false)
ok("agents-and-git-panels-open-alone-or-stacked-and-zoom-restores-each")

-- The colours come from one palette: stylix's (through mini.base16) when it
-- is set up, the dither scheme without it.
local function hl(name) return api.nvim_get_hl(0, { name = name }) end
assert(Mux.pal.base0A == "#D49A38" and hl("MuxNav").bg == 0xD49A38 and hl("MuxBlocked").fg == 0xD49A38 and hl("MuxPanel").bg == 0x1F1A12, "the Mux groups are not the dither palette")
_G.MiniBase16 = { config = { palette = { base0A = "#010203" } } }
api.nvim_exec_autocmds("ColorScheme", {})
assert(Mux.pal.base0A == "#010203" and hl("MuxNav").bg == 0x010203 and hl("MuxBlocked").fg == 0x010203 and hl("MuxPanel").bg == 0x1F1A12, "the Mux groups do not follow mini.base16's palette")
_G.MiniBase16 = nil
api.nvim_exec_autocmds("ColorScheme", {})
ok("mux-colours-come-from-the-runtime-palette")

-- Stacked, the agents panel takes at most half the column: a long list
-- scrolls instead of squeezing lazygit.
Mux.open(g)
Mux.sidebar("both")
for i = 1, 20 do
  local buf = Mux.agent("many" .. i, { "sleep", "1018" })
  api.nvim_win_close(fn.win_findbuf(buf)[1], true)
end
sidebar_text()
local p, gw = panel(), git_win()
local ph, gh = api.nvim_win_get_height(p), api.nvim_win_get_height(gw)
assert(api.nvim_buf_line_count(Mux.side) > ph and gh >= ph, "a long agent list squeezes lazygit: panel " .. ph .. ", lazygit " .. gh .. ", list " .. api.nvim_buf_line_count(Mux.side))
api.nvim_win_set_cursor(p, { api.nvim_buf_line_count(Mux.side), 0 })
assert(api.nvim_win_call(p, function() return fn.line("w0") end) > 1, "the agents panel does not scroll its list")
Mux.sidebar("both")
ok("stacked-agents-panel-keeps-at-most-half-the-column")

-- The git panel's winbar names the branch, read from HEAD: also in a
-- worktree (.git is a file there), "%" shown as is, nothing on a detached
-- HEAD or outside a repository, a new branch on the next render. lazygit
-- alone follows the screen's width. A lazygit started after a palette
-- change has the new colours.
local r1, r2, r3 = tmp .. "/r1", tmp .. "/r2", tmp .. "/r3"
fn.mkdir(r1 .. "/.git/worktrees/r2", "p")
fn.mkdir(r1 .. "/sub", "p")
fn.mkdir(r2, "p")
fn.mkdir(r3 .. "/.git", "p")
fn.writefile({ "ref: refs/heads/50%d-x" }, r1 .. "/.git/HEAD")
fn.writefile({ "gitdir: " .. r1 .. "/.git/worktrees/r2" }, r2 .. "/.git")
fn.writefile({ "ref: refs/heads/wt" }, r1 .. "/.git/worktrees/r2/HEAD")
fn.writefile({ string.rep("a", 40) }, r3 .. "/.git/HEAD")
assert(Mux.branch(r1) == "50%d-x" and Mux.branch(r1 .. "/sub") == "50%d-x" and Mux.branch(r2) == "wt" and Mux.branch(r3) == nil and Mux.branch(tmp) == nil and Mux.branch(nil) == nil, "branches: " .. vim.inspect({ Mux.branch(r1), Mux.branch(r2), Mux.branch(r3), Mux.branch(tmp) }))
local function bar_of(dir)
  local lgb = Mux.git[dir]
  local w = lgb and api.nvim_buf_is_valid(lgb) and fn.win_findbuf(lgb)[1]
  return w and api.nvim_eval_statusline(vim.wo[w].winbar, { winid = w }).str, w
end
local function lazygit_in(dir)
  wait("lazygit to start in " .. dir, function()
    local got = fn.filereadable(tmp .. "/lg") == 1 and fn.readfile(tmp .. "/lg") or {}
    return got[1] == dir and got[3] ~= nil
  end)
  return fn.readfile(tmp .. "/lg")
end
Mux.open(r1)
Mux.sidebar("git")
lazygit_in(r1)
assert(bar_of(r1) == " GIT · 50%d-x", "git winbar: " .. tostring(bar_of(r1)))
fn.writefile({ "ref: refs/heads/main" }, r1 .. "/.git/HEAD")
Mux.render()
assert(bar_of(r1) == " GIT · main", "the winbar does not follow a branch switch: " .. tostring(bar_of(r1)))
fn.writefile({ string.rep("b", 40) }, r1 .. "/.git/HEAD")
Mux.render()
assert(bar_of(r1) == " GIT", "a detached HEAD names a branch: " .. tostring(bar_of(r1)))
local _, r1_win = bar_of(r1)
vim.o.columns = 120
api.nvim_exec_autocmds("VimResized", {})
local narrow = api.nvim_win_get_width(r1_win)
vim.o.columns = 160
api.nvim_exec_autocmds("VimResized", {})
assert(narrow == 60 and api.nvim_win_get_width(r1_win) == 80, "lazygit alone does not keep half the screen: " .. narrow .. ", " .. api.nvim_win_get_width(r1_win))
_G.MiniBase16 = { config = { palette = { base0A = "#010203" } } }
api.nvim_exec_autocmds("ColorScheme", {})
Mux.open(r2)
Mux.sidebar("git")
local live = table.concat(fn.readfile(lazygit_in(r2)[3]), "\n")
_G.MiniBase16 = nil
api.nvim_exec_autocmds("ColorScheme", {})
assert(bar_of(r2) == " GIT · wt", "worktree winbar: " .. tostring(bar_of(r2)))
assert(live:find('activeBorderColor: ["#010203", bold]', 1, true), "lazygit did not start with the live palette:\n" .. live)
ok("git-winbar-names-the-branch-and-lazygit-alone-takes-half-the-screen")

-- Tabs of a space are told apart by a rule between them, none before the first.
Mux.tab()
local ruled = Mux.tabline()
assert(select(2, ruled:gsub("%%#MuxRule#│", "")) == 1 and ruled:find("^%%#TabLine#"), "tabline: no rule between two tabs: " .. ruled)
ok("tabs-are-separated-by-a-rule")

-- A tab's label takes the room the tabline has, measured from what each tab
-- draws (number, "+N", mark, padding, rule), and the current tab is always
-- whole, wherever it is: the line never needs nvim to cut it (nvim would
-- cut its start). Equal shares of 12 to 48 cells while they fit; then the
-- current tab keeps 12 and the others shrink, then show their number alone;
-- then only the tabs around the current one are drawn, "<" and ">" standing
-- for the rest. Every tab here has a long title, "+1" and a blocked agent.
local function space_tabs() return vim.tbl_filter(function(t) return vim.t[t].mux_dir == vim.t.mux_dir end, api.nvim_list_tabpages()) end
local function drawn() -- the whole line but its fill: display width and text
  local out = api.nvim_eval_statusline((Mux.tabline():gsub("%%=", "")), { use_tabline = true, maxwidth = 1000 })
  return out.width, out.str
end
local titles = 0
local function grow(n)
  while #space_tabs() < n do Mux.tab() end
  for _, tab in ipairs(space_tabs()) do
    if not vim.t[tab].dressed then
      api.nvim_set_current_tabpage(tab)
      local waiting = Mux.agent("waiting", { "sleep", "1019" })
      local long = Mux.agent("long", { "sleep", "1017" })
      titles = titles + 1
      vim.b[long].term_title = "Refactor the entire billing pipeline end to end " .. titles
      Mux.signal(waiting, "blocked")
      vim.t.dressed = true
    end
  end
end
local saved_columns = vim.o.columns
for _, n in ipairs({ 2, 4, 12 }) do
  grow(n)
  local tabs = space_tabs()
  assert(#tabs == n, "tab count " .. #tabs .. " is not " .. n)
  for _, cols in ipairs({ 80, 200 }) do
    vim.o.columns = cols
    for _, at in ipairs({ 1, math.floor(n / 2) + 1, n }) do
      api.nvim_set_current_tabpage(tabs[at])
      local width, text = drawn()
      local what = n .. " tabs on " .. cols .. " columns, tab " .. at .. " current: "
      assert(width <= cols, what .. "draws " .. width .. " cells: " .. text)
      local seen = api.nvim_eval_statusline(Mux.tabline(), { use_tabline = true, maxwidth = cols }).str
      assert(seen:find(" " .. at .. " Refactor th[^│<>]*… %+1 ! "), what .. "the current tab is not whole: " .. seen)
      for _, item in ipairs(vim.split((text:gsub("^<", ""):gsub(">$", "")), "│", { plain = true })) do
        assert(item:find("^ %d+ .*%+1 ! $"), what .. "a tab lost its +1 or its mark: " .. text)
      end
      if n == 4 and cols == 200 then
        assert(select(2, text:gsub(" Refactor the entire billing pipeline", "")) == 4, what .. "the titles are cut short: " .. text)
      end
      if n == 4 and cols == 80 then
        assert(select(2, text:gsub(" Ref", "")) == 4 and text:find(" " .. at .. " Refactor th… ", 1, true), what .. "the current tab is not at 12 cells with the others shorter: " .. text)
      end
      if n == 12 and cols == 80 then
        local beside = at == 1 and 2 or at - 1
        assert(select(2, text:gsub("Ref", "")) == 1 and text:find(" " .. beside .. " +1 ! ", 1, true), what .. "the other tabs do not show their number alone: " .. text)
        assert((text:sub(1, 1) == "<") == (at > 1) and (text:find(">", 1, true) ~= nil) == (at < n), what .. "the tabs left out are not marked: " .. text)
      end
    end
  end
end
vim.o.columns = saved_columns
ok("tab-labels-take-the-room-the-tabline-has")

-- lazygit that cannot start (not installed, or its directory gone) leaves no
-- window, buffer or config file behind, and the next toggle starts it.
local nolg = tmp .. "/nolg"
fn.mkdir(nolg .. "/.git", "p")
Mux.open(nolg)
local function configs() return #fn.glob(fn.fnamemodify(fn.tempname(), ":h") .. "/*.yml", true, true) end
local wins, bufs, yml = #api.nvim_tabpage_list_wins(0), #api.nvim_list_bufs(), configs()
local path = vim.env.PATH
vim.env.PATH = tmp .. "/nothing"
local survived, why = pcall(Mux.sidebar, "git")
vim.env.PATH = path
assert(survived, "a lazygit that cannot start broke the sidebar: " .. tostring(why))
assert(Mux.git[nolg] == nil and #api.nvim_tabpage_list_wins(0) == wins and #api.nvim_list_bufs() == bufs, "a lazygit that cannot start left its panel behind")
assert(configs() == yml, "a lazygit that cannot start left its config file behind")
Mux.sidebar("git")
lazygit_in(nolg)
assert(bar_of(nolg) == " GIT", "the next toggle did not start lazygit: " .. tostring(bar_of(nolg)))
ok("a-lazygit-that-cannot-start-leaves-nothing-and-the-next-toggle-starts-it")

-- The same when its job is refused (no job id) and when the space's directory
-- is gone from inside a repository, and the user is told why.
local lg_notes, real_notify, real_jobstart = {}, vim.notify, fn.jobstart
vim.notify = function(m) lg_notes[#lg_notes + 1] = m end
local refused = tmp .. "/refused"
fn.mkdir(refused .. "/.git", "p")
fn.mkdir(refused .. "/sub", "p")
for _, case in ipairs({ { refused, "refused" }, { refused .. "/sub", "gone" } }) do
  Mux.open(case[1])
  if case[2] == "refused" then fn.jobstart = function() return 0 end else fn.delete(case[1], "d") end
  lg_notes, wins, bufs, yml = {}, #api.nvim_tabpage_list_wins(0), #api.nvim_list_bufs(), configs()
  survived, why = pcall(Mux.sidebar, "git")
  fn.jobstart = real_jobstart
  assert(survived, case[2] .. ": a lazygit that cannot start broke the sidebar: " .. tostring(why))
  assert(Mux.git[case[1]] == nil and #api.nvim_tabpage_list_wins(0) == wins and #api.nvim_list_bufs() == bufs and configs() == yml, case[2] .. ": a lazygit that cannot start left something behind")
  assert(#lg_notes == 1 and lg_notes[1]:find("^mux: lazygit did not start") and (case[2] == "refused" or lg_notes[1]:find("valid directory", 1, true)), case[2] .. ": not told why: " .. vim.inspect(lg_notes))
end
vim.notify = real_notify
ok("a-lazygit-job-refused-or-without-its-directory-says-so-and-leaves-nothing")

-- The current tab is whole down to 30 columns, the NAV band shown, two-digit
-- numbers and "+N" included (12 tabs), and the line no wider than the screen.
local dressed = vim.tbl_filter(function(t) return vim.t[t].dressed end, api.nvim_list_tabpages())
assert(#dressed == 12, "the tabs of the tabline check are gone: " .. #dressed)
Mux.nav = true
for _, cols in ipairs({ 30, 34 }) do
  vim.o.columns = cols
  for _, at in ipairs({ 1, 7, 12 }) do
    api.nvim_set_current_tabpage(dressed[at])
    local width = drawn()
    local seen = api.nvim_eval_statusline(Mux.tabline(), { use_tabline = true, maxwidth = cols }).str
    assert(width <= cols and seen:find(" " .. at .. " Refactor th[^│<>]*… %+1 ! "), "tab " .. at .. " of 12 on " .. cols .. " columns is not whole, or the line is wider: " .. width .. " " .. seen)
  end
end
Mux.nav, vim.o.columns = false, saved_columns
ok("the-current-tab-is-whole-down-to-30-columns")

-- claudecode.nvim reports the current buffer as the file the user is in. It
-- skips only its own terminal, so none of the others (agents, the panel,
-- lazygit) may reach it: a stub of its selection module records the calls.
local seen = {}
local sel = {}
for _, f in ipairs({ "update_selection", "flush_visual_selection", "handle_selection_demotion" }) do
  sel[f] = function() seen[#seen + 1] = f .. ":" .. api.nvim_buf_get_name(api.nvim_get_current_buf()) end
end
sel._cancel_demotion_timer = function() end
Mux.guard_selection(sel)
local mux_bufs, lg = { Mux.side }, api.nvim_create_buf(false, true)
vim.b[lg].mux_git = true
mux_bufs[2] = lg
for buf in pairs(Mux.st) do mux_bufs[#mux_bufs + 1] = buf end
assert(#mux_bufs > 4, "too few agents to check the selection guard: " .. #mux_bufs)
for _, buf in ipairs(mux_bufs) do
  api.nvim_set_current_buf(buf)
  for f in pairs(sel) do if f ~= "_cancel_demotion_timer" then sel[f]() end end
end
assert(#seen == 0, "an agent, the panel or lazygit reached claude as the current file: " .. table.concat(seen, ", ", 1, math.min(#seen, 3)))
local plain = api.nvim_create_buf(true, false)
api.nvim_set_current_buf(plain)
sel.update_selection()
assert(#seen == 1, "a real file buffer is no longer reported to claude")
ok("claude-is-not-told-an-agent-or-panel-is-the-current-file")

io.stdout:write("all checks passed\n")
vim.cmd("qa!")
