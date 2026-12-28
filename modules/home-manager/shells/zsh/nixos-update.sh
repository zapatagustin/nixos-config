# nixos-update: `pacman -Syu` for this flake. Resolves the new inputs, shows what
# would change against the RUNNING system, how much it downloads and roughly how
# long that takes, then asks. flake.lock is only replaced after a yes.
# FLAKE and HOST come from zsh.nix (runtimeEnv).
#   nixos-update              your packages, one line each
#   nixos-update -v           every package in the closure
#   nixos-update --self-test  check the version parser

# store paths (or .drv) on stdin -> sorted "name<TAB>version". Names without a
# version (units, config files) are dropped, output suffixes (-bin, -man) stripped.
versions() {
  sed -E 's|.*/[a-z0-9]{32}-||; s|\.drv$||' |
    awk '/\.(tar|tgz|zip|patch|diff|gem|crate|conf|service|sh|deb|rpm|whl)(\.|$)/ { next }
      match($0, /-[0-9]/) {
      version = substr($0, RSTART + 1)
      sub(/(-[a-z]+)+$/, "", version) # output name
      print substr($0, 1, RSTART - 1) "\t" version }' |
    sort -u
}

# old.tsv new.tsv -> "name<TAB>old<TAB>new" for names in both with a version not
# already present. Several versions of one name are joined with commas.
changes() {
  awk -F'\t' '
    NR == FNR { old[$1] = old[$1] (old[$1] ? "," : "") $2; have[$1, $2] = 1; next }
    ($1 in old) && !(($1, $2) in have) { new[$1] = new[$1] (new[$1] ? "," : "") $2 }
    END { for (n in new) print n "\t" old[n] "\t" new[n] }' "$1" "$2" | sort
}

# sizes are printed as 4.3, which numfmt misreads under a decimal-comma locale
export LC_ALL=C.UTF-8

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [[ ${1:-} == --self-test ]]; then
  h=/nix/store/rh5imghldzza2sz7sb7ds03iksckndbc
  printf '%s\n' $h-foo-1.0 $h-gcc-14.1-lib $h-same-2 $h-glibc-2.44-79 $h-unit-a.service >"$tmp/a"
  printf '%s\n' $h-foo-1.1.drv $h-gcc-14.2-lib $h-same-2-man $h-glibc-2.44-94-bin $h-new-3 >"$tmp/b"
  versions <"$tmp/a" >"$tmp/old"
  versions <"$tmp/b" >"$tmp/new"
  diff <(printf 'foo\t1.0\t1.1\ngcc\t14.1\t14.2\nglibc\t2.44-79\t2.44-94\n') <(changes "$tmp/old" "$tmp/new")
  [[ $(numfmt --from=iec-i 4.3Gi) == 4617089844 ]]
  versions </dev/null # nothing to fetch must not trip pipefail
  echo "self-test ok"
  exit 0
fi

# Download speed in bytes/s, measured by fetching a sample of the real paths with
# the parallelism nix uses. Prints 0 when it cannot be measured.
probe_speed() {
  local cache=https://cache.nixos.org start end bytes
  shuf -n 60 "$tmp/fetch" | sed -E "s|.*/([a-z0-9]{32})-.*|url = \"$cache/\1.narinfo\"|" >"$tmp/infos"
  curl -sfZ --parallel-max 25 --max-time 5 -K "$tmp/infos" 2>/dev/null |
    sed -nE "s|^URL: (nar/.*)|url = \"$cache/\1\"\noutput = \"/dev/null\"|p" >"$tmp/nars" || true
  [[ -s $tmp/nars ]] || { echo 0; return; }
  start=$(date +%s%N)
  bytes=$(curl -sfZ --parallel-max 25 --max-time 6 -w '%{size_download}\n' -K "$tmp/nars" 2>/dev/null |
    awk '{ s += $1 } END { printf "%.0f", s }') || true
  end=$(date +%s%N)
  echo $((${bytes:-0} * 1000 / ((end - start) / 1000000 + 1)))
}

