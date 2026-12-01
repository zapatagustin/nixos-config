# Check of the `dev` launcher (dev.zsh) against a stub nvim, no real server.
#   zsh modules/home-manager/shells/zsh/check-dev.zsh [path/to/dev.zsh]
# The stub: `--listen S` creates file S (a live server), `--server S --remote-expr`
# succeeds only while S exists, and every call is logged to $LOG.
emulate -L zsh

src=${1:-${0:A:h}/dev.zsh}
T=$(mktemp -d) && T=${T:A}
trap 'rm -rf "$T"' EXIT
export FDLOG=$T/fds HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg LOG=$T/log
mkdir -p $HOME $XDG_RUNTIME_DIR $XDG_CONFIG_HOME/nvim $T/bin
: > $XDG_CONFIG_HOME/nvim/init.lua
: > $LOG
unset NVIM
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

cat > $T/bin/nvim <<'STUB'
#!/bin/sh
# argv: --server S --remote-expr X | --server S --remote-ui | --headless --listen S ...
case "$1" in
  --headless) shift 2; : > "$1"; echo "LISTEN $1" >> "$LOG" ;;
  --server)
    s=$2
    [ -e "$s" ] || exit 1
    case "$3" in
      --remote-ui) echo "UI $s" >> "$LOG" ;;
      --remote-expr)
        # Where the client's stdin and stderr point (a terminal there costs 1 s).
        echo "FD $(readlink /proc/$$/fd/0) $(readlink /proc/$$/fd/2)" >> "$FDLOG"
        case "$4" in
          1) ;;
          *Mux.init*) if [ -e "$s.stale" ]; then echo /old/init.lua; else echo "$XDG_CONFIG_HOME/nvim/init.lua"; fi ;;
          *) printf 'OPEN %s %s\n' "$s" "$4" >> "$LOG" ;;
        esac ;;
    esac ;;
esac
STUB
chmod +x $T/bin/nvim
export PATH=$T/bin:$PATH

source $src

fail=0
ok() { print -r -- "ok   $1" }
bad() { print -r -- "FAIL $1"; fail=1 }
# expect NAME CONDITION...: runs the condition as a command
expect() { local n=$1; shift; if "$@"; then ok "$n"; else bad "$n"; fi }

