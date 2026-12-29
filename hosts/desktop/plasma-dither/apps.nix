# foot, neovim, Zen and GTK following Plasma's light/dark switch while running.
#
# stylix renders ONE scheme per build and this config must stay a single stylix
# instance (modules/home-manager/stylix.nix), so the second palette is loaded
# here with stylix's own scheme loader and its templates are rendered again.
# Host-local on purpose: the laptops share those modules and stay dark.
{ config, lib, pkgs, inputs, ... }:
let
  dark = config.lib.stylix.colors;
  inherit (config.lib.dither) light;

  # --- GTK -----------------------------------------------------------------
  gtkCss = colors: colors {
    # readFile: a string is taken as the template itself, not as its path.
    template = builtins.readFile "${inputs.stylix}/modules/gtk/gtk.css.mustache";
    extension = ".css";
  };
  # GTK 3 has no prefers-color-scheme and reads the user's gtk.css only once, at
  # start and above any theme. So each palette is a theme of its own, and the
  # switch is gtk-theme in dconf, which GTK 3 does follow live.
  gtkThemes = pkgs.runCommandLocal "dither-gtk-themes" { } ''
    theme() {
      mkdir -p $out/share/themes
      cp -r --no-preserve=mode ${pkgs.adw-gtk3}/share/themes/adw-gtk3 $out/share/themes/$1
      for v in 3 4; do cat $2 >> $out/share/themes/$1/gtk-$v.0/gtk.css; done
      # For the apps that ask for the dark variant, whichever theme is active.
      cat ${gtkCss dark} >> $out/share/themes/$1/gtk-3.0/gtk-dark.css
      sed -i "s/adw-gtk3/$1/g" $out/share/themes/$1/index.theme
    }
    theme dither-dark ${gtkCss dark}
    theme dither-light ${gtkCss light}
  '';
  # libadwaita ignores gtk-theme but honours the user's gtk.css, media queries
  # included, and follows the portal.
  gtk4Css = pkgs.runCommandLocal "gtk4.css" { } ''
    { echo '@media (prefers-color-scheme: dark) {'; cat ${gtkCss dark}; echo '}'
      echo '@media (prefers-color-scheme: light) {'; cat ${gtkCss light}; echo '}'; } > $out
  '';

  # --- Zen -----------------------------------------------------------------
  zenCss = file:
    let css = colors: import "${inputs.stylix}/modules/zen-browser/${file}.nix" { inherit colors; inherit (config.stylix.targets.zen-browser) opacityHex; };
    in ''
      @media (prefers-color-scheme: dark) {
      ${css dark}
      }
      @media (prefers-color-scheme: light) {
      ${css light}
      }
    '';

  # --- neovim --------------------------------------------------------------
  luaPalette = c: "{ ${lib.concatMapStringsSep ", "
    (n: ''base0${n} = "${c.withHashtag."base0${n}"}"'')
    (lib.stringToCharacters "0123456789ABCDEF")} }";

  # --- the switch ----------------------------------------------------------
  stateDir = "${config.xdg.stateHome}/dither";
  sync = pkgs.writeShellApplication {
    name = "dither-sync";
    runtimeInputs = with pkgs; [ dconf glib gnused jq procps systemd coreutils ];
    text = ''
      # 1 = prefer dark, 2 = prefer light, 0 = no preference (kept dark, the
      # palette everything else in this config is built with).
      apply() {
        local value pid caught mode=dark icons=Papirus-Dark signal=USR1
        value=$(busctl --user --json=short call org.freedesktop.portal.Desktop \
          /org/freedesktop/portal/desktop org.freedesktop.portal.Settings \
          ReadOne ss org.freedesktop.appearance color-scheme | jq -r '.data[0].data')
        if [ "$value" = 2 ]; then mode=light icons=Papirus-Light signal=USR2; fi

        # New foot windows read the file, running ones take the signal. A foot that
        # is still starting has no handler yet and the signal would kill it, so
        # ask the kernel first (SigCgt, bits 9 and 11).
        printf 'initial-color-theme=%s\n' "$mode" > ${stateDir}/foot.ini
        for pid in $(pgrep -u "$(id -u)" -x foot); do
          caught=$(sed -n 's/^SigCgt:\s*//p' "/proc/$pid/status" 2>/dev/null) || continue
          if (( (0x''${caught:-0} & 0xa00) == 0xa00 )); then kill -"$signal" "$pid" || true; fi
        done

        local key=/org/gnome/desktop/interface
        dconf write $key/color-scheme "'prefer-$mode'"
        dconf write $key/gtk-theme "'dither-$mode'"
        dconf write $key/icon-theme "'$icons'"
      }

      mkdir -p ${stateDir}
      # "is owned by" comes at start and when the portal restarts. gdbus subscribes
      # right after printing it, before apply has had time to start busctl and
      # read: a switch in between arrives as a signal.
      while read -r line; do
        case $line in
          *"is owned by"* | *SettingChanged*org.freedesktop.appearance*color-scheme*) apply ;;
        esac
      done < <(exec gdbus monitor --session --dest org.freedesktop.portal.Desktop \
        --object-path /org/freedesktop/portal/desktop)
      # Only reached when gdbus dies: fail, so that systemd starts this again.
      exit 1
    '';
  };
