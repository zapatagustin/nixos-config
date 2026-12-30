{
  description = "multi-host NixOS flake (surface + thinkpad + desktop + nas)";

  inputs = {
    # nixpkgs follows chaotic's pin rather than nixos-unstable directly. The
    # chaotic overlay instantiates its packages (incl. linux_cachyos) against
    # THIS nixpkgs, and nyx-cache only holds builds for the exact rev chaotic's
    # CI locked — any other rev changes the drv hashes and the kernel plus its
    # Rust toolchain (rustc, bindgen) compile from source locally. Tracking
    # chaotic's pin guarantees the cache hit; the cost is nixpkgs trailing
    # nixos-unstable by the few days between chaotic lock bumps. The lockfile
    # still holds exactly one nixpkgs.
    nixpkgs.follows = "chaotic/nixpkgs";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # chaotic (CachyOS packages, incl. the kernel). Its nixpkgs input is the
    # root nixpkgs (see above), so it must NOT follow anything here. Its
    # home-manager input only feeds chaotic's own homeManagerModules, which this
    # repo does not use (it takes chaotic.nixosModules.default).
    chaotic = {
      url = "github:chaotic-cx/nyx/nyxpkgs-unstable";
      inputs.home-manager.follows = "home-manager";
    };
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Claude Code + opencode config. Single source of truth: this flake used to
    # carry its own copy under modules/home-manager/{claude-code,opencode},
    # which drifted from it silently.
    ecomono = {
      url = "github:zapatagustin/ecomono";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # oh-my-pi (omp), the pi coding-agent fork. A flake input rather than a
    # package because nixpkgs has none, and it needs bun >= 1.4.4 while nixpkgs
    # ships 1.4.2: its flake pins its own bun (nix-bun) and builds the Rust
    # natives from source. Its *-darwin-x64 inputs only serve Intel macOS;
    # pointing them at its Linux ones keeps a third nixpkgs (and a second
    # bun2nix tree) out of the lockfile.
    #
    # Pinned to a release tag, and deliberately NOT following the root nixpkgs:
    # nothing caches omp, so every input change recompiles it (Rust + bun)
    # locally. Tracking main pulled in-between commits whose nix/bun.nix lagged
    # bun.lock (sandbox fetch -> DNSResolveFailed), and following nixpkgs rebuilt
    # it on every chaotic bump. Now its drv changes only when this tag does.
    # ecomono: the cost is the one exception to "exactly one nixpkgs" — a
    # second, omp-only nixpkgs in the lockfile and closure. Bump by editing the
    # tag (git ls-remote --tags https://github.com/can1357/oh-my-pi).
    oh-my-pi = {
      url = "github:can1357/oh-my-pi/v19.6.1";
      inputs.nixpkgs-darwin-x64.follows = "oh-my-pi/nixpkgs";
      inputs.bun2nix-darwin-x64.follows = "oh-my-pi/bun2nix";
    };
    # Doom Emacs built by nix (see modules/home-manager/editors/emacs). Replaces
    # the old writable ~/.config/emacs checkout, whose `doom sync` cloned 142
    # unpinned straight.el repos: nothing recorded what they resolved to, so a
    # rebuild got whatever upstream shipped that day. Its own doomemacs input is
    # github:doomemacs/core, the same v3 core this config used to clone.
    #
    # nixpkgs.follows = "" rather than "nixpkgs" (as upstream's README suggests):
    # the home-manager module builds against the consuming config's pkgs, so this
    # input's nixpkgs would only feed its own checks/devShell. Dropping it keeps it
    # out of the lockfile instead of merely deduplicating it. Its emacs-overlay
    # input already pins nixpkgs.follows = "" itself, so there is still exactly
    # one nixpkgs in the lockfile.
    nix-doom-emacs-unstraightened = {
      url = "github:marienz/nix-doom-emacs-unstraightened";
      inputs.nixpkgs.follows = "";
    };
    # Prebuilt nix-index database. programs.nix-index has been enabled since
    # forever, but the database it needs is generated locally and never was, so
    # every unknown command printed an I/O error instead of naming the package,
    # and `comma` was broken for the same reason. Generating it by hand is a manual
    # step that goes stale as nixpkgs moves; this input ships it and updates with
    # `nix flake update`.
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Declarative Flatpak: services.flatpak.{remotes,packages}, installed by a
    # systemd unit on activation. Apps come from Flathub at install time, so their
    # versions are NOT pinned by flake.lock. Used for apps nixpkgs can't serve
    # prebuilt (unfree, or dropped from nixpkgs).
    nix-flatpak.url = "github:gmodena/nix-flatpak";
  };

  outputs = { nixpkgs, home-manager, chaotic, ... }@inputs:
    let
      # Where this repo is checked out on the host. surface keeps it under
      # ~/personal; every other host uses ~/nixos-config. Defined once and
      # threaded into BOTH layers, so NH_FLAKE (hosts/host.nix) and the zsh
      # rebuild aliases (shells/zsh/zsh.nix) cannot drift apart — the aliases
      # used to hardcode surface's path and rebuilt the wrong host on thinkpad.
      flakePathFor = hostname:
        if hostname == "surface"
        then "/home/surface/personal/nixos-config"
        else "/home/${hostname}/nixos-config";

      mkHost = hostname:
        let flakePath = flakePathFor hostname; in
        nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = { inherit inputs hostname flakePath; username = hostname; };
          modules = [
            ./hosts/${hostname}/default.nix
            chaotic.nixosModules.default
            inputs.stylix.nixosModules.stylix
            inputs.sops-nix.nixosModules.sops
            inputs.nix-flatpak.nixosModules.nix-flatpak
            home-manager.nixosModules.home-manager
            {
              home-manager.useUserPackages = true;
              # back up (instead of clobber) pre-existing unmanaged dotfiles, e.g. ~/.zshrc -> ~/.zshrc.hm-bak
              home-manager.backupFileExtension = "hm-bak";
              home-manager.extraSpecialArgs = { inherit inputs hostname flakePath; username = hostname; };

              home-manager.users.${hostname} = import ./modules/home-manager/home.nix;
            }
          ];
        };

      nixosConfigurations = {
        surface = mkHost "surface";
        thinkpad = mkHost "thinkpad";
        desktop = mkHost "desktop";
        # Generic system for new machines, installed by the ISO below.
        mono-os = mkHost "mono-os";
        # riscv64 NAS on a SpacemiT K1 board, built on the desktop over the
        # tailnet (hosts/host.nix nix.buildMachines). Not mkHost: headless, so
        # no chaotic (x86_64 CachyOS kernel), stylix or home-manager.
        nas = nixpkgs.lib.nixosSystem {
          system = "riscv64-linux";
          specialArgs = { inherit inputs; hostname = "nas"; username = "nas"; flakePath = flakePathFor "nas"; };
          modules = [ ./hosts/nas/default.nix ];
        };
      };

      pkgs = nixpkgs.legacyPackages.x86_64-linux;

      # Validate a host's generated Hyprland Lua config with the real
      # `Hyprland --verify-config` binary (not just a Lua syntax check): it also
      # catches schema errors in hl.config/hl.bind/etc. Works fine inside the Nix
      # build sandbox -- it only needs a writable XDG_RUNTIME_DIR, no display/
      # dbus/wayland socket. Currently `nix flake check` validates neither this
      # nor the QML below, so either fails only at runtime (compositor emergency
      # mode / a dead quickshell bar).
      #
      # The verifying binary comes from the host's own config, not from a bare
      # nixpkgs. That matters because the chaotic overlay is in each host's module
      # list, so programs.hyprland.package already reflects whatever it resolves to
      # -- the check therefore parses with the exact binary uwsm launches
      # (withUWSM = true in modules/wm/hyprland.nix), and stays correct if chaotic
      # ever repins Hyprland away from nixpkgs. Verifying with a schema from a
      # different build than the one running is the failure this avoids.
      hyprlandConfigCheck = hostname:
        let
          hostCfg = nixosConfigurations.${hostname}.config;
          hmCfg = hostCfg.home-manager.users.${hostname};
          luaConfig = hmCfg.xdg.configFile."hypr/hyprland.lua".source;
        in
        pkgs.runCommand "hyprland-config-${hostname}"
          { nativeBuildInputs = [ hostCfg.programs.hyprland.package ]; } ''
          export XDG_RUNTIME_DIR=$TMPDIR/xdgrt
          mkdir -p -m700 "$XDG_RUNTIME_DIR"
          cp ${luaConfig} cfg.lua
          Hyprland --verify-config -c ./cfg.lua | tee $out
          grep -q "config ok" $out
        '';

      # qmllint over the quickshell bar QML. -I points at Qt's own qml modules
      # and at Quickshell's (derived from the nixpkgs `quickshell` package, not a
      # hardcoded store path), so imports like `Quickshell.Hyprland` resolve and
      # don't drown real findings in a wall of unresolved-import noise.
      # Two categories are fatal:
      #   --import error          "X is not a type" -- a misspelled or unresolvable
      #                           component, which takes down the whole shell.
      #   --missing-property error a property that does not exist on the type it is
      #                           read from. This one earned its place: the tree had
      #                           8 live instances, all silently broken. Seven read
      #                           .containsMouse off a HoverHandler (that is a
      #                           MouseArea property; HoverHandler has .hovered), so
      #                           every hover highlight evaluated `undefined ? a : b`
      #                           and never lit up. The eighth called .popup() on a
      #                           QsMenuAnchor, whose method is .open(), so the tray
      #                           icon's right-click menu never opened. None of it
      #                           errored at runtime; the UI just quietly did nothing.
      #
      # Everything else stays at qmllint's default warning level, which does not fail
      # the build, because the known-good tree trips them for reasons outside this
      # config's control. Deliberately NOT covered, so nobody mistakes them for gated:
      #   [uncreatable-type]  PanelWindow -- creatable in Quickshell, qmllint can't tell
      #   [unresolved-type]   QsMenuAnchor.menu's DBusMenuHandle isn't exposed declaratively
      #   [unqualified]       ~116 hits; wants `pragma ComponentBehavior: Bound` everywhere
      #   [unused-imports]    cosmetic
      #
      # Known gap: qmllint resolves same-directory components by filename regardless
      # of what qmldir declares, so it does NOT catch a component missing from qmldir
      # while its .qml file is still present -- verified, still exits 0. That is the
      # "X is not a type" failure the qmldir comment warns about, and
      # quickshellBarQmldir below is what actually covers it.
      quickshellBarQmllint =
        let
          barDir = ./modules/home-manager/wm/hyprland/quickshell/bar;
        in
        pkgs.runCommand "quickshell-bar-qmllint"
          { nativeBuildInputs = [ pkgs.qt6.qtdeclarative ]; } ''
          # qmllint writes findings to stderr, so merge it in: without 2>&1 the
          # log is empty and only the exit code carries any signal. pipefail so
          # tee's success doesn't mask qmllint's failure.
          set -o pipefail
          qmllint --import error --missing-property error \
            -I ${pkgs.qt6.qtdeclarative}/lib/qt-6/qml \
            -I ${pkgs.quickshell}/lib/qt-6/qml \
            -I ${barDir} \
            ${barDir}/*.qml 2>&1 | tee $out
        '';

      # Closes qmllint's blind spot above. Once a directory has a qmldir, Qt stops
      # auto-discovering siblings by filename, so a .qml that is not listed fails
      # with "X is not a type" and takes down the whole shell -- not one widget.
      # qmllint cannot see this because it resolves same-directory components by
      # filename either way, so compare the two lists directly. shell.qml is the
      # entry point (loaded via `quickshell -p`, never imported as a type), so it
      # is the one file that must NOT be listed.
      quickshellBarQmldir =
        let
          barDir = ./modules/home-manager/wm/hyprland/quickshell/bar;
        in
        pkgs.runCommand "quickshell-bar-qmldir" { } ''
          cd ${barDir}

          # The filename is the last field of a qmldir line ("Name 1.0 Name.qml",
          # "singleton Paths 1.0 Paths.qml"). Collect them space-delimited so
          # membership below is an exact string compare -- interpolating a filename
          # into a regex would make its dot match any character.
          declared=" $(awk '$NF ~ /\.qml''$/ { print $NF }' qmldir | tr '\n' ' ') "

          for f in *.qml; do
            [ "$f" = shell.qml ] && continue
            case "$declared" in
            *" $f "*) ;;
            *) echo "$f exists but is not declared in qmldir" >&2; exit 1 ;;
            esac
          done

          # for over command substitution, not `grep | while read`: a subshell's
          # exit would not fail this script.
          for f in $declared; do
            [ -f "$f" ] || { echo "qmldir declares $f, which does not exist" >&2; exit 1; }
          done

          echo "qmldir and *.qml agree" > $out
        '';
      # Formatting + lint gates. `nix flake check` previously validated the
      # generated Hyprland/QML output but nothing about the Nix source itself, so
      # 13 of 40 files had drifted out of nixpkgs-fmt and both linters were dirty.
      #
      # hardware-configuration.nix is excluded from all three: nixos-generate-config
      # writes it wholesale (see CLAUDE.md), so holding it to repo rules means the
      # next hardware change breaks the build for reasons nobody caused.
      generatedNix = "hardware-configuration.nix";
      nixSources = pkgs.lib.fileset.toSource {
        root = ./.;
        fileset = pkgs.lib.fileset.unions [
          (pkgs.lib.fileset.fileFilter (f: f.hasExt "nix") ./.)
          ./statix.toml
        ];
      };

      nixpkgsFmtCheck = pkgs.runCommand "nixpkgs-fmt-check"
        { nativeBuildInputs = [ pkgs.nixpkgs-fmt pkgs.findutils ]; } ''
        cd ${nixSources}
        set -o pipefail # decide on nixpkgs-fmt's exit code, not on its wording
        # nixpkgs-fmt has no exclude flag, so hand it an explicit file list.
        mapfile -d "" files < <(find . -name '*.nix' ! -name '${generatedNix}' -print0)
        # An empty list would make `nixpkgs-fmt --check` with no arguments exit
        # non-zero with a message matching nothing, which an output-grep version of
        # this check read as success. Fail loudly instead of checking nothing.
        if [ "''${#files[@]}" -eq 0 ]; then
          echo "no .nix files found under the check source — the fileset is wrong" >&2
          exit 1
        fi
        if ! nixpkgs-fmt --check "''${files[@]}" 2>&1 | tee $out; then
          echo "run: nix fmt" >&2
          exit 1
        fi
      '';

      statixCheck = pkgs.runCommand "statix-check"
        { nativeBuildInputs = [ pkgs.statix ]; } ''
        cd ${nixSources}
        # pipefail so tee's success doesn't mask statix's failure -- same reason as
        # quickshellBarQmllint above. Without it this gate silently passes on every
        # finding, which is exactly how it was first written.
        set -o pipefail
        # Reads statix.toml from the source root: repeated_keys is deliberately
        # disabled there, with the reasoning.
        statix check . 2>&1 | tee $out
      '';

      # Only the two generated hyprland.lua wrappers are excluded, and only because
      # they are generated. Every hand-written .nix in the repo is linted, including
      # modules/secrets/sops.nix, which used to sit on this list for an unused
      # `config` argument that has since been dropped.
      deadnixCheck = pkgs.runCommand "deadnix-check"
        { nativeBuildInputs = [ pkgs.deadnix ]; } ''
        cd ${nixSources}
        set -o pipefail # tee must not mask --fail
        # --exclude takes many values after ONE flag and cannot be repeated, so the
        # trailing path needs `--` or it gets swallowed into the exclude list.
        deadnix --fail \
          --exclude ./hosts/surface/${generatedNix} \
                    ./hosts/thinkpad/${generatedNix} \
                    ./hosts/desktop/${generatedNix} \
          -- . 2>&1 | tee $out
      '';

      # Structural checks no off-the-shelf linter covers: orphaned .nix files,
      # dangling ~/.config/hypr script references, host-name literals in shared HM
      # modules. Same script the pre-commit hook runs, so the two cannot disagree.
      repoLint = pkgs.runCommand "repo-lint"
        { nativeBuildInputs = [ pkgs.findutils pkgs.gnugrep pkgs.gnused pkgs.bash ]; } ''
        set -o pipefail
        cp -r ${./.} src && chmod -R u+w src
        bash src/scripts/repo-lint.sh 2>&1 | tee $out
      '';

      # The hypr scripts deployed via xdg.configFile never pass through
      # writeShellApplication, so unlike the wrapped ones (brightness,
      # monitor-watcher, audio-device-watcher) nothing ever ran
      # shellcheck over them. This closes that half of the split without changing
      # how they are deployed -- they must stay flat in ~/.config/hypr because they
      # source each other via `dirname $0`. The quickshell bar's helper scripts
      # (get-apps.sh, get-binds.sh) ride the same whole-dir deploy and were
      # equally ungated, so they are checked here too.
      hyprScriptsShellcheck =
        let
          scripts = ./modules/home-manager/wm/hyprland/scripts;
          barScripts = ./modules/home-manager/wm/hyprland/quickshell/bar;
        in
        pkgs.runCommand "hypr-scripts-shellcheck"
          { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
          # Exclusions live in ../.shellcheckrc, with the reason for each. Passed
          # via --rcfile because the scripts are read from the store, where
          # shellcheck's own upward search would never find the repo's rcfile —
          # and because scripts/hooks/pre-commit passes the same file, so the two
          # callers cannot drift (the list used to be duplicated in both).
          set -o pipefail # tee must not mask shellcheck's exit code
          shellcheck --shell=bash --external-sources \
            --rcfile=${./.shellcheckrc} \
            ${scripts}/*.sh ${barScripts}/*.sh 2>&1 | tee $out
        '';

      # get-binds.sh's jq program had no gate that could fail. shellcheck only reads
      # the shell around it (the whole transform is one single-quoted string, opaque
      # to it) and qmllint stops at the QML, so a wrong modmask bit or a lost sort
      # would only ever show up as a subtly wrong cheat-sheet at runtime -- the exact
      # failure mode this repo's checks exist to catch.
      #
      # The script is run for real, with a stub `hyprctl` first on PATH that cats the
      # fixture: no second copy of the pipeline to keep in sync, and the shebang,
      # `set -euo pipefail` and the jq program are all exercised as deployed.
      #
      # The fixture hits every branch in one pass: modmask 0 (bare key), modmask 65
      # (two bits, one of them SUPER), the four bits that were documented but not
      # decoded (CAPS/NUM/MOD3/ALTGR), a has_description=false entry that must be
      # dropped, and deliberately unsorted input that must come out sorted by
      # (modmask, key). The extra dispatcher/arg/submap fields are there because the
      # real payload has them and the transform must keep ignoring them.
      getBindsTransform =
        let
          script = ./modules/home-manager/wm/hyprland/quickshell/bar/get-binds.sh;
          bind = modmask: key: description: {
            inherit modmask key description;
            has_description = description != "";
            dispatcher = "__lua";
            arg = "12";
            submap = "";
            locked = false;
            mouse = false;
            release = false;
            repeat = false;
          };
          fixture = pkgs.writeText "hyprctl-binds.json" (builtins.toJSON [
            (bind 65 "Q" "cerrar ventana")
            (bind 8 "Tab" "ciclar ventanas")
            (bind 128 "E" "selector de emoji")
            (bind 0 "XF86AudioMute" "silenciar")
            (bind 64 "D" "") # has_description=false -> se descarta
            (bind 32 "F1" "prueba mod3")
            (bind 2 "A" "prueba caps")
            (bind 16 "KP_1" "prueba num")
            (bind 64 "Return" "abrir terminal")
          ]);
          # Tabs as \t escapes in a normal string, not literal tabs in an indented
          # one: a literal tab here is invisible and one stray reformat away from
          # turning a real regression into a green check.
          expected = pkgs.writeText "get-binds-expected.tsv"
            (pkgs.lib.concatMapStrings (l: l + "\n") [
              "XF86AudioMute\tsilenciar"
              "CAPS + A\tprueba caps"
              "ALT + Tab\tciclar ventanas"
              "NUM + KP_1\tprueba num"
              "MOD3 + F1\tprueba mod3"
              "SUPER + Return\tabrir terminal"
              "SUPER + SHIFT + Q\tcerrar ventana"
              "ALTGR + E\tselector de emoji"
            ]);
        in
        pkgs.runCommand "get-binds-transform"
          { nativeBuildInputs = [ pkgs.jq pkgs.bash ]; } ''
          # Half one of the contract, and the reason `set -euo pipefail` is in the
          # script: with hyprctl missing it used to exit 0 with empty stdout, which
          # Cheatsheet.qml cannot tell apart from "no bind carries a description".
          # It must exit nonzero so the panel can show an error state instead.
          #
          # Run FIRST, before the stub goes on PATH, and with the build's own PATH
          # rather than an emptied one -- jq has to stay reachable. Blanking PATH
          # made this assertion pass for the wrong reason: jq itself was then
          # not-found, so the pipeline's last command failed with or without
          # pipefail, and deleting `set -euo pipefail` from the script still left
          # the gate green. With jq present and hyprctl absent, an unguarded
          # pipeline exits 0 (jq on empty stdin is a success) and this catches it --
          # verified by deleting the line and watching the check fail.
          if bash ${script} > /dev/null 2>&1; then
            echo "get-binds.sh exited 0 with no hyprctl on PATH; the empty output is" >&2
            echo "then indistinguishable from a legitimately empty bind list." >&2
            exit 1
          fi

          mkdir -p bin
          # Ignores its arguments on purpose: the script calls `hyprctl binds -j`,
          # and what is under test is what it does with the payload.
          printf '#!/bin/sh\nexec cat %s\n' ${fixture} > bin/hyprctl
          chmod +x bin/hyprctl
          export PATH=$PWD/bin:$PATH

          bash ${script} > got.tsv
          diff -u ${expected} got.tsv || {
            echo "get-binds.sh no longer produces the expected TSV. Either the" >&2
            echo "modmask decode, the has_description filter or the sort changed." >&2
            exit 1
          }

          echo "ok" > $out
        '';

      # The `dev` zsh launcher (shells/zsh/dev.zsh) against a stub nvim: socket
      # naming per project and NAME, quoting of the directory, legacy notice.
      devLauncher = pkgs.runCommand "dev-launcher"
        { nativeBuildInputs = [ pkgs.zsh pkgs.git pkgs.coreutils pkgs.gnused pkgs.gnugrep pkgs.util-linux ]; } ''
        set -o pipefail # tee must not mask the check's exit code
        zsh ${./modules/home-manager/shells/zsh/check-dev.zsh} ${./modules/home-manager/shells/zsh/dev.zsh} | tee $out
      '';

      # The dev session list and switcher (editors/neovim/lua/sessions.lua) against
      # real headless servers, and its socket naming pinned to dev.zsh's.
      nvimSessions = pkgs.runCommand "nvim-sessions"
        { nativeBuildInputs = [ pkgs.neovim-unwrapped pkgs.zsh pkgs.git pkgs.util-linux ]; } ''
        set -o pipefail # tee must not mask the check's exit code
        nvim --headless -u NONE -l ${./modules/home-manager/editors/neovim/check-sessions.lua} \
          ${./modules/home-manager/editors/neovim/lua} ${./modules/home-manager/shells/zsh/dev.zsh} 2>&1 | tee $out
      '';

      # The multiplexer (editors/neovim/lua/mux.lua): spaces, agents, panels,
      # tabline and a lazygit stand-in, against real terminal jobs. The check
      # loads lua/ beside it, so the whole directory goes to the store.
      nvimMux = pkgs.runCommand "nvim-mux"
        { nativeBuildInputs = [ pkgs.neovim-unwrapped ]; } ''
        # A runtime dir, as `dev` has (it refuses to start without one). Without
        # it nvim 0.12.6 aborts at the check's final :qa! (free() in closedir,
        # under ml_close_all) after every assertion passed.
        export XDG_RUNTIME_DIR=$TMPDIR/run
        mkdir -m 700 $XDG_RUNTIME_DIR
        set -o pipefail # tee must not mask the check's exit code
        nvim --headless -u NONE -l ${./modules/home-manager/editors/neovim}/check-mux.lua 2>&1 | tee $out
      '';

      # The which-key 'langmap' fix in editors/neovim/default.nix overrides two
      # which-key internals; a plugin update can break it. Runs the BUILT nvim config
      # (real which-key, real langmap) in a child nvim fed keys over RPC, no pty.
      # The neovim HM module is shared, so one host covers every host.
      nvimWhichKeyLangmap =
        let
          hmCfg = nixosConfigurations.surface.config.home-manager.users.surface;
        in
        pkgs.runCommand "nvim-which-key-langmap"
          { nativeBuildInputs = [ hmCfg.programs.neovim.finalPackage ]; } ''
          export HOME=$TMPDIR XDG_CONFIG_HOME=$TMPDIR/cfg XDG_DATA_HOME=$TMPDIR/data
          export XDG_STATE_HOME=$TMPDIR/state XDG_CACHE_HOME=$TMPDIR/cache
          mkdir -p $XDG_CONFIG_HOME/nvim $XDG_DATA_HOME/nvim/site/pack
          ln -s ${hmCfg.xdg.configFile."nvim/init.lua".source} $XDG_CONFIG_HOME/nvim/init.lua
          ln -s ${hmCfg.xdg.dataFile."nvim/site/pack/hm".source} $XDG_DATA_HOME/nvim/site/pack/hm
          set -o pipefail # tee must not mask the check's exit code
          nvim --headless -u NONE -l ${./modules/home-manager/editors/neovim/check-langmap.lua} 2>&1 | tee $out
        '';

      # The desktop's light/dark switch (hosts/desktop/plasma-dither/apps.nix), on its
      # BUILT nvim config: mini.base16's setup and lualine's stored colours are both
      # plugin behaviour that an update can change without any error.
      nvimFollowsBackground =
        let
          hmCfg = nixosConfigurations.desktop.config.home-manager.users.desktop;
          colors = hmCfg.lib.stylix.colors.withHashtag;
        in
        pkgs.runCommand "nvim-follows-background"
          {
            nativeBuildInputs = [ hmCfg.programs.neovim.finalPackage ];
            dark = colors.base00;
            light = hmCfg.lib.dither.light.withHashtag.base00;
          } ''
          export HOME=$TMPDIR XDG_CONFIG_HOME=$TMPDIR/cfg XDG_DATA_HOME=$TMPDIR/data
          export XDG_STATE_HOME=$TMPDIR/state XDG_CACHE_HOME=$TMPDIR/cache
          mkdir -p $XDG_CONFIG_HOME/nvim $XDG_DATA_HOME/nvim/site/pack
          ln -s ${hmCfg.xdg.configFile."nvim/init.lua".source} $XDG_CONFIG_HOME/nvim/init.lua
          ln -s ${hmCfg.xdg.dataFile."nvim/site/pack/hm".source} $XDG_DATA_HOME/nvim/site/pack/hm
          set -o pipefail # tee must not mask the check's exit code
          nvim --headless -c 'luafile ${./hosts/desktop/plasma-dither/check-nvim.lua}' 2>&1 | tee $out
        '';

      # The service that makes foot and GTK follow the same switch. Its signals can
      # kill a terminal, so the BUILT script runs here against stubs.
      ditherSync =
        let
          hmCfg = nixosConfigurations.desktop.config.home-manager.users.desktop;
        in
        pkgs.runCommand "dither-sync" { nativeBuildInputs = [ pkgs.jq ]; } ''
          set -o pipefail # tee must not mask the check's exit code
          bash ${./hosts/desktop/plasma-dither/check-sync.sh} \
            ${toString hmCfg.systemd.user.services.dither-sync.Service.ExecStart} \
            ${hmCfg.xdg.stateHome}/dither 2>&1 | tee $out
        '';

      # keepassxc-defaults edits a file KeePassXC owns, which can hold a private key
      # and the user's own choices, so the BUILT script runs against the three
      # shapes it meets: no file, a file it must extend, and choices it must keep.
      keepassxcDefaults =
        let
          hmCfg = nixosConfigurations.desktop.config.home-manager.users.desktop;
          pre = pkgs.lib.last hmCfg.systemd.user.services.keepassxc.Service.ExecStartPre;
        in
        pkgs.runCommand "keepassxc-defaults" { } ''
          seed=${pkgs.lib.removePrefix "-" pre}
          export HOME=$PWD XDG_CONFIG_HOME=$PWD/config
          ini=$XDG_CONFIG_HOME/keepassxc/keepassxc.ini
          expect() { diff -u - "$ini" || { echo "keepassxc-defaults: $1" >&2; exit 1; }; }

          $seed
          printf '\n[Browser]\nEnabled=true\n\n[GUI]\nShowTrayIcon=true\nMinimizeOnClose=true\n' |
            expect "wrong file on first run"

          printf '[General]\nConfigVersion=2\n\n[GUI]\nTrayIconAppearance=x\n\n[KeeShare]\nOwn="a=b\\n"\n' >"$ini"
          $seed
          printf '[General]\nConfigVersion=2\n\n[GUI]\nShowTrayIcon=true\nMinimizeOnClose=true\nTrayIconAppearance=x\n\n[KeeShare]\nOwn="a=b\\n"\n\n[Browser]\nEnabled=true\n' |
            expect "existing settings lost or keys not added"

          printf '[Browser]\nEnabled=false\n\n[GUI]\nMinimizeOnClose=false\nShowTrayIcon=false\n' >"$ini"
          cp "$ini" chosen
          $seed
          expect "a choice made in the GUI was overwritten" <chosen
          echo ok | tee $out
        '';

      # The brightness gamma exists twice and only one copy can come from Nix.
      # scripts/brightness.sh gets it substituted at build time, but the bar's
      # Brightness.qml has to carry a literal: quickshell/ is deployed as ONE
      # symlink (xdg.configFile."quickshell".source), so nothing generated can be
      # written inside it. Same shape as the hyprland.lua palette hexes above, and
      # the same fix -- pin the literal to the option rather than trusting a comment.
      #
      # A drift here is silent and confusing rather than loud: the bar would keep
      # displaying a percentage on a different curve than the keys actually move,
      # which is precisely the bug this whole change removed.
      brightnessExponent = hostname:
        let
          qml = ./modules/home-manager/wm/hyprland/quickshell/bar/Brightness.qml;
          want = toString nixosConfigurations.${hostname}.config.home-manager.users.${hostname}.myDesktop.brightnessExponent;
        in
        pkgs.runCommand "brightness-exponent-${hostname}" { } ''
          # Anchor on the property name and pull the number out of the middle, so a
          # reformat or a trailing comment cannot make this pass by accident.
          got=$(sed -n 's/^[[:space:]]*readonly property real exponent:[[:space:]]*\([0-9.]*\).*/\1/p' \
                ${qml} | head -n1)
          [ -n "$got" ] || {
            echo "Brightness.qml no longer declares 'readonly property real exponent'." >&2
            echo "The bar's percentage is derived from it; this check cannot verify a" >&2
            echo "value that is not there." >&2
            exit 1
          }
          # Numeric compare, not string: 2.2 and 2.20 are the same gamma, and Nix
          # renders the float itself so its formatting is not ours to predict.
          awk -v a="$got" -v b="${want}" 'BEGIN { exit !(a + 0 == b + 0) }' || {
            echo "Brightness.qml says exponent $got but myDesktop.brightnessExponent" >&2
            echo "for ${hostname} is ${want}. The bar would report a percentage on a" >&2
            echo "different curve than the brightness keys move. Update the literal." >&2
            exit 1
          }
          echo "ok: $got" | tee $out
        '';
    in
    {
      inherit nixosConfigurations;

      # The NAS system under qemu-system-riscv64 on the laptop; see
      # hosts/nas/default.nix (virtualisation.vmVariant).
      packages.x86_64-linux.nas-vm = nixosConfigurations.nas.config.system.build.vm;

      # Offline installer for mono-os. A package, not a host: it is an image to
      # build, never a system to switch to.
      packages.x86_64-linux.mono_os-iso = (nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; target = nixosConfigurations.mono-os; };
        modules = [ ./hosts/mono-os/iso.nix ];
      }).config.system.build.isoImage;

      formatter.x86_64-linux = pkgs.nixpkgs-fmt;

      checks.x86_64-linux = {
        hyprland-lua-surface = hyprlandConfigCheck "surface";
        hyprland-lua-thinkpad = hyprlandConfigCheck "thinkpad";
        hyprland-lua-desktop = hyprlandConfigCheck "desktop";
        quickshell-bar-qmllint = quickshellBarQmllint;
        quickshell-bar-qmldir = quickshellBarQmldir;
        nixpkgs-fmt = nixpkgsFmtCheck;
        statix = statixCheck;
        deadnix = deadnixCheck;
        hypr-scripts-shellcheck = hyprScriptsShellcheck;
        get-binds-transform = getBindsTransform;
        brightness-exponent-surface = brightnessExponent "surface";
        brightness-exponent-thinkpad = brightnessExponent "thinkpad";
        nvim-which-key-langmap = nvimWhichKeyLangmap;
        repo-lint = repoLint;
        dev-launcher = devLauncher;
        nvim-sessions = nvimSessions;
        nvim-mux = nvimMux;
        nvim-follows-background = nvimFollowsBackground;
        dither-sync = ditherSync;
        keepassxc-defaults = keepassxcDefaults;
      };
    };
}