# run DIR ARGS...: dev from DIR in a subshell; leaves the log of this run in $out, $err and $rc
run() {
  local d=$1; shift
  : > $LOG
  out=$( cd -- "$d" && dev "$@" 2>$T/err </dev/null ); rc=$?
  err=$(<$T/err)
}
lastsock() { sed -n 's/^UI //p' $LOG | tail -1 }
has_sock() { [[ -n "$(lastsock)" ]] }
rx() { [[ $1 =~ $2 ]] }
reset() { rm -f $XDG_RUNTIME_DIR/*(N) }

mkdir -p $T/repo1/sub/deep $T/repo2 $T/plain
git -C $T/repo1 init -q; git -C $T/repo2 init -q
ln -s $T/repo1 $T/link1; ln -s $T/plain $T/linkp

# default: one socket per project
reset
run $T/repo1; s1=$(lastsock)
run $T/repo2; s2=$(lastsock)
expect "two git roots -> two sockets" [ -n "$s1" -a -n "$s2" -a "$s1" != "$s2" ]
expect "socket name is nvim-mux-<12 hex>.sock" rx "${s1:t}" '^nvim-mux-[0-9a-f]{12}\.sock$'
run $T/repo1/sub/deep; expect "subdirectory -> the root's socket" [ "$(lastsock)" = "$s1" ]
run $T/link1/sub;      expect "symlinked path -> same socket as the real path" [ "$(lastsock)" = "$s1" ]
run $T/plain; sp=$(lastsock)
expect "plain dir gets its own socket" [ -n "$sp" -a "$sp" != "$s1" -a "$sp" != "$s2" ]
run $T/linkp; expect "symlinked non-git dir -> same socket as the real path" [ "$(lastsock)" = "$sp" ]
expect "plain dir, reattach -> same socket" [ "$(run $T/plain; lastsock)" = "$sp" ]

# -n NAME
reset
run $T/repo1 -n foo; n1=$(lastsock)
run $T/plain -n foo; n2=$(lastsock)
expect "-n foo -> same socket from two directories" [ "$n1" = "$n2" -a "${n1:t}" = nvim-mux-foo.sock ]
expect "-n foo differs from the project socket" [ "$n1" != "$s1" ]
for bad_name in 'a/b' '' "$(printf 'a%.0s' {1..33})" 'a b' 'é' 'a.b' '..'; do
  reset; run $T/plain -n "$bad_name"
  expect "-n '$bad_name' rejected, nothing touched" [ $rc -ne 0 -a ! -s $LOG -a -z "$(print -l $XDG_RUNTIME_DIR/*(N))" ]
done
reset; run $T/plain -n "$(printf 'a%.0s' {1..32})"
expect "32-char name accepted" [ $rc -eq 0 ] && has_sock
reset; run $T/plain -n A_b-9
expect "name with _ - digits accepted" [ $rc -eq 0 ] && has_sock
reset; run $T/plain -n
expect "-n without value rejected" [ $rc -ne 0 -a ! -s $LOG ]
reset; run $T/plain badspec
expect "bad SPEC rejected" [ $rc -ne 0 -a ! -s $LOG ]
reset; run $T/plain -n foo cov
expect "SPEC reaches Mux.open" grep -qF "Mux.open('$T/plain', 'cov')" $LOG

# the directory reaches Mux.open intact
reset
mkdir -p "$T/it's a dir" "$T/back\\slash"
run "$T/it's a dir" -n q
expect "quote and space: doubled quote in the vim string" grep -qF "Mux.open('$T/it''s a dir', '')" $LOG
run "$T/back\\slash" -n q
expect "backslash passes through" grep -qF "Mux.open('$T/back\\slash', '')" $LOG
mkdir -p "$T/nl
dir"
reset; run "$T/nl
dir" -n q
expect "newline in directory refused loudly" [ $rc -ne 0 -a -n "$err" -a ! -s $LOG ]

# inside a mux server: only open there, never attach; legacy name included
reset; : > $XDG_RUNTIME_DIR/nvim-mux-abc.sock
NVIM=$XDG_RUNTIME_DIR/nvim-mux-abc.sock run $T/plain c
expect "inside a mux server: opens there" grep -qF "OPEN $XDG_RUNTIME_DIR/nvim-mux-abc.sock" $LOG
expect "inside a mux server: no attach, no new server" [ -z "$(grep -E '^(UI|LISTEN)' $LOG)" ]
reset; : > $XDG_RUNTIME_DIR/nvim-mux.sock
NVIM=$XDG_RUNTIME_DIR/nvim-mux.sock run $T/plain
expect "inside the legacy server: opens there, silent" [ -z "$err" ] && grep -qF "OPEN $XDG_RUNTIME_DIR/nvim-mux.sock" $LOG && [ -z "$(grep -E '^(UI|LISTEN)' $LOG)" ]
reset; : > $XDG_RUNTIME_DIR/nvim-mux-abc.sock
NVIM=/elsewhere/nvim.sock run $T/plain
expect "inside another nvim: attaches normally" has_sock

# legacy server alive: one notice, nothing orphaned silently
reset
run $T/plain; expect "no legacy server: no notice" [ -z "$err" ]
: > $XDG_RUNTIME_DIR/nvim-mux.sock
run $T/plain
expect "live legacy socket: one notice with attach and close" [ "$(print -r -- "$err" | wc -l)" = 1 ] && [[ "$err" == *"$XDG_RUNTIME_DIR/nvim-mux.sock"*"--remote-ui"*"qa!"* ]]
expect "legacy socket is left alone" [ -e $XDG_RUNTIME_DIR/nvim-mux.sock ]
expect "launcher still attaches to the project server" has_sock

# stale config prompt, per server
reset
run $T/repo1; s1=$(lastsock); run $T/repo2; s2=$(lastsock)
: > $s1.stale
: > $LOG; out=$(cd $T/repo1 && print n | dev 2>$T/err); rc=$?
expect "stale server, answer n: refused, no attach" [ $rc -ne 0 -a -z "$(lastsock)" ] && grep -q "old config" $T/err
: > $LOG; out=$(cd $T/repo1 && print y | dev 2>$T/err); rc=$?
expect "stale server, answer y: attaches" [ $rc -eq 0 -a "$(lastsock)" = "$s1" ]
run $T/repo2
expect "other server not stale: no prompt" [ $rc -eq 0 -a -z "$err" -a "$(lastsock)" = "$s2" ]

# path length
reset
XDG_RUNTIME_DIR=$T/$(printf 'r%.0s' {1..120}) run $T/plain
expect "socket path over 107 characters refused" [ $rc -ne 0 -a ! -s $LOG ]

# no client has a terminal on stdin or stderr (here: a file stands in for the terminal)
reset; : > $FDLOG; : > $T/tty
run $T/plain; run $T/plain
(cd $T/plain && dev <$T/tty 2>$T/tty >/dev/null)
fds_clean() { [[ -s $FDLOG ]] && ! grep -qv '^FD /dev/null ' $FDLOG && ! grep -q " $T/tty\$" $FDLOG }
expect "every client: stdin /dev/null, stderr not the caller's" fds_clean

(( fail )) && { print "check-dev: FAILED"; exit 1 }
print "check-dev: all ok"
