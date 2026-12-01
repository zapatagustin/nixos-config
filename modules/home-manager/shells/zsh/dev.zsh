# `dev` launcher, sourced into the interactive zsh by zsh.nix. check-dev.zsh sources
# this same file against a stub nvim.

# The one place that names a mux server's socket: <runtime dir>/nvim-mux-<id>.sock.
# The name keeps lowercase `nvim` (neovim's serverlist({peer=true}) only lists such
# files) and the `nvim-mux-` prefix (lua/sessions.lua filters on it).
_dev_sock() {
  print -r -- "${XDG_RUNTIME_DIR:-/tmp}/nvim-mux-$1.sock"
}

# Default id: first 12 hex of sha256 of the real path of the project root.
_dev_project_id() {
  local root
  root=$(git rev-parse --show-toplevel 2>/dev/null) || root=$PWD
  print -rn -- "${root:A}" | sha256sum | cut -c1-12
}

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

  local rt=${XDG_RUNTIME_DIR:-/tmp}
  # Inside any mux server (the legacy fixed name too): only open the space there.
  if [[ "$NVIM" == "$rt"/nvim-mux*.sock ]]; then
    nvim --server "$NVIM" --remote-expr "$open" >/dev/null
    return
  fi

  # Servers started before one-per-project keep the fixed name and their agents.
  local legacy="$rt/nvim-mux.sock"
  if [[ -e "$legacy" ]] && nvim --server "$legacy" --remote-expr 1 >/dev/null 2>&1; then
    echo "dev: old server $legacy still runs (agents may be live). Attach: nvim --server $legacy --remote-ui   Close, stops its agents: nvim --server $legacy --remote-send ':qa!<CR>'" >&2
  fi

  local id=$name sock
  (( named )) || id=$(_dev_project_id)
  sock=$(_dev_sock "$id")
  if (( ${#sock} > 107 )); then
    echo "dev: socket path too long (${#sock} > 107): $sock" >&2
    return 1
  fi
  if ! nvim --server "$sock" --remote-expr 1 >/dev/null 2>&1; then
    # Its own session: it must outlive this terminal.
    rm -f "$sock"
    setsid -f nvim --headless --listen "$sock" --cmd 'let g:mux = 1' >/dev/null 2>&1 </dev/null
    repeat 50; do
      nvim --server "$sock" --remote-expr 1 >/dev/null 2>&1 && break
      sleep 0.1
    done
  fi
  # A server that outlived a rebuild still runs the config it started with.
  local init="${XDG_CONFIG_HOME:-$HOME/.config}/nvim/init.lua"
  # </dev/null: with a terminal on stdin the client's output is not only the value.
  if [[ "$(nvim --server "$sock" --remote-expr 'luaeval("Mux.init")' </dev/null 2>/dev/null)" != "${init:A}" ]]; then
    echo "dev: the running server $sock was started before the last rebuild and has the old config." >&2
    echo "     :qa! inside it loads the new one, and stops its agents." >&2
    read -q -u0 "?     Attach to it anyway? [y/N] " || { echo; return 1; }
    echo
  fi
  nvim --server "$sock" --remote-expr "$open" >/dev/null && nvim --server "$sock" --remote-ui
}
