# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Multi-host NixOS flake: `surface` (work laptop, docks to external monitors), `thinkpad` (nomad laptop, never docks) and `desktop` (Ryzen 5 5600G + RX 6700 tower; gaming, LAN services, remote builder for the NAS; prepared for its migration off CachyOS). Per host, user and hostname equal the host name. CachyOS kernel on the laptops (`desktop` pins the prebuilt `linuxPackages_cachyos-eac-bin`: chaotic's cachyos 7.3 LLVM/LTO build failed its GPU init, and stock 7.3.9 blocks HDMI FreeSync on its monitor — see the notes in `hosts/desktop/default.nix`), Home Manager as a NixOS module. The laptops run Hyprland (Wayland compositor, uwsm-managed) with a custom quickshell bar and no full DE. `desktop` runs KDE Plasma 6 only (SDDM, Wayland): `programs.hyprland` and greetd are force-disabled there, and the shared HM hyprland user units stay inert because they condition on `XDG_CURRENT_DESKTOP=Hyprland` (`hosts/desktop/default.nix`). Its global shortcuts mirror the Hyprland binds by hand in `hosts/desktop/plasma-shortcuts.nix`: change a bind in both places. Flatpak is enabled on every host via nix-flatpak (`default.nix` declares `services.flatpak.packages`, installed from Flathub by `flatpak-managed-install.service`). `services.gaming` (Steam) is enabled on `desktop` and `thinkpad`, not on `surface` or `mono-os`; the `services.{immich,jellyfin}-podman` container modules are enabled on `desktop` only. Pi-hole + dnscrypt-proxy belong on the `nas` host; on `desktop` they are disabled until `nas` is deployed (a non-always-on tower as the tailnet's only nameserver took DNS down on every device), so the tailnet currently has no sinkhole.

## Commands

```sh
nix flake check                              # eval-check the flake
nix fmt                                       # format (nixpkgs-fmt, the flake formatter)
sudo nixos-rebuild switch --flake .#thinkpad  # build + activate
sudo nixos-rebuild build  --flake .#thinkpad  # build only, no activation
nh os switch .                                # nh wrapper (installed), nicer build output
nixos-update                                  # update inputs: preview (versions, size, time), confirm, switch
nh os boot .                                  # activate on next boot only
nix build .#mono_os-iso                       # offline installer ISO (README, "Installer ISO")
```

There are no unit tests. Validation is `nix flake check` + a build.

