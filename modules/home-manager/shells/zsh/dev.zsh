# `dev` launcher, sourced into the interactive zsh by zsh.nix. check-dev.zsh sources
# this same file against a stub nvim.
#
# The rules shared with lua/sessions.lua (socket location, naming, ownership, busy
# vs dead, the start lock, the log) are pinned together by check-sessions.lua.

# The directory every socket lives in: $XDG_RUNTIME_DIR, a directory of this user
# that nobody else may write to. No fallback to /tmp: socket names are predictable,
# so another user could bind one there first and receive this terminal.
_dev_dir() {
  local rt=$XDG_RUNTIME_DIR mode
  zmodload -F zsh/stat b:zstat
  # 18 = 0o22, group or world writable (a base# literal would change how zsh
  # prints later integers, fd numbers included).
  if [[ -z "$rt" || ! -d "$rt" || ! -O "$rt" ]] || ! zstat -A mode +mode -- "$rt" 2>/dev/null || (( mode[1] & 18 )); then
    print -r -- "dev: XDG_RUNTIME_DIR ('$rt') is unset, not a directory of yours, or writable by others" >&2
    return 1
  fi
  print -r -- "$rt"
}

# The one place that names a mux server's socket: <runtime dir>/nvim-mux-<id>.sock.
# The name keeps lowercase `nvim` (neovim's serverlist({peer=true}) only lists such
# files) and the `nvim-mux-` prefix (lua/sessions.lua filters on it). <id> is 12 hex
# for a project, n.NAME for `dev -n NAME`: the dot keeps a name from taking a
# project's socket.
_dev_sock() {
  local rt
  rt=$(_dev_dir) || return
  print -r -- "$rt/nvim-mux-$1.sock"
}

# A server's output, one log per id, rewritten at every start.
_dev_log() {
  print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/nvim-mux/$1.log"
}

# One RPC round trip to a server: `_dev_rpc SOCK EXPR [SECONDS]`, value and errors
# on stdout, status 124 when it has not answered within SECONDS (default 2): a
# busy or hung server must not freeze this shell. No stream of the client may be
# a terminal: with the terminal on stdin or
# stderr nvim starts its TUI machinery and waits 1 s for a DA1 reply that never
# arrives (stdout is captured or discarded, so the query never reaches the terminal).
_dev_rpc() {
  timeout "${3:-2}" nvim --server "$1" --remote-expr "$2" </dev/null 2>&1
}

# _dev_rpc that says on stderr why it failed.
_dev_call() {
  local out rc
  out=$(_dev_rpc "$@")
  rc=$?
  if (( rc == 0 )); then
    print -r -- "$out"
  elif (( rc == 124 )); then
    print -r -- "dev: server not answering: $1" >&2
  else
    print -r -- "$out" >&2
  fi
  return rc
}

# Whether a process listens on socket path $1: a line of /proc/net/unix with the
# listening flag (__SO_ACCEPTCON), type stream, state unconnected and that path.
# Unreadable, it may: never call a socket stale without proof. _dev_net_unix
# stands in for the table in check-sessions.lua.
_dev_listening() {
  local l table
  table=$(<${_dev_net_unix:-/proc/net/unix}) 2>/dev/null || return 0
  for l in "${(@f)table}"; do
    [[ "$l" == *' 00010000 0001 01 '<->" $1" ]] && return 0
  done
  return 1
}

# What is at SOCK: alive (it answers), busy (it takes the connection but does not
# answer in time: agents may run there, never remove it), unreachable (the
# connection failed while something may still listen there: never removed, never
# attached), dead (nothing, not a socket, or the connection refused and nobody
# listening: a stale file), foreign (another user's: never touched). S.state in
# lua/sessions.lua.
_dev_state() {
  [[ -e "$1" ]] || { print dead; return }
  [[ -O "$1" ]] || { print foreign; return }
  [[ -S "$1" ]] || { print dead; return }
  local out rc
  out=$(_dev_rpc "$1" 1)
  rc=$?
  (( rc == 0 )) && { print alive; return }
  (( rc == 124 )) && { print busy; return }
  # The client's own words for a refused connection (libuv's, not localized). A
  # server whose backlog is full (busy, probed often) refuses too: it still listens.
  if [[ "$out" == *'connection refused'* ]] && ! _dev_listening "$1"; then print dead; else print unreachable; fi
}

