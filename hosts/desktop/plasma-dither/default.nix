# Plasma's look on this host: the dither palette as two global themes, dark and
# light, that Plasma itself switches (by hand or on schedule).
#
# stylix.targets.kde is not used: it pins LookAndFeelPackage as immutable and
# carries a single scheme, so it would block the switch.
#
# The keys a global theme sets (colour scheme, decoration, Plasma Style) must stay
# out of qt.kde.settings: every activation would undo the user's choice.
{ config, lib, pkgs, ... }:
let
  tokens = import ../../../modules/theme/tokens.nix pkgs;
  theme = pkgs.callPackage ./theme.nix {
    dark = config.lib.stylix.colors.withHashtag;
    light = config.lib.dither.light.withHashtag;
    font = ../../../modules/theme/fonts/PxPlus_IBM_VGA8.ttf;
    cursorTheme = tokens.cursor.name;
  };

  applets = pkgs.callPackage ./applets.nix { };

  layout = "${config.xdg.configHome}/plasma-org.kde.plasma.desktop-appletsrc";
  stamp = "${config.xdg.stateHome}/dither/setup-v3";
  panelScript = pkgs.replaceVars ./panel.js {
    wallpaper = "file://${config.home.profileDirectory}/share/wallpapers/dither-planets/";
    pixelFont = tokens.fonts.monospace.name;
  };
in
{
  imports = [ ./apps.nix ];

  # The pager replaces the stock one, whose thumbnails for nine desktops fill the
  # panel. The swap is by hand: panel.js only configures it.
  home.packages = [ theme applets.pager applets.clock ];

  # The pair that Plasma's light/dark switch and its day/night schedule choose from
  # (System Settings, Quick Settings). Which one is active stays the user's.
  qt.kde.settings = {
    kdeglobals = {
      KDE = {
        DefaultDarkLookAndFeel = "dither-dark";
        DefaultLightLookAndFeel = "dither-light";
      };
      General = lib.genAttrs [ "font" "menuFont" "toolBarFont" ]
        (_: "${tokens.fonts.sansSerif.name},9.75,-1,5,400,0,0,0,0,0,0,0,0,0,0,1");
    };
    plasmanotifyrc.Notifications.PopupPosition = "TopRight";
  };

  # Once: the theme, the panel and the wallpaper are state Plasma owns, and the
  # user keeps editing them. The previous layout stays beside it as *.before-dither-v3.
  # A new stamp name makes it run once more, and starts from the dark theme again.
  systemd.user.services.dither-setup = {
    Unit = {
      Description = "Apply the dither theme and panel layout to Plasma (once)";
      After = [ "plasma-plasmashell.service" ];
      PartOf = [ "graphical-session.target" ];
      ConditionEnvironment = [ "XDG_CURRENT_DESKTOP=KDE" ];
      ConditionPathExists = "!${stamp}";
      StartLimitIntervalSec = 300;
      StartLimitBurst = 10;
    };
    Service = {
      Type = "oneshot";
      Restart = "on-failure";
      RestartSec = 5;
      ExecStart = lib.getExe (pkgs.writeShellApplication {
        name = "dither-setup";
        runtimeInputs = with pkgs; [ glib coreutils systemd kdePackages.plasma-workspace ];
        text = ''
          gdbus wait --session --timeout 60 org.kde.plasmashell
          if [ -e "${layout}" ] && [ ! -e "${layout}.before-dither-v3" ]; then
            cp "${layout}" "${layout}.before-dither-v3"
          fi
          # Fails while plasmashell is still loading (panel.js); then nothing else runs.
          busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell \
            evaluateScript s "$(cat ${panelScript})"
          plasma-apply-lookandfeel -a dither-dark
          mkdir -p "$(dirname "${stamp}")"
          touch "${stamp}"
        '';
      });
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
