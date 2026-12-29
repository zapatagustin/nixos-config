# The dither-sync service (apps.nix) against stubs of the portal, dconf and foot.
# What it guards: a foot without signal handlers must survive the switch, a running
# one must get the right signal, and losing the bus must end in a failure.
# Usage: check-sync.sh <built dither-sync script> <its state directory>
set -euo pipefail

work=$(mktemp -d)
mkdir "$work/bin" "$work/state"
# The script puts its own tools first on PATH: drop that line, the stubs go first.
sed -e '/^export PATH=/d' -e "s#$2#$work/state#g" "$1" > "$work/sync"

stub() { { echo "#!$BASH"; cat; } > "$work/bin/$1"; chmod +x "$work/bin/$1"; }
stub busctl <<EOF
echo '{"type":"v","data":[{"type":"u","data":'\$(cat "$work/value")'}]}'
EOF
stub dconf <<EOF
echo "\$2 \$3" >> "$work/dconf"
EOF
stub pgrep <<EOF
cat "$work/pids"
EOF
stub gdbus <<EOF
echo "The name org.freedesktop.portal.Desktop is owned by :1.5"
sleep 1
echo 2 > "$work/value"
echo "/org/freedesktop/portal/desktop: org.freedesktop.portal.Settings.SettingChanged ('org.freedesktop.appearance', 'color-scheme', <uint32 2>)"
EOF

echo 1 > "$work/value"
"$BASH" -c "trap 'echo dark >> $work/got' USR1; trap 'echo light >> $work/got' USR2
  touch $work/ready; while :; do sleep 0.1; done" &
running=$!
sleep 60 &
starting=$!
trap 'kill $running $starting 2>/dev/null || true' EXIT
echo "$running $starting" > "$work/pids"
until [ -e "$work/ready" ]; do sleep 0.1; done

rc=0
PATH="$work/bin:$PATH" "$BASH" "$work/sync" || rc=$?
sleep 0.5

fail() { echo "dither-sync: $1"; exit 1; }
[ "$rc" -ne 0 ] || fail "ended without an error when gdbus died"
kill -0 "$starting" 2>/dev/null || fail "killed a foot that has no signal handler"
[ "$(tr '\n' ' ' < "$work/got")" = "dark light " ] || fail "signals received: $(cat "$work/got")"
[ "$(cat "$work/state/foot.ini")" = "initial-color-theme=light" ] || fail "wrong state file"
grep -q "gtk-theme 'dither-light'" "$work/dconf" || fail "gtk-theme was not switched"
echo "dither-sync ok"