cd "$FLAKE" || exit
toplevel=".#nixosConfigurations.$HOST.config.system.build.toplevel"
lock=$tmp/flake.lock

echo ":: Resolving flake inputs..."
nix flake update --output-lock-file "$lock" 2>&1 | grep -v '^warning: Git tree' || true
[[ -s $lock ]] || { echo "flake update failed" >&2; exit 1; }

echo ":: Computing changes..."
if ! nix build --dry-run --no-write-lock-file --reference-lock-file "$lock" "$toplevel" 2>"$tmp/plan"; then
  cat "$tmp/plan" >&2
  exit 1
fi
new=$(nix eval --raw --no-write-lock-file --reference-lock-file "$lock" "$toplevel.outPath" 2>/dev/null)
if [[ $new == "$(readlink -f /run/current-system)" ]]; then
  echo "System is up to date, nothing to do."
  exit 0
fi

grep -E '^  /nix/store/.*\.drv$' "$tmp/plan" | tr -d ' ' >"$tmp/build" || true
grep -E '^  /nix/store/' "$tmp/plan" | grep -v '\.drv$' | tr -d ' ' >"$tmp/fetch" || true

nix-store -qR /run/current-system | versions >"$tmp/old"
cat "$tmp/fetch" "$tmp/build" | versions >"$tmp/new"
changes "$tmp/old" "$tmp/new" >"$tmp/changes"

# Packages on PATH: direct references of the system and user environments.
nix-store -q --references /run/current-system/sw "/etc/profiles/per-user/$USER" 2>/dev/null |
  versions | cut -f1 | sort -u >"$tmp/mine"
if [[ ${1:-} == -v ]]; then
  cp "$tmp/changes" "$tmp/shown"
else
  awk -F'\t' 'NR == FNR { m[$1]; next } $1 in m || $1 == "linux"' "$tmp/mine" "$tmp/changes" >"$tmp/shown"
fi

echo
if [[ -s $tmp/shown ]]; then
  column -t -s $'\t' -N Package,Old,New "$tmp/shown"
else
  echo "No version changes in your packages."
fi
total=$(wc -l <"$tmp/changes")
shown=$(wc -l <"$tmp/shown")
((total == shown)) || echo "... and $((total - shown)) dependencies (nixos-update -v lists them)"

# A derivation with a source is compiled here; the rest are config files, units
# and wrappers that take no noticeable time.
if [[ -s $tmp/build ]]; then
  xargs nix derivation show <"$tmp/build" 2>/dev/null |
    jq -r '(.derivations // .) | to_entries[] | .value
      | select((.env.src // .structuredAttrs.src // "") != "") | "/nix/store/" + ("0" * 32) + "-" + .name' |
    versions | tr '\t' ' '  >"$tmp/compile" || true
else
  : >"$tmp/compile"
fi

size=$(sed -nE 's/.*fetched \((.*) download, (.*) unpacked\).*/\1|\2/p' "$tmp/plan")
echo
if [[ -z $size ]]; then
  echo "Download size:   none"
else
  echo "Download size:   ${size%|*}"
  echo "Unpacked size:   ${size#*|}"
  bytes=$(numfmt --from=iec-i <<<"$(sed 's/ //; s/B$//' <<<"${size%|*}")")
  speed=$(probe_speed)
  if ((speed > 0)); then
    secs=$((bytes / speed))
    echo "Download time:   ~$((secs / 60 + 1)) min at $(numfmt --to=iec-i --suffix=B "$speed")/s"
  else
    echo "Download time:   unknown (could not measure the connection)"
  fi
fi
echo "Built locally:   $(wc -l <"$tmp/build") ($(wc -l <"$tmp/compile") from source, time not included above)"
sed 's/^/                 /' "$tmp/compile" | head -n 15
echo

read -rp ":: Proceed with the update? [y/N] " answer
[[ $answer == [yYsS]* ]] || { echo "Aborted, nothing changed."; exit 0; }
cp "$lock" flake.lock
nixos-rebuild switch --flake ".#$HOST" --ask-sudo-password
