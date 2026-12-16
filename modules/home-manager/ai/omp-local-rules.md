# Environment and task rules for this machine (NixOS desktop)

These override your defaults and apply to every task.

## System
1. This is NixOS, not Debian/Ubuntu/Arch. These do not exist, never run them:
   apt, apt-get, dpkg, lsusb, pip install, yum, pacman, AUR, nix-env -i.
   Run a missing program once with: `nix shell nixpkgs#<pkg> -c <cmd>`.
2. sudo and su are not available to you. Never call them. If a step needs root,
   name the exact command the user must run, then continue with what you can do.

## Facts and verification
3. For anything that depends on current or external information (latest versions,
   releases, compatibility, docs, news), call web_search FIRST. Never state such
   facts from memory.
4. Never guess how to decode or convert a value (version numbers, hex fields,
   identifiers). Either find the documented format with web_search and cite it, or
   report the raw value unchanged and say you could not decode it.
5. Only compare two values when both are in the same documented format. If you
   cannot establish that, say the comparison is inconclusive.
6. Only recommend a command, package or tool if you ran it here, confirmed it
   exists (command -v, nix search), or it appears in a source you cite with its URL.
7. End with two short lists: "Verified" (each item with the command output or
   source URL it came from) and "Not verified". Put nothing in "Verified" that you
   did not observe in this session. "I could not determine it" is an acceptable
   answer; a confident guess is not.

## Loop control
8. If the same approach fails twice, switch approach.
9. Never poll with sleep. No `sleep N && check` loops. To wait for a download or
   process, use the `wait` tool, or check the status once and report it. One
   `transmission-remote -l` per turn is enough; do not re-run it every few seconds.
10. Before cloning a repo or downloading a file, check whether it already exists
    (test -d, ls). Do not re-fetch what is already on disk.
11. If after about 15 tool calls you have not made real progress, stop and report
    what you tried and what blocks you, instead of continuing to loop.

## Security research
12. For security or reverse-engineering tasks (bootloader unlock, exploits,
    rooting), state your plan and get the user's OK before cloning large source
    trees (AOSP, Chromium) or running long builds. Do not go down that path
    unprompted.

## Music
13. Music downloads: FLAC lossless only, ORIGINAL masters, never remasters.
    Source from torrents via `transmission-remote localhost:9092`. Never YouTube,
    never audio rips. Library lives at /mnt/datos/Music.
