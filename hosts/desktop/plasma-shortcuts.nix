# Plasma global shortcuts on the same physical keys as the Hyprland binds
# (modules/home-manager/wm/hyprland/default.nix). A bind changed there has to be
# changed here too.
#
# Written by HM activation, which runs at boot before the login. kglobalacceld
# lives inside kwin_wayland, reads kglobalshortcutsrc once at start and rewrites
# it from memory, so a switch made from a running session needs a reboot.
#
# Not mirrored, Plasma has no equivalent: SUPER+Space (no tiling, every window
# floats), SUPER+SHIFT+N (opening the notification list has no fixed action id)
# and SUPER+scroll (built in as Meta+Alt+scroll; the Meta variant drags the
# window along).
{ lib, pkgs, ... }:
let
  # Hyprland matches a bind by its position on the first layout (es, QWERTY).
  # KWin matches the symbol the active layout types, and drops Shift when Shift
  # produced that symbol. So each key is written as what it types under
  # us(dvorak): on the es layout the letters and the shifted digits miss.
  # Attribute name = QWERTY key, value = Dvorak letter on that key.
  key = {
    B = "X";
    C = "J";
    D = "E";
    F = "U";
    H = "D";
    J = "H";
    K = "T";
    L = "N";
    P = "L";
    R = "P";
    S = "O";
    V = "K";
  };
  desktops = lib.imap1 (n: shifted: { n = toString n; inherit shifted; })
    [ "!" "@" "#" "$" "%" "^" "&" "*" "(" ];
  perDesktop = f: lib.mergeAttrsList (map f desktops);

  # An empty list unbinds the action. Two actions on one key are not an error for
  # kglobalacceld, the older one silently wins, so Plasma's own defaults on the
  # keys used here are unbound explicitly.
  components = {
    kwin = {
      "Window Close" = [ "Alt+F4" "Meta+${key.C}" ];
      "Window Fullscreen" = [ "Meta+${key.F}" ];

      "Switch Window Left" = [ "Meta+${key.H}" "Meta+Left" ];
      "Switch Window Down" = [ "Meta+${key.J}" "Meta+Down" ];
      "Switch Window Up" = [ "Meta+${key.K}" "Meta+Up" ];
      "Switch Window Right" = [ "Meta+${key.L}" "Meta+Right" ];
      "Window Quick Tile Left" = [ "Meta+Shift+${key.H}" "Meta+Shift+Left" ];
      "Window Quick Tile Bottom" = [ "Meta+Shift+${key.J}" "Meta+Shift+Down" ];
      "Window Quick Tile Top" = [ "Meta+Shift+${key.K}" "Meta+Shift+Up" ];
      "Window Quick Tile Right" = [ "Meta+Shift+${key.L}" "Meta+Shift+Right" ];

      "Edit Tiles" = [ ];
      "Show Desktop" = [ ];
      "Window to Next Screen" = [ ];
      "Window to Previous Screen" = [ ];
    } // perDesktop (d: {
      "Switch to Desktop ${d.n}" = [ "Meta+${d.n}" ];
      "Window to Desktop ${d.n}" = [ "Meta+${d.shifted}" ];
      # ./move-all-windows
      "Move All Windows to Desktop ${d.n}" = [ "Alt+${d.shifted}" ];
    });

    ksmserver."Lock Session" = [ "Screensaver" "Meta+Ctrl+${key.L}" ];

    plasmashell = {
      "activate application launcher" = [ "Meta" "Alt+F1" "Meta+${key.D}" ];
      # Clipboard history
      "show-on-mouse-pos" = [ "Meta+${key.P}" "Meta+Shift+${key.P}" ];
    } // perDesktop (d: { "activate task manager entry ${d.n}" = [ ]; });
  };

  # _launch starts the application, any other name is one of its desktop actions.
  services = {
    "foot.desktop"._launch = [ "Meta+Return" ];
    "focus-zen.desktop"._launch = [ "Meta+${key.B}" ];
    "focus-keepassxc.desktop"._launch = [ "Meta+${key.V}" ];
    # The shortcuts page of System Settings, in place of the cheat-sheet.
    "kcm_keys.desktop"._launch = [ "Meta+F1" ];
    "org.kde.dolphin.desktop"._launch = [ ];
    "org.kde.spectacle.desktop" = {
      _launch = [ ];
      RectangularRegionScreenShot = [ "Print" "Meta+Shift+${key.S}" ];
      ActiveWindowScreenShot = [ "Shift+Print" ];
      CurrentMonitorScreenShot = [ "Ctrl+Print" ];
      FullScreenScreenShot = [ "Meta+Print" ];
      RecordRegion = [ "Meta+Shift+${key.R}" ];
    };
  };

  encode = keys: if keys == [ ] then "none" else lib.concatStringsSep "\t" keys;
  bound = lib.concatMap (c: lib.concatLists (lib.attrValues c))
    (lib.attrValues components ++ lib.attrValues services);
  duplicated = lib.filter (k: lib.count (b: b == k) bound > 1) (lib.unique bound);

  # Same job as launch-or-focus.sh on Hyprland.
  focusOrLaunch = pkgs.writeShellApplication {
    name = "focus-or-launch";
    runtimeInputs = [ pkgs.kdotool ];
    text = ''
      window=$(kdotool search --limit 1 --class "$1")
      if [ -n "$window" ]; then
        exec kdotool windowactivate "$window"
      fi
      shift
      exec "$@"
    '';
  };
  focusEntry = name: args: {
    text = ''
      [Desktop Entry]
      Type=Application
      Name=${name}
      Exec=${lib.getExe focusOrLaunch} ${args}
      NoDisplay=true
    '';
  };
in
{
  assertions = [{
    assertion = duplicated == [ ];
    message = "hosts/desktop/plasma-shortcuts.nix binds these keys twice: ${toString duplicated}";
  }];

  qt.kde.settings = {
    # active,default,friendly name. The owning process registers the last two
    # again at login.
    kglobalshortcutsrc = lib.mapAttrs
      (_: lib.mapAttrs (action: keys: "${encode keys},none,${action}"))
      components // {
      services = lib.mapAttrs (_: lib.mapAttrs (_: encode)) services;
    };
    kwinrc = {
      Desktops.Number = 9;
      Plugins.move-all-windowsEnabled = true;
    };
  };

  xdg.dataFile = {
    # A whole-directory link: KPackage rejects files that resolve outside the
    # package root, which per-file links into the store would.
    "kwin/scripts/move-all-windows".source = ./move-all-windows;
    "kglobalaccel/focus-zen.desktop" = focusEntry "Focus or launch Zen" "^zen zen-beta";
    "kglobalaccel/focus-keepassxc.desktop" = focusEntry "Focus or launch KeePassXC" "keepassxc keepassxc";
  };
}