# Default id: first 12 hex of sha256 of the real path of the project root: the
# nearest directory up from here with a .git (repository, worktree, submodule),
# else here. A plain walk, as vim.fs.root in lua/sessions.lua does it; git itself
# answers otherwise inside .git or in a repository it refuses to read.
_dev_project_id() {
  local d=${PWD:A} root
  while :; do
    if [[ -e "$d/.git" ]]; then root=$d; break; fi
    if [[ "$d" == / ]]; then root=${PWD:A}; break; fi
    d=${d:h}
  done
  print -rn -- "$root" | sha256sum | cut -c1-12
}

# `_dev_start SOCK ID`: a live server at SOCK, started if nothing is there. One
# start at a time per socket (flock on <socket without .sock>.lock, shared with
# S.new): two `dev` at once would both find nothing, and the second would unlink
# the first's socket. The lock fd is kept from the server: it would hold
# the lock for its lifetime. A subshell, so the lock goes with it on every exit,
# Ctrl-C included: the interactive shell never holds it.
_dev_start() (
  local sock=$1 id=$2 fd rc=0
  exec {fd}>>"${sock%.sock}.lock" || return 1
  if ! flock -w 10 $fd; then
    print -r -- "dev: another start of $sock is under way, try again" >&2
    return 1
  fi
  case $(_dev_state "$sock") in
    foreign) print -r -- "dev: $sock belongs to another user, not touched" >&2; rc=1 ;;
    busy) print -r -- "dev: server busy, try again ($sock)" >&2; rc=1 ;;
    unreachable) print -r -- "dev: server not accepting connections, try again ($sock)" >&2; rc=1 ;;
    dead)
      local log pidf f
      log=$(_dev_log "$id")
      pidf=${log%.log}.pid
      # Logs name directories and carry what agents print: this user's only.
      mkdir -p -m 700 -- "${log:h}"
      # The logs and pids of sessions no longer running (nothing listens on
      # their socket) go.
      for f in "${log:h}"/*.(log|pid)(N); do
        _dev_listening "${sock:h}/nvim-mux-${f:t:r}.sock" || rm -f -- "$f"
      done
      rm -f -- "$sock" "$pidf"
      : >"$log" && chmod 600 -- "$log"
      # Its own session: it must outlive this terminal. sh notes its pid (exec
      # keeps it) so a server that never answers can be stopped.
      setsid -f sh -c 'echo $$ >"$0"; exec nvim --headless --listen "$1" --cmd "let g:mux = 1"' \
        "$pidf" "$sock" >>"$log" 2>&1 </dev/null {fd}>&-
      zmodload zsh/datetime zsh/zselect
      # Up to 15 s while it runs (a first start after a rebuild is slow), not
      # a moment longer once it has exited.
      local end=$(( EPOCHREALTIME + 15 )) pid=
      until [[ "$(_dev_state "$sock")" == alive ]]; do
        [[ -n "$pid" ]] || pid=$(<"$pidf") 2>/dev/null
        # Gone, or a zombie nobody has reaped yet.
        if [[ -n "$pid" ]] && [[ ! -e /proc/$pid || "$(</proc/$pid/stat)" == *") Z "* ]] 2>/dev/null; then
          print -r -- "dev: server did not start, see $log" >&2
          rc=1
          break
        fi
        if (( EPOCHREALTIME > end )); then
          # Only the process that sh became, never a pid reused since.
          [[ -n "$pid" && "$(tr '\0' ' ' </proc/$pid/cmdline 2>/dev/null)" == *" --listen $sock "* ]] && kill -KILL $pid
          print -r -- "dev: server did not start, see $log" >&2
          rc=1
          break
        fi
        # zselect -t 2: 20 ms without forking a sleep.
        zselect -t 2
      done ;;
  esac
  return rc
)

# `dev [-n NAME] [SPEC]`: opens the space of the current directory in the long-lived
# headless nvim of its project (git root, else $PWD) and attaches to it. -n NAME
# picks a named server instead, from any directory. :detach or closing the terminal
# leaves it all running. From a terminal inside a mux server it only opens the space.
dev() {
  local OPTIND=1 opt name= named=0
  local usage="usage: dev [-n NAME] [SPEC]   NAME = [A-Za-z0-9_-]{1,32}, SPEC = letters c o v (claude, omp, notes)"
  while getopts ':n:' opt; do
    case $opt in
      n) name=$OPTARG named=1 ;;
      *) echo "$usage" >&2; return 2 ;;
    esac
  done
  shift $((OPTIND - 1))
  (( $# <= 1 )) || { echo "$usage" >&2; return 2; }
  local spec=${1:-}
  if [[ ! "$spec" =~ '^[vco]*$' ]]; then
    echo "$usage" >&2
    return 2
  fi
  # Locale C: a range like A-Z must not match other letters.
  if (( named )) && ! ( LC_ALL=C; [[ "$name" =~ '^[A-Za-z0-9_-]{1,32}$' ]] ); then
    echo "dev: bad NAME '$name' (1 to 32 of A-Z a-z 0-9 _ -)" >&2
    return 2
  fi
  # The directory travels inside a vim string (below): no way to carry a newline.
  if [[ "$PWD" == *$'\n'* ]]; then
    echo "dev: the current directory has a newline in its name" >&2
    return 2
  fi
  # A vim string: a single quote inside it is written twice.
  local q="'"
  local dir=${PWD//$q/$q$q}
  local open="v:lua.Mux.open('$dir', '$spec')"

  local rt
  rt=$(_dev_dir) || return 1
  # Inside any mux server (the legacy fixed name too): only open the space there.
  if [[ "$NVIM" == "$rt"/nvim-mux*.sock ]]; then
    if [[ ! -O "$NVIM" ]]; then
      print -r -- "dev: $NVIM belongs to another user, not touched" >&2
      return 1
    fi
    _dev_call "$NVIM" "$open" 10 >/dev/null || return 1
    return
  fi

  # Servers started before one-per-project keep the fixed name and their agents.
  local legacy="$rt/nvim-mux.sock"
  if [[ -e "$legacy" && "$(_dev_state "$legacy")" == (alive|busy|unreachable) ]]; then
    echo "dev: old server $legacy still runs (agents may be live). Attach: nvim --server $legacy --remote-ui   Close, stops its agents: nvim --server $legacy --remote-send ':qa!<CR>'" >&2
  fi

  local id=n.$name sock
  (( named )) || id=$(_dev_project_id)
  sock=$(_dev_sock "$id") || return 1
  if (( ${#sock} > 107 )); then
    echo "dev: socket path too long (${#sock} > 107): $sock" >&2
    return 1
  fi
  _dev_start "$sock" "$id" || return 1
  # A server that outlived a rebuild still runs the config it started with.
  local init="${XDG_CONFIG_HOME:-$HOME/.config}/nvim/init.lua" running
  running=$(_dev_call "$sock" 'luaeval("Mux.init")') || return 1
  if [[ "$running" != "${init:A}" ]]; then
    echo "dev: the running server $sock was started before the last rebuild and has the old config." >&2
    echo "     :qa! inside it loads the new one, and stops its agents." >&2
    read -q -u0 "?     Attach to it anyway? [y/N] " || { echo; return 1; }
    echo
  fi
  _dev_call "$sock" "$open" 10 >/dev/null || return 1
  nvim --server "$sock" --remote-ui
}
