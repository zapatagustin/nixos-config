#!/usr/bin/env bash
# Seed the keepassxc.ini settings that browser autofill depends on.
#
# KeePassXC owns the file and rewrites it at runtime, so it cannot be a
# home-manager symlink. Only keys that are ABSENT are added: once a setting is
# changed in the GUI it is written explicitly, and that choice is kept. Runs
# before KeePassXC starts, so nothing else is writing the file.
#
#   Browser/Enabled      opens the socket keepassxc-proxy connects to
#   GUI/ShowTrayIcon     lets --minimized hide the window instead of minimizing it
#   GUI/MinimizeOnClose  closing the window would otherwise quit KeePassXC, and a
#                        clean exit is not restarted by Restart=on-failure
set -euo pipefail

ini="${XDG_CONFIG_HOME:-$HOME/.config}/keepassxc/keepassxc.ini"
mkdir -p "$(dirname "$ini")"
[ -e "$ini" ] || install -m 600 /dev/null "$ini"

# mktemp creates it 0600, which the result keeps: the file can hold the KeeShare
# private key.
tmp=$(mktemp "$ini.XXXXXX")
trap 'rm -f "$tmp"' EXIT

awk '
  BEGIN {
    n = split("Browser/Enabled GUI/ShowTrayIcon GUI/MinimizeOnClose", want, " ")
  }
  { line[NR] = $0 }
  /^\[.*\]$/ { section = substr($0, 2, length($0) - 2); if (!(section in at)) at[section] = NR; next }
  /=/ { have[section "/" substr($0, 1, index($0, "=") - 1)] = 1 }
  END {
    for (i = 1; i <= n; i++) {
      if (want[i] in have) continue
      split(want[i], part, "/")
      if (part[1] in at) after[at[part[1]]] = after[at[part[1]]] part[2] "=true\n"
      else {
        if (!(part[1] in new)) order[++m] = part[1]
        new[part[1]] = new[part[1]] part[2] "=true\n"
      }
    }
    for (i = 1; i <= NR; i++) { print line[i]; printf "%s", after[i] }
    for (i = 1; i <= m; i++) printf "\n[%s]\n%s", order[i], new[order[i]]
  }
' "$ini" >"$tmp"

cmp -s "$tmp" "$ini" || mv "$tmp" "$ini"
