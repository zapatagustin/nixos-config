# Two stock panel widgets with the few lines the design needs and their settings
# do not reach. --replace-fail: an upstream change stops the build, instead of
# quietly bringing the stock look back.
{ runCommandLocal, kara, kdePackages }:
{
  # Cells as wide as fixedLen (stock: never narrower than the panel), the radius
  # from its own setting, and desktops with windows told apart from empty ones by
  # the fill and the text, not by a paler version of the current one. Plasma has no
  # colour for that fill, so it travels in a Tooltip role (theme.nix).
  pager = kara.overrideAttrs (old: {
    postFixup = (old.postFixup or "") + ''
      ui=$out/share/plasma/plasmoids/org.dhruv8sh.kara/contents/ui
      substituteInPlace $ui/representations/TextStyle.qml \
        --replace-fail 'Math.max(root.height,cfg.fixedLen)' 'cfg.fixedLen' \
        --replace-fail 'bold: curr_page' 'family: "Noto Sans CJK JP"; bold: curr_page'
      substituteInPlace $ui/highlights/SquareHighlight.qml \
        --replace-fail 'height*0.22' 'cfg.sqHighlightRadius'
      substituteInPlace $ui/Utils.js --replace-fail 'return 0.6' 'return 1'
      substituteInPlace $ui/RepresentationRectangle.qml \
        --replace-fail 'else return cfg.plasmaSemiColors
              ? Kirigami.Theme.highlightColor' 'else return cfg.plasmaSemiColors
              ? tooltip.Kirigami.Theme.neutralTextColor' \
        --replace-fail 'HighlightLoader{}' 'HighlightLoader{}
          Item { id: tooltip; Kirigami.Theme.inherit: false; Kirigami.Theme.colorSet: Kirigami.Theme.Tooltip }' \
        --replace-fail 'else return cfg.plasmaTxtColors
              ? Kirigami.Theme.textColor' 'else return cfg.plasmaTxtColors
              ? (hasWindows ? Kirigami.Theme.textColor : Kirigami.Theme.disabledTextColor)'
    '';
  });

  # Plasma's digital clock under its own id, with a dim, capitalised date, a font
  # size in pixels (points follow the monitor's real density, and a pixel font only
  # looks right at multiples of 16) and no smoothing. The stock QML is compiled into
  # a plugin, so the package is made from the source instead; the C++ modules it
  # imports are the installed ones, of the same version.
  clock =
    let
      id = "org.kde.plasma.digitalclock";
      inherit (kdePackages) plasma-workspace;
    in
    runCommandLocal "dither-clock" { } ''
      mkdir src && tar -xf ${plasma-workspace.src} -C src --strip-components=1 --wildcards '*/applets/digital-clock'
      cd src/applets/digital-clock
      substituteInPlace DigitalClock.qml \
        --replace-fail 'return Qt.locale().toString(d, Plasmoid.configuration.customDateFormat);' \
          'return Qt.locale().toString(d, Plasmoid.configuration.customDateFormat).replace(/[^\s\d]+/g, w => w[0].toUpperCase() + w.slice(1));' \
        --replace-fail 'visible: Plasmoid.configuration.showDate' \
          'visible: Plasmoid.configuration.showDate; color: Kirigami.Theme.disabledTextColor' \
        --replace-fail 'return Math.round(pointSize / 72 * pixelsPerInch)' 'return pointSize' \
        --replace-fail 'id: timeLabel' 'id: timeLabel; antialiasing: false; renderType: Text.NativeRendering' \
        --replace-fail 'id: dateLabel' 'id: dateLabel; antialiasing: false; renderType: Text.NativeRendering'
      substituteInPlace metadata.json --replace-fail '"KPlugin": {' \
        '"KPackageStructure": "Plasma/Applet", "KPlugin": { "Id": "${id}.dither",'

      package=$out/share/plasma/plasmoids/${id}.dither
      install -Dm644 metadata.json -t $package
      install -Dm644 main.xml config.qml -t $package/contents/config
      rm config.qml
      install -Dm644 *.qml -t $package/contents/ui

      # Translations are looked up by id.
      cd ${plasma-workspace}/share/locale
      for mo in */LC_MESSAGES/plasma_applet_${id}.mo; do
        install -Dm644 $mo $out/share/locale/''${mo%.mo}.dither.mo
      done
    '';
}
