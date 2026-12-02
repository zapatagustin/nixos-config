# Check of the `dev` launcher (dev.zsh) against a stub nvim, no real server.
#   zsh modules/home-manager/shells/zsh/check-dev.zsh [path/to/dev.zsh]
# The stub: `--listen S` creates socket file S (a live server), `--server S` answers
# while S is a socket, and every call is logged to $LOG. Markers next to S change
# that: S.dead (refused, as a stale socket), S.busy (takes the connection, never
# answers), S.initbusy (answers all but the Mux.init probe); in $T: fail-start
# (dies at once), slow-start (listens after 0.3 s), slower-start (after 5.5 s),
# hang-start (listens, never answers, stays 20 s), stay-start (stays 30 s after
# listening, as a server does).
emulate -L zsh

src=${1:-${0:A:h}/dev.zsh}
T=$(mktemp -d) && T=${T:A}
trap 'rm -rf "$T"' EXIT
export T FDLOG=$T/fds HOME=$T/home XDG_RUNTIME_DIR=$T/run XDG_CONFIG_HOME=$T/cfg LOG=$T/log
mkdir -p $HOME $XDG_RUNTIME_DIR $XDG_CONFIG_HOME/nvim $T/bin
: > $XDG_CONFIG_HOME/nvim/init.lua
: > $LOG
unset NVIM
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

cat > $T/bin/nvim <<'STUB'
#!/bin/sh
# argv: --server S --remote-expr X | --server S --remote-ui | --headless --listen S ...
case "$1" in
  --headless)
    shift 2
    [ -e "$T/fail-start" ] && { echo boom >&2; exit 1; }
    [ -e "$T/slow-start" ] && sleep 0.3
    [ -e "$T/slower-start" ] && sleep 5.5
    rm -f "$1.dead" "$1.busy" # a new server, not the one that was there
    zsh -fc 'zmodload zsh/net/socket && zsocket -l -- "$1"' _ "$1"
    echo "LISTEN $1" >> "$LOG"
    [ -e "$T/hang-start" ] && { : > "$1.busy"; sleep 20; }
    [ -e "$T/stay-start" ] && sleep 30 ;;
  --server)
    s=$2
    if [ ! -S "$s" ] || [ -e "$s.dead" ]; then
      echo "E247: Failed to connect to '$s': connection refused. Send expression failed."
      exit 2
    fi
    case "$3" in
      --remote-ui) echo "UI $s" >> "$LOG" ;;
      --remote-expr)
        echo "RPC $s" >> "$LOG"
        [ -e "$s.busy" ] && exec sleep 10
        # Where the client's stdin and stderr point (a terminal there costs 1 s).
        echo "FD $(readlink /proc/$$/fd/0) $(readlink /proc/$$/fd/2)" >> "$FDLOG"
        case "$4" in
          1) ;;
          *Mux.init*) [ -e "$s.initbusy" ] && exec sleep 10
            if [ -e "$s.stale" ]; then echo /old/init.lua; else echo "$XDG_CONFIG_HOME/nvim/init.lua"; fi ;;
          *) printf 'OPEN %s %s\n' "$s" "$4" >> "$LOG" ;;
        esac ;;
    esac ;;
esac
STUB
chmod +x $T/bin/nvim
export PATH=$T/bin:$PATH