`nix flake check` runs twenty checks (`checks.x86_64-linux`): five on the generated
output (`hyprland-lua-{surface,thinkpad,desktop}` via the real `--verify-config`,
`quickshell-bar-qmllint`, `quickshell-bar-qmldir`), five on the source
(`nixpkgs-fmt`, `statix`, `deadnix`, `hypr-scripts-shellcheck`, `repo-lint`) and
ten behavioural (`get-binds-transform`, `brightness-exponent-{surface,thinkpad}`,
`nvim-which-key-langmap`: physical Dvorak keys through which-key on the built nvim; `dev-launcher`: the zsh `dev` launcher against a stub nvim;
`nvim-sessions`: the dev session list and switcher against real headless servers;
`nvim-mux`: the multiplexer, its panels and tabline, against real terminal jobs;
`nvim-follows-background`: the desktop's light/dark switch on its built nvim;
`dither-sync`: the service behind that switch, against a stub portal and real processes;
`keepassxc-defaults`: the settings seeded into KeePassXC's own file, without overwriting a choice made in its GUI).
Each was verified to actually FAIL when its target breaks — a gate that cannot
fail is worse than no gate. The laptops have one theme, `dither`, so there is no
per-theme check; only the `desktop` host adds a light variant (see `plasma-dither`).

`scripts/repo-lint.sh` covers what no off-the-shelf linter does, and every rule
is there because the repo already shipped that bug with a green check: an
orphaned `.nix` nobody imports, a `~/.config/hypr/*.sh` referenced but never
deployed, and a host-name literal inside a shared home-manager module.

Optional, once per clone — same checks on staged files, in milliseconds:

```sh
git config core.hooksPath scripts/hooks   # enables scripts/hooks/pre-commit
```

The hook deliberately skips `nix flake check` (minutes) and warns instead of
blocking when the linters aren't installed yet. `--no-verify` bypasses it.
`hardware-configuration.nix` is excluded from every source gate: it is generated
and overwritten, so holding it to repo rules would break the build on the next
hardware change. `statix.toml` disables only `repeated_keys`, with the reasoning
in the file.

## Architecture

Import tree, not a flat config. Each `.nix` is imported by its parent — adding a file does nothing until you wire it into the parent's `imports`.

```
flake.nix                      # mkHost builds nixosConfigurations.{surface,thinkpad,desktop,mono-os}
  → hosts/${host}/default.nix  # per-host: imports configuration.nix, sets myDesktop.multiMonitor (surface=true)
    → configuration.nix        # users, imports ./hardware-configuration.nix (in repo, git-tracked)
      → default.nix            # ssh, fonts, printing, kernel
        → modules/modules.nix  # imports the system modules below
        → hosts/host.nix       # nix settings, programs, gc, firewall, stateVersion
  + home-manager module → modules/home-manager/home.nix
```

- **`mono-os`** (`hosts/mono-os`) is not a machine: it is the generic host the `mono_os` installer ISO (`iso.nix`, `install.sh`) puts on new hardware. `mono_os` is only the display name: a host cannot be called that, because NixOS accepts the underscore but systemd drops it at runtime (`monoos`), and `nh` then looks for a flake output that does not exist. Its toplevel is prebuilt into the ISO, so nothing in it may depend on the target: filesystems go by label, and its `hardware-configuration.nix` is hand-written, never regenerated. The ISO is a separate minimal live system.
- **System modules** live under `modules/` and are wired via `modules/modules.nix` (boot, containers, dev, hardware, networking/wifi, gaming, performance, theme/stylix, wm/hyprland). `secrets/sops.nix` is active (declares SOPS-backed secrets — `secrets.yaml` exists in the repo).
- **Home Manager** is wired via `flake.nix` (`mkHost`) per host. Its root is `modules/home-manager/home.nix`, which imports `shells/`, `terminals/`, `editors/neovim`, `editors/emacs`, `wm/hyprland`, `ai/`, plus `inputs.ecomono.homeModules.default`. `options.nix` declares `myDesktop.multiMonitor.enable`, read by the hyprland module.
- **emacs** (`modules/home-manager/editors/emacs`) is Doom Emacs built by the `nix-doom-emacs-unstraightened` home-manager module: `programs.doom-emacs` with `doomDir = ./doom`. Nix resolves doom's whole package set, so there is no straight.el, no `~/.config/emacs/.local`, and **no `doom sync`** — editing `doom/*.el` needs a rebuild. Do not also enable `programs.emacs`; double-wrapping the already-wrapped doom emacs breaks `load-path` non-interactively.
- **neovim** (`modules/home-manager/editors/neovim`) is Nix-managed: `programs.neovim` with nixpkgs plugins and LSP servers on PATH (no Mason). The per-plugin lua lives inline plus `lua/*.lua` files loaded via `initLua`/`fileContents`.
- **Hyprland HM module** (`modules/home-manager/wm/hyprland`) deploys the `quickshell/` bar config (only `bar/` is actually run, via the `quickshell.service` user unit) and `scripts/`. The monitor-watcher unit + per-monitor/group scripts are gated behind `myDesktop.multiMonitor.enable` (surface only).
- **Plasma theme** (`hosts/desktop/plasma-dither`, desktop only): `theme.nix` builds two global themes, `dither-dark` and `dither-light` (colour schemes, one Aurorae QML decoration, one Plasma Style, an icon theme each, a wallpaper with a light and a dark image), and Plasma does the switching. `icons.nix` copies ALL of Breeze and lists its own directories first: a partial theme that only `Inherits` breaks unrelated icons, because KDE shortens a missing name within one theme before trying the next. Applications get line icons from Arcticons (two pinned sources) or a glyph drawn there, and `recolor.py` turns every other fixed colour into the palette's tones; a newly installed program whose icon name is in neither keeps its own icon until it is added to `aliases`. `applets.nix` patches the pager (kara) and repackages Plasma's clock from source under its own id. `apps.nix` makes foot, neovim, Zen and GTK follow it live through the `dither-sync` user service, which listens to the portal's `color-scheme`. stylix still renders one scheme, the dark one; the light palette is `modules/theme/dither-light.yaml`, and everything else (zellij, starship, bat, emacs, zed, omp, Claude Code) stays dark. The theme, panel and wallpaper are applied once by `dither-setup` (stamp in `~/.local/state/dither`; bump its name when `panel.js` changes, or it never runs again), because Plasma owns that state: do not put colour scheme, decoration or Plasma Style in `qt.kde.settings`, every activation would undo the user's choice.
- **AI agent stack**: sourced from the external `ecomono` flake input (`github:zapatagustin/ecomono`), imported as `inputs.ecomono.homeModules.default` in `home.nix`. It owns the Claude Code + opencode declarative config (CLAUDE.md, hooks, agents, commands, skills). The `gentle-ai` binary was retired (see ecomono's NOTICE.md); its skill-registry job moved to `claude/hooks/ecomono-skill-registry.js`. `modules/home-manager/ai/` is now only `home.packages` (the sops-wrapped `omp`) and the omp/Claude Code theming; opencode is not installed (`programs.opencode.enable = lib.mkForce false` overrides ecomono). The local `claude-code/` and `opencode/` module trees were a second, silently-drifting copy of that flake and were deleted in `eacf9e6` — do not recreate them; edit the `ecomono` repo instead.

`hardware-configuration.nix` is copied into the repo (git-tracked) and imported via a relative path, so rebuilds work without `--impure`. If hardware changes, regenerate it (`nixos-generate-config --show-hardware-config`) and overwrite the repo copy.

## Inputs

`nixpkgs` (unstable), `home-manager`, `chaotic` (chaotic-cx/nyx — provides CachyOS packages), `zen-browser`, `stylix` (theming), `sops-nix` (secrets), `ecomono` (AI agent config), `nix-doom-emacs-unstraightened` (Doom Emacs package set), `nix-index-database`.

`zen-browser` is a flake input because there is genuinely no `zen-browser` package
in nixpkgs — verified absent in nixos-unstable, nixos-unstable-small and
nixos-25.11. search.nixos.org shows it under its **Flakes** tab (indexing
`zen-browser-flake`), not Packages; that is the same flake this input points at,
so don't "simplify" it to `pkgs.zen-browser`.

Every input except `chaotic`'s siblings follows the root `nixpkgs`, and `chaotic`
now follows both `nixpkgs` and `home-manager`. The one deliberate exception is
`nix-doom-emacs-unstraightened`, which sets `inputs.nixpkgs.follows = ""`: its
home-manager module builds against the consuming config's `pkgs`, so its own
nixpkgs would only ever feed its checks and devShell. Dropping the input entirely
beats deduplicating it. The lockfile therefore holds one system nixpkgs, plus
one omp-only nixpkgs: `oh-my-pi` is pinned to a release tag and deliberately
does NOT follow root `nixpkgs`, because nothing caches omp and following made
every nixpkgs bump recompile it (Rust + bun) locally. Bump it by editing the tag
in `flake.nix`; `nix flake update` never moves it. Before that, chaotic tracked nixos-unstable independently and merely
happened to match — a partial `nix flake update` would have pulled a second full
nixpkgs into the closure.

`inputs` is threaded through via `specialArgs`/`extraSpecialArgs`, so modules can take `inputs` as an arg (e.g. `inputs.zen-browser.packages...` in `home.nix`). Alongside it, `hostname`, `username` and `flakePath` are threaded into **both** layers — use `flakePath` instead of hardcoding a repo path, since the same HM files are evaluated for both hosts.

## Conventions

- Two git identities exist: flake commits use `zapatagustin`; the HM `programs.git` block sets `zapatagustin4@gmail.com` for the built system.
- Disabled-not-deleted: dead config is left in place with a `# disabled until ...` comment rather than removed. Follow that pattern.
- `stateVersion` is `26.05` in both system and HM — don't bump casually.
- Agent skills live in the `ecomono` flake, not here. It carries its own `check-persona-drift.sh` / `check-gate-drift.sh` for the claude/opencode copies, so there is nothing to mirror in this repo.