in
{
  # Read by ./default.nix too.
  lib.dither.light = config.stylix.base16.mkSchemeAttrs ../../../modules/theme/dither-light.yaml;

  stylix.targets = {
    gtk.colors.enable = false;
    zen-browser.colors.enable = false;
  };

  # stylix keeps writing [colors-dark]. Its initial-color-theme is dropped (an
  # empty list prints no key) because it would override the included file.
  programs.foot.settings = {
    main = {
      initial-color-theme = lib.mkForce [ ];
      include = "${stateDir}/foot.ini";
      pad = "6x6";
    };
    colors-light = {
      alpha = config.stylix.opacity.terminal;
      foreground = light.base05;
      background = light.base00;
      regular0 = light.base00;
      regular1 = light.base08;
      regular2 = light.base0B;
      regular3 = light.base0A;
      regular4 = light.base0D;
      regular5 = light.base0E;
      regular6 = light.base0C;
      regular7 = light.base05;
      bright0 = light.base03;
      bright1 = light.base08;
      bright2 = light.base0B;
      bright3 = light.base0A;
      bright4 = light.base0D;
      bright5 = light.base0E;
      bright6 = light.base0C;
      bright7 = light.base07;
      "16" = light.base09;
      "17" = light.base0F;
      "18" = light.base01;
      "19" = light.base02;
      "20" = light.base04;
      "21" = light.base06;
    };
  };
  # foot refuses its config when an include is missing: create it before the
  # first sync, and never touch an existing one.
  systemd.user.tmpfiles.rules = [
    "d ${stateDir} 0755 - - -"
    "f ${stateDir}/foot.ini 0644 - - - initial-color-theme=dark"
  ];

  # nvim sets 'background' from the terminal, at start and again when foot
  # changes theme. stylix's mini.base16 setup knows one palette, so follow it.
  programs.neovim.initLua = lib.mkAfter ''
    do
      local palettes = { dark = ${luaPalette dark}, light = ${luaPalette light} }
      local current = "dark"
      -- Plugins that were handed colours at setup (lualine) keep the hex values:
      -- walk their config and swap each one for the same slot of the new palette.
      local function recolor(value, map)
        if type(value) == "string" then return map[value:upper()] or value end
        if type(value) ~= "table" then return value end
        local out = {}
        for k, v in pairs(value) do out[k] = recolor(v, map) end
        return out
      end
      local function follow()
        local want = vim.o.background
        if want == current or not palettes[want] then return end
        local map = {}
        for slot, hex in pairs(palettes[current]) do map[hex:upper()] = palettes[want][slot] end
        current = want
        require("mini.base16").setup({ palette = palettes[want] })
        local ok, lualine = pcall(require, "lualine")
        if ok then lualine.setup(recolor(lualine.get_config(), map)) end
        vim.api.nvim_exec_autocmds("ColorScheme", {})
      end
      local group = vim.api.nvim_create_augroup("dither_follow", {})
      vim.api.nvim_create_autocmd("VimEnter", { group = group, callback = follow })
      vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "background", nested = true, callback = follow })
    end
  '';

  programs.zen-browser.profiles.default = {
    settings = {
      "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
      "zen.view.window.scheme" = lib.mkForce 2; # follow the system
    };
    userChrome = zenCss "userChrome";
    userContent = zenCss "userContent";
  };

  gtk = {
    theme = { package = gtkThemes; name = "dither-dark"; };
    gtk4.theme = null;
  };
  xdg.configFile."gtk-4.0/gtk.css".source = gtk4Css;

  systemd.user.services.dither-sync = {
    Unit = {
      Description = "Follow Plasma's light/dark switch in foot and GTK";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      ConditionEnvironment = [ "XDG_CURRENT_DESKTOP=KDE" ];
    };
    Service = {
      ExecStart = lib.getExe sync;
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
  # Every activation rewrites the dconf keys with the static dark values.
  home.activation.ditherSync = lib.hm.dag.entryAfter [ "dconfSettings" "reloadSystemd" ] ''
    XDG_RUNTIME_DIR=''${XDG_RUNTIME_DIR:-/run/user/$(id -u)} \
      run ${pkgs.systemd}/bin/systemctl --user try-restart dither-sync.service || true
  '';
}
