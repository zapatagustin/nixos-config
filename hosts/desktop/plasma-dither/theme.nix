# The Plasma package: two global themes over one decoration, one Plasma Style and
# one wallpaper. Only the colour scheme differs between dark and light.
#
# Store files all carry mtime 1, which KSvg uses to invalidate its element cache:
# after changing frame.svg, remove ~/.cache/ksvg-elements* and restart plasmashell.
{ lib, runCommandLocal, callPackage, writeText, replaceVars, dark, light, font, cursorTheme }:
let
  json = name: value: writeText name (builtins.toJSON value);

  # Ink on gold reads on both themes, so the selection does not change.
  gold = dark.base0A;
  black = dark.base00;

  variants = {
    dark = { id = "dither-dark"; scheme = "DitherDark"; name = "Dither Dark"; icons = "breeze-dark"; c = dark; ink = dark.base04; shadow = dark.base03; contrast = "0.25"; };
    light = { id = "dither-light"; scheme = "DitherLight"; name = "Dither Light"; icons = "breeze"; c = light; ink = black; shadow = black; contrast = "0.8"; };
  };

  colorScheme = { scheme, name, c, ink, shadow, contrast, ... }:
    let
      set = attrs: {
        BackgroundNormal = c.base01;
        BackgroundAlternate = c.base02;
        ForegroundNormal = c.base06;
        ForegroundInactive = c.base0D;
        ForegroundActive = c.base0A;
        ForegroundLink = c.base0A;
        ForegroundVisited = c.base0E;
        ForegroundNegative = c.base09;
        ForegroundNeutral = c.base0A;
        ForegroundPositive = c.base0B;
        DecorationFocus = gold;
        DecorationHover = gold;
      } // attrs;
      onGold = lib.genAttrs [ "Normal" "Inactive" "Active" "Link" "Visited" "Negative" "Neutral" "Positive" ] (_: black);
    in
    writeText "${scheme}.colors" (lib.generators.toINI { } {
      General = { ColorScheme = scheme; Name = name; };
      KDE = { contrast = 4; frameContrast = contrast; };
      "Colors:Window" = set { };
      "Colors:View" = set { BackgroundNormal = c.base00; BackgroundAlternate = c.base01; };
      "Colors:Button" = set { };
      "Colors:Header" = set { };
      "Colors:Header][Inactive" = set { };
      "Colors:Selection" = set ({ BackgroundNormal = gold; BackgroundAlternate = gold; }
        // lib.mapAttrs' (n: lib.nameValuePair "Foreground${n}") onGold);
      # The decoration roles carry the frame's ink and shadow (frame.svg).
      "Colors:Tooltip" = set { DecorationFocus = ink; DecorationHover = shadow; };
      # Logout and lock screens: dark in both themes, as Breeze does.
      "Colors:Complementary" = set {
        BackgroundNormal = black;
        BackgroundAlternate = dark.base01;
        ForegroundNormal = dark.base06;
        ForegroundInactive = dark.base0D;
        ForegroundActive = gold;
        ForegroundLink = gold;
        ForegroundVisited = dark.base0E;
        ForegroundNegative = dark.base09;
        ForegroundNeutral = gold;
        ForegroundPositive = dark.base0B;
      };
      WM = {
        activeBackground = c.base01;
        activeForeground = c.base06;
        activeBlend = ink;
        inactiveBackground = c.base01;
        inactiveForeground = c.base04;
        inactiveBlend = ink;
      };
      # Breeze's own values: an effect left out is applied as empty.
      "ColorEffects:Disabled" = {
        Color = "56,56,56";
        ColorAmount = 0;
        ColorEffect = 0;
        ContrastAmount = "0.65";
        ContrastEffect = 1;
        IntensityAmount = "0.1";
        IntensityEffect = 2;
      };
      "ColorEffects:Inactive" = {
        ChangeSelectionColor = false;
        Color = "112,111,110";
        ColorAmount = "0.025";
        ColorEffect = 2;
        ContrastAmount = "0.1";
        ContrastEffect = 2;
        Enable = false;
        IntensityAmount = 0;
        IntensityEffect = 0;
      };
    });

  lookAndFeel = { id, scheme, name, icons, ... }: {
    metadata = json "metadata.json" {
      KPackageStructure = "Plasma/LookAndFeel";
      KPlugin = { Id = id; Name = name; Description = "The dither palette"; };
    };
    defaults = writeText "defaults" ''
      [kdeglobals][KDE]
      widgetStyle=Breeze

      [kdeglobals][General]
      ColorScheme=${scheme}

      [kdeglobals][Icons]
      Theme=${icons}

      [plasmarc][Theme]
      name=dither

      [kwinrc][org.kde.kdecoration2]
      library=org.kde.kwin.aurorae
      theme=dither

      [kcminputrc][Mouse]
      cursorTheme=${cursorTheme}

      [Wallpaper]
      Image=dither-planets
    '';
  };

  installVariant = v:
    let l = lookAndFeel v; in ''
      install -Dm644 ${colorScheme v} $out/share/color-schemes/${v.scheme}.colors
      install -Dm644 ${l.metadata} $out/share/plasma/look-and-feel/${v.id}/metadata.json
      install -Dm644 ${l.defaults} $out/share/plasma/look-and-feel/${v.id}/contents/defaults
    '';

  style = json "metadata.json" {
    KPlugin = { Id = "dither"; Name = "Dither"; Version = "1"; };
    X-Plasma-API = "5.0";
  };
  decoration = json "metadata.json" {
    KPackageStructure = "KWin/Decoration";
    KPlugin = { Id = "dither"; Name = "Dither"; };
  };
  frame = margin: replaceVars ./frame.svg { inherit margin; };
  wallpaper = callPackage ./wallpaper.nix { inherit dark light font; };
in
runCommandLocal "dither-plasma" { passthru = { inherit wallpaper; }; } ''
  ${installVariant variants.dark}
  ${installVariant variants.light}

  # No "colors" file in the style: with one it would stop following the scheme.
  # solid/ is what the panel shows when it is opaque.
  style=$out/share/plasma/desktoptheme/dither
  install -Dm644 ${style} $style/metadata.json
  for root in $style $style/solid; do
    install -Dm644 ${frame "4"} $root/widgets/panel-background.svg
    install -Dm644 ${frame "8"} $root/dialogs/background.svg
  done

  deco=$out/share/kwin/decorations/dither
  install -Dm644 ${decoration} $deco/metadata.json
  install -Dm644 -t $deco/contents/ui ${./decoration}/*.qml

  mkdir -p $out/share/wallpapers
  cp -r ${wallpaper}/share/wallpapers/dither-planets $out/share/wallpapers/
''
