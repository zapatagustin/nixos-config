{ pkgs, inputs, username, ... }:
{
  imports = [
    ./options.nix
    ./stylix.nix
    ./shells/shells.nix
    ./syncthing.nix
    ./terminals/terminals.nix
    ./editors/neovim
    ./editors/emacs # gated by myDesktop.emacs.enable (set below)
    ./editors/zed
    ./wm/hyprland
    ./ai
    ./ai/omp-theme.nix
    ./ai/claude-theme.nix
    ./dev
    # Claude Code + opencode config, from the ecomono flake. Replaces the local
    # ./claude-code and ./opencode modules, which were a second copy of it.
    inputs.ecomono.homeModules.default
    # Zen as a MODULE rather than a bare package in home.packages: stylix's
    # zen-browser target is gated on `options.programs ? zen-browser`, so with the
    # package alone it silently did nothing. homeModules.default is the beta channel,
    # which matches the `zen-beta` binary that was already installed.
    inputs.zen-browser.homeModules.default
  ];

  home.username = username;
  home.homeDirectory = "/home/${username}";
  home.stateVersion = "26.05";

  programs.home-manager.enable = true;

  myDesktop.emacs.enable = true;

  # ~/org is the org-mode root shared by neovim (editors/neovim) and doom
  # (editors/emacs/doom/modules/lang.el). Neither creates it, so capture would
  # fail on a fresh install.
  systemd.user.tmpfiles.rules = [ "d %h/org 0755 - - -" ];

  # Migrated from bare packages to programs.* so stylix can theme them
  # (stylix.targets.{zathura,btop} in ./stylix.nix). btop came from
  # hosts/software/default_soft.nix; stylix's btop target is home-manager-only, so
  # the system package could never have been themed.
  programs.zathura.enable = true;
  programs.btop.enable = true;

  # stylix.cursor never applies because homeManagerIntegration.autoImport=false,
  # so set the pointer here directly: installs the theme to ~/.icons and sets
  # XCURSOR_THEME + hyprcursor env for Hyprland/GTK. package/name/size come from
  # ../theme/tokens.nix, the same values the system stylix.cursor reads — they used
  # to be two independent copies and the size had already drifted (24 vs 36).
  home.pointerCursor = (import ../theme/tokens.nix pkgs).cursor // {
    enable = true;
    gtk.enable = true;
    hyprcursor.enable = true;
  };

  # GTK theme (adw-gtk3 + base16 css) and font come from stylix.targets.gtk
  # (modules/home-manager/stylix.nix). Icons stay manual -- stylix's gtk target
  # doesn't set an icon theme -- and dither is a dark palette, so Papirus-Dark.
  gtk = {
    enable = true;
    iconTheme = {
      package = pkgs.papirus-icon-theme;
      name = "Papirus-Dark";
    };
  };

  # Static cross-toolkit colour-scheme hint. Browsers, libadwaita/GTK4, Qt6 and
  # Electron ask the XDG desktop portal for org.freedesktop.appearance/color-scheme
  # rather than reading our gtk.css; xdg-desktop-portal-gtk serves it from this
  # GSettings key (the hyprland portal backend implements no Settings interface).
  #
  # "prefer-dark" because dither is a dark palette. NOT stylix's own
  # targets.gnome value of "default": default means "no preference" and lets each
  # app fall back to its own, which is dark for a good number of them. (That target
  # is also unusable here for a second reason -- it writes
  # org/gnome/desktop/background from stylix.image, which is a 1x1 pixel in this
  # config, and would fight hyprpaper.)
  dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";

  # Qt apps (zapzap is PyQt6) via Qt's own GTK3 platform theme: they read the GTK
  # colours, font and icon theme we already generate, so they follow the palette
  # with zero extra state to keep in sync.
  #
  # Deliberately NOT stylix.targets.qt: it drives qt6ct + a Kvantum theme BUILT
  # from the base16 palette, an extra package for no gain over the GTK path.
  # platformTheme "gtk3" adds no package at all — the plugin
  # (libqgtk3.so) already ships inside qtbase; this only sets QT_QPA_PLATFORMTHEME.
  qt = {
    enable = true;
    platformTheme.name = "gtk3";
  };

  # `path` is what decides which directory on disk the profile is, and it must keep
  # pointing at the one that already holds the history, extensions and logins --
  # `qu5xpc4r.Default Profile`, read out of ~/.config/zen/profiles.ini. The attribute
  # name is only a label, so it stays readable instead of carrying that random salt.
  #
  # This module is home-manager's own mkFirefoxModule underneath, which means it
  # takes ownership of ~/.config/zen/profiles.ini and replaces it with a store
  # symlink as soon as `profiles` is non-empty. That rewrites the `Name=` field
  # (cosmetic; zen resolves the profile by Path) and makes the file read-only, which
  # is the one thing to watch if zen ever wants to rewrite it itself.
  #
  # FIRST ACTIVATION AFTER THIS LANDS WILL FAIL unless the existing profiles.ini is
  # moved aside: it is a real file, and home-manager's checkLinkTargets refuses to
  # clobber anything it does not already own. The generated one is equivalent --
  # same Path, same Default=1, same IsRelative=1, same Version=2 -- so
  # `mv ~/.config/zen/profiles.ini{,.bak}` with zen closed is the whole migration.
  programs.zen-browser = {
    enable = true;
    # KeePassXC autofill: the extension plus the manifest that lets it reach
    # keepassxc-proxy. keepassxc.service enables Browser Integration before it
    # starts (wm/hyprland/scripts/keepassxc-defaults.sh). Still manual, once per
    # browser profile: Connect in the extension, which stores a key pair.
    nativeMessagingHosts = [ pkgs.keepassxc ];
    policies.ExtensionSettings."keepassxc-browser@keepassxc.org" = {
      installation_mode = "normal_installed";
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/keepassxc-browser/latest.xpi";
    };
    profiles.default = {
      path = "qu5xpc4r.Default Profile";
      # SearXNG runs on the desktop (CachyOS, github:zapatagustin/cachy-config
      # -- a rootless podman quadlet set up imperatively there, same as
      # syncthing). It publishes on the tailnet address only, so this is
      # reachable from any network but never from the LAN or the internet.
      search = {
        # search.json.mozlz4 already exists in the profile; without force,
        # home-manager refuses to overwrite it and the default never applies.
        force = true;
        default = "searxng";
        privateDefault = "searxng";
        engines.searxng = {
          name = "SearXNG";
          urls = [{
            template = "http://desktop.taild4c79d.ts.net:8888/search";
            params = [{ name = "q"; value = "{searchTerms}"; }];
          }];
          iconMapObj."16" = "http://desktop.taild4c79d.ts.net:8888/favicon.ico";
          definedAliases = [ "@sx" ];
        };
      };
    };
  };

  # Declarative mail account: servers/identity come from `flavor`, so a new
  # host opens Thunderbird with the account already present and only the
  # OAuth login (device-bound, can't be declared) is left to do.
  #
  # Same migration caveat as zen's profiles.ini above: on a host where
  # Thunderbird already ran imperatively, move the real file aside once —
  # `mv ~/.config/thunderbird/profiles.ini{,.bak}` with Thunderbird closed.
  # Mail is IMAP, so the fresh profile just re-syncs.
  accounts.email.accounts = {
    gmail = {
      primary = true;
      address = "zapatagustin4@gmail.com";
      userName = "zapatagustin4@gmail.com";
      realName = "Agustin Zapata";
      flavor = "gmail.com";
      thunderbird.enable = true;
    };
    mono = {
      address = "elmonorelojero4k@gmail.com";
      userName = "elmonorelojero4k@gmail.com";
      realName = "Agustin Zapata";
      flavor = "gmail.com";
      thunderbird = {
        enable = true;
        # Panel label; sender realName stays above.
        settings = id: { "mail.server.server_${id}.name" = "Personal"; };
      };
    };
    monobackup = {
      address = "monobackup001@gmail.com";
      userName = "monobackup001@gmail.com";
      realName = "Agustin Zapata";
      flavor = "gmail.com";
      thunderbird = {
        enable = true;
        # Panel label; sender realName stays above.
        settings = id: { "mail.server.server_${id}.name" = "Backup"; };
      };
    };
    # Work uses the SAME address on two providers; the attr names keep the
    # Thunderbird accounts distinguishable.
    atlas-google = {
      address = "agustin.zapata@atlas.red";
      userName = "agustin.zapata@atlas.red";
      realName = "Agustin Zapata";
      flavor = "gmail.com";
      thunderbird.enable = true;
    };
    atlas-microsoft = {
      address = "agustin.zapata@atlas.red";
      userName = "agustin.zapata@atlas.red";
      realName = "Agustin Zapata";
      flavor = "outlook.office365.com";
      thunderbird.enable = true;
    };
  };
  programs.thunderbird = {
    enable = true;
    package = pkgs.thunderbird-latest-bin;
    profiles.default.isDefault = true;
  };

  nixpkgs.config.allowUnfree = true;

  home.packages = with pkgs; [
    # ladybird # disabled until it builds in nixpkgs again (0-unstable-2026-11-01 fails: RustFFI.h missing from the libtextcodec_rust cargo output)
    # zen -> programs.zen-browser below, so stylix.targets.zen-browser can theme it.
    # Zed lives in ./editors/zed now (programs.zed-editor + stylix + sops wrapper).
    sone
    claude-code
    # Claude Code's typescript-lsp plugin looks it up on the user PATH; the copy in
    # programs.neovim.extraPackages only reaches nvim's wrapper.
    typescript-language-server
    zapzap
    slack
    teams-for-linux
    pavucontrol
    discord
    # thunderbird -> programs.thunderbird above (declarative gmail account).
    # keepassxc -> modules/wm/hyprland.nix (system-level, for its polkit policy).
    feishin
    superfile
    steam-run
    moonlight-qt # game streaming client for the desktop's sunshine host
  ];
}