source $src
zmodload zsh/datetime zsh/zselect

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
reset() { rm -f $XDG_RUNTIME_DIR/*(N) $T/*-start(N) }
# A socket file, as a live server leaves it (the stub answers on it).
mksock() { zsh -fc 'zmodload zsh/net/socket && zsocket -l -- "$1"' _ "$1" }
# A file of another user: the store is root's.
foreign=${commands[zsh]:A}
# A process that has exited (a zombie too: nobody may reap it in the sandbox).
gone() { [[ ! -e /proc/$1 || "$(</proc/$1/stat)" == *") Z "* ]] }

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
expect "-n foo -> same socket from two directories" [ "$n1" = "$n2" -a "${n1:t}" = nvim-mux-n.foo.sock ]
expect "-n foo differs from the project socket" [ "$n1" != "$s1" ]
run $T/plain -n ${${s1:t}[10,21]}
expect "-n with a project's id does not take its socket" eval '[ $rc -eq 0 -a -n "$(lastsock)" -a "$(lastsock)" != "$s1" ]'
for bad_name in 'a/b' '' "$(printf 'a%.0s' {1..33})" 'a b' 'é' 'a.b' '..'; do
  reset; run $T/plain -n "$bad_name"
  expect "-n '$bad_name' rejected, nothing touched" [ $rc -ne 0 -a ! -s $LOG -a -z "$(print -l $XDG_RUNTIME_DIR/*(N))" ]
done
reset; run $T/plain -n "$(printf 'a%.0s' {1..32})"
expect "32-char name accepted" eval '[ $rc -eq 0 ] && has_sock'
reset; run $T/plain -n A_b-9
expect "name with _ - digits accepted" eval '[ $rc -eq 0 ] && has_sock'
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
reset; mksock $XDG_RUNTIME_DIR/nvim-mux-abc.sock
NVIM=$XDG_RUNTIME_DIR/nvim-mux-abc.sock run $T/plain c
expect "inside a mux server: opens there" grep -qF "OPEN $XDG_RUNTIME_DIR/nvim-mux-abc.sock" $LOG
expect "inside a mux server: no attach, no new server" [ -z "$(grep -E '^(UI|LISTEN)' $LOG)" ]
reset; mksock $XDG_RUNTIME_DIR/nvim-mux.sock
NVIM=$XDG_RUNTIME_DIR/nvim-mux.sock run $T/plain
expect "inside the legacy server: opens there, silent" eval '[ -z "$err" ] && grep -qF "OPEN $XDG_RUNTIME_DIR/nvim-mux.sock" $LOG && [ -z "$(grep -E "^(UI|LISTEN)" $LOG)" ]'
reset; ln -s $foreign $XDG_RUNTIME_DIR/nvim-mux-abc.sock
NVIM=$XDG_RUNTIME_DIR/nvim-mux-abc.sock run $T/plain
expect "inside another user's socket: refused, not called" eval '[ $rc -ne 0 -a ! -s $LOG ] && [[ $err == *"another user"* ]]'
reset; mksock $XDG_RUNTIME_DIR/nvim-mux-abc.sock
NVIM=/elsewhere/nvim.sock run $T/plain
expect "inside another nvim: attaches normally" has_sock

# legacy server alive: one notice, nothing orphaned silently
reset
run $T/plain; expect "no legacy server: no notice" [ -z "$err" ]
mksock $XDG_RUNTIME_DIR/nvim-mux.sock
run $T/plain
expect "live legacy socket: one notice with attach and close" eval '[ "$(print -r -- "$err" | wc -l)" = 1 ] && [[ "$err" == *"$XDG_RUNTIME_DIR/nvim-mux.sock"*"--remote-ui"*"qa!"* ]]'
expect "legacy socket is left alone" [ -e $XDG_RUNTIME_DIR/nvim-mux.sock ]
expect "launcher still attaches to the project server" has_sock

# stale config prompt, per server
reset
run $T/repo1; s1=$(lastsock); run $T/repo2; s2=$(lastsock)
: > $s1.stale
: > $LOG; out=$(cd $T/repo1 && print n | dev 2>$T/err); rc=$?
expect "stale server, answer n: refused, no attach" eval '[ $rc -ne 0 -a -z "$(lastsock)" ] && grep -q "old config" $T/err'
: > $LOG; out=$(cd $T/repo1 && print y | dev 2>$T/err); rc=$?
expect "stale server, answer y: asked, attaches" eval '[ $rc -eq 0 -a "$(lastsock)" = "$s1" ] && grep -q "old config" $T/err'
run $T/repo2
expect "other server not stale: no prompt" [ $rc -eq 0 -a -z "$err" -a "$(lastsock)" = "$s2" ]
# a config probe that is not answered stops dev: no prompt, nothing opened
: > $s1.initbusy
: > $LOG; out=$(cd $T/repo1 && print y | dev 2>$T/err); rc=$?; err=$(<$T/err)
expect "config probe not answered: refused, no prompt, no attach" eval '[ $rc -ne 0 -a -z "$(lastsock)" ] && ! grep -q "^OPEN" $LOG && [[ $err == *"server not answering"* && $err != *"old config"* ]]'
rm $s1.initbusy

# busy is not dead: a server that takes the connection but does not answer keeps
# its socket, gets no second server, and the shell is not held past the probe
reset
run $T/repo1; s1=$(lastsock)
: > $s1.busy
SECONDS=0; run $T/repo1; t=$SECONDS
expect "busy server: refused, no new server, no attach" eval '[ $rc -ne 0 -a -S $s1 -a -z "$(grep -E "^(UI|LISTEN)" $LOG)" ] && [[ $err == *"server busy, try again"* ]]'
expect "busy server: answered within the probe's bound" [ ${t%.*} -lt 5 ]
rm $s1.busy; : > $s1.dead
run $T/repo1
expect "refused (stale) socket: replaced by a new server" eval '[ $rc -eq 0 ] && grep -q "^LISTEN $s1\$" $LOG && has_sock'
rm -f $s1.dead $s1; : > $s1
run $T/repo1
expect "not a socket: replaced by a new server" eval '[ $rc -eq 0 -a -S $s1 ] && grep -q "^LISTEN $s1\$" $LOG'
reset; mksock $XDG_RUNTIME_DIR/nvim-mux.sock; : > $XDG_RUNTIME_DIR/nvim-mux.sock.busy
SECONDS=0; run $T/plain; t=$SECONDS
expect "busy legacy server: still one notice, bounded" eval '[ $rc -eq 0 -a ${t%.*} -lt 5 ] && [[ $err == *"old server"* ]] && has_sock'

# another user's socket is never probed, removed or attached
reset; ln -s $foreign $s1
run $T/repo1
expect "another user's project socket: refused, untouched" eval '[ $rc -ne 0 -a -L $s1 -a ! -s $LOG ] && [[ $err == *"another user"* ]]'
reset; ln -s $foreign $XDG_RUNTIME_DIR/nvim-mux.sock
run $T/plain
expect "another user's legacy socket: no probe, no notice" eval '[ -z "$err" ] && ! grep -q "^RPC $XDG_RUNTIME_DIR/nvim-mux.sock\$" $LOG && has_sock'

# no runtime dir of this user: refused, no /tmp fallback
reset
for rt in '' $T/nodir $foreign:h; do
  XDG_RUNTIME_DIR=$rt run $T/plain
  expect "XDG_RUNTIME_DIR '$rt': refused, nothing touched" eval '[ $rc -ne 0 -a ! -s $LOG ] && [[ $err == *XDG_RUNTIME_DIR* ]]'
done
(unset XDG_RUNTIME_DIR; run $T/plain; [ $rc -ne 0 -a ! -s $LOG ]) && ok "XDG_RUNTIME_DIR unset: refused" || bad "XDG_RUNTIME_DIR unset: refused"

# two dev at once for one project: one server, both attached to it
reset; : > $T/slow-start; : > $LOG
(cd $T/repo1 && dev </dev/null >/dev/null 2>&1) &
(cd $T/repo1 && dev </dev/null >/dev/null 2>&1) &
wait
expect "two starts at once: one server" [ "$(grep -c '^LISTEN ' $LOG)" = 1 ]
expect "two starts at once: both attached to it" [ "$(grep -c "^UI $s1\$" $LOG)" = 2 ]

# a server that does not start: its output in the log, said so, nothing left running
reset; : > $T/fail-start
t=$EPOCHREALTIME; run $T/repo1; t=$(( EPOCHREALTIME - t ))
log=$HOME/.local/state/nvim-mux/${${s1:t}[10,21]}.log
expect "failed start: refused, names the log" eval '[ $rc -ne 0 ] && ! has_sock && [[ $err == *"server did not start, see $log"* ]]'
expect "failed start: said as soon as the server has exited" eval '(( t < 3 ))'
expect "failed start: the server's output is in the log" grep -qx boom $log
reset; : > $T/slower-start
run $T/repo1
expect "slow start (5.5 s): waited for, attached" eval '[ $rc -eq 0 ] && has_sock'
reset; : > $T/hang-start
run $T/repo1
pid=$(<${log%.log}.pid)
expect "start that never answers: refused, its process stopped" eval '[ $rc -ne 0 ] && [[ $err == *"server did not start"* ]] && gone $pid'

# a start interrupted (Ctrl-C) in an interactive shell leaves no lock in it:
# the next start, from anywhere, takes the lock at once
reset; : > $T/hang-start; : > $LOG; mkfifo $T/in
setsid zsh -fi <$T/in >$T/iout 2>&1 & ish=$!
exec {w}>$T/in
print -ru $w "source ${(q)src}; cd $T/repo1 && dev"
for i in {1..250}; do grep -q '^LISTEN ' $LOG && break; zselect -t 2; done
kill -INT -$ish
lock=${s1%.sock}.lock held=1
for i in {1..100}; do flock -n $lock true && { held=0; break }; zselect -t 2; done
expect "interrupted start: the lock is free at once, the shell still runs" eval '[ $held -eq 0 ] && kill -0 $ish'
exec {w}>&-; wait $ish; rm -f $T/in

# a start interrupted before its server answers stops that server: a retry
# finds nothing there and leaves exactly one server for the socket
# The pids of the processes started as the server of socket $1.
servers() { local p c; for p in /proc/<->(N); do c=$(<$p/cmdline) 2>/dev/null; [[ ${c//$'\0'/ } == *" --listen $1 "* ]] && print ${p:t}; done }
reset; : > $T/slower-start; : > $T/stay-start; : > $LOG; mkfifo $T/in
setsid zsh -fi <$T/in >$T/iout 2>&1 & ish=$!
exec {w}>$T/in
print -ru $w "source ${(q)src}; cd $T/repo1 && dev"
first=
for i in {1..250}; do first=$(_dev_pid $s1 ${log%.log}.pid) && break; zselect -t 2; done
kill -INT -$ish
for i in {1..100}; do [[ -n $first ]] && gone $first && break; zselect -t 2; done
rm $T/slower-start
run $T/repo1
expect "interrupted start: its server stopped, a retry runs exactly one" eval '[ -n "$first" ] && gone $first && [ $rc -eq 0 -a "$(servers $s1 | wc -l)" = 1 ]'
kill $(servers $s1) 2>/dev/null
exec {w}>&-; wait $ish; rm -f $T/in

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

# The kernel pads the inode to 5 columns: a listening socket with a small one
# is still listening. The table is the optional second argument.
pad=$T/unix-padded
print -r -- "0000000000000000: 00000002 00000000 00010000 0001 01   123 /x/s.sock" >$pad
expect "padded inode: listening" _dev_listening /x/s.sock $pad
expect "padded inode: another path does not match" eval '! _dev_listening /x/other.sock $pad'

(( fail )) && { print "check-dev: FAILED"; exit 1 }
print "check-dev: all ok"
