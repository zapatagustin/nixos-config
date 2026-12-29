# Breeze's icons in the design's inks: line glyphs for the applications, its own
# folders and documents, and everything else reduced to four tones.
#
# Breeze paints folders with the accent, which KDE takes from the selection: they
# would be as gold as whatever is selected. Here the colours are fixed, one theme
# for each palette.
{ lib, runCommandLocal, writeText, kdePackages, python3, fetchFromGitea, fetchFromGitHub }:
let
  # Line icons for applications (GPL-3.0). The Linux port names them after the
  # programs; the Android set it is made from has a few that the port lacks.
  arcticons = fetchFromGitea {
    domain = "codeberg.org";
    owner = "Arcticons";
    repo = "Arcticons-Linux";
    rev = "36467d827930feabdfbda149576c9620cb5cb48c";
    hash = "sha256-xOw3bh7OwcNsGR50QLw0T8sWN/DsyTgwJMukOfjEQac=";
  };
  # Sorted by the attribute name, which is part of the hash.
  fromAndroid = {
    aethersx2 = "PCSX2";
    elisa = "elisa";
    feishin = "feishin";
    jellyfin = "org.jellyfin.JellyfinDesktop";
    microsoft_teams = "teams-for-linux";
    moonlight = "moonlight";
    nixos = "nix-snowflake";
    nuvio = "com.nuvio.media.desktop";
    tidal = "sone";
    wallet = "kwalletmanager";
    whatsapp = "com.rtosta.zapzap";
  };
  android = fetchFromGitHub {
    owner = "Arcticons-Team";
    repo = "Arcticons";
    rev = "23b28569cbaf9a8502e923149bca51632a4dbdf4"; # 16.0.0
    hash = "sha256-JC8UeRsMy5Q3qIwBdxPAnWi01Pb2wsf5rONn03YPJ+o=";
    nonConeMode = true;
    sparseCheckout = map (n: "/icons/black/${n}.svg") (lib.attrNames fromAndroid);
  };
  # Programs installed here whose icon has another name in the set, or a relative.
  aliases = {
    akonadiconsole = "kmail";
    cursor = "co.anysphere.cursor";
    "dev.zellij.Zellij" = "utilities-terminal";
    "io.github.kaii_lb.Overskride" = "bluetooth";
    kitty = "utilities-terminal";
    kontact = "kmail";
    kontact-import-wizard = "kmail";
    ktnef = "kmail";
    limo = "r2modman";
    nvim = "vim";
    "org.pwmt.zathura" = "okular";
    steamtinkerlaunch = "steam";
    xarchiver = "ark";
  };
in
{ id, name, base, tones, smallTones, folder, paper, ink }:
let
  svg = box: body: writeText "icon.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="${box}">
      <style id="current-color-scheme" type="text/css">.ColorScheme-Text { color: ${paper}; }</style>
      ${body}
    </svg>
  '';
  # Drawn on a 16px grid, in the text colour.
  glyph = box: d: svg box ''<path class="ColorScheme-Text" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="square" d="${d}"/>'';
  # 20px of glyph in the task manager's 22px icon.
  app = glyph "-0.8 -0.8 17.6 17.6";
  dolphin = app "M2 4h4l1.5 1.5H14V13H2z";
  disk = app "M2 4h12v8H2zM6 4v8M11 10h.01";
  apps = {
    foot = app "M2 3h12v10H2zM4.5 6l2 2-2 2M8.5 10h3";
    "org.kde.dolphin" = dolphin;
    "org.xfce.thunar" = dolphin;
    "org.xfce.volman" = disk;
    gparted = disk;
    zen-browser = app "M8 2v12M2 8h12M3 3h10v10H3z";
    preferences-system = app "M8 5.5v5M5.5 8h5M3 3h10v10H3z";
    help-browser = app "M3 3h10v10H3zM6.5 6h3v2H8v.5M8 10.5h.01";
    hwinfo = app "M3 3h10v10H3zM8 7.5v3M8 5.5h.01";
    kmenuedit = app "M3 3h10v10H3zM5.5 6h5M5.5 8h5M5.5 10h3";
    wine = app "M5 2h6v3L9 8H7L5 5zM8 8v5M6 13.5h4";
    winetricks = app "M5 2h6v3L9 8H7L5 5zM8 8v5M6 13.5h4";
    "com.heroicgameslauncher.hgl" = app "M3 3h10v6l-5 5-5-5z";
    "dev.lizardbyte.app.Sunshine" = app "M6 6h4v4H6zM8 2v1M8 13v1M2 8h1M13 8h1M4 4h.01M12 4h.01M4 12h.01M12 12h.01";
    "io.github.ilya_zlobintsev.LACT" = app "M2 4h12v7H2zM6.5 6h3v3h-3zM5 11v2M8 11v2M11 11v2";
    # 22px of glyph in the launcher's 32px icon.
    dither-menu = glyph "-3.64 -3.64 23.28 23.28" "M2 4h12M2 8h12M2 12h12";
  };
  folderIcon = svg "0 0 22 22" ''<g shape-rendering="crispEdges"><path d="M1 4h8v2h12v13H1z" fill="${folder}"/><path d="M1 9h20v1H1z" fill="${ink}"/></g>'';
  documentIcon = svg "0 0 22 22" ''<g shape-rendering="crispEdges"><path d="M4 2h10v4h4v14H4z" fill="${paper}"/><path d="M14 2l4 4h-4zM7 10h8v1H7zM7 13h8v1H7zM7 16h5v1H7z" fill="${ink}"/></g>'';
  # Listed before Breeze's directories: the first one that covers the size wins.
  own = {
    apps = { Context = "Applications"; Size = 22; MinSize = 8; };
    places = { Context = "Places"; Size = 64; MinSize = 32; };
    mimetypes = { Context = "MimeTypes"; Size = 64; MinSize = 32; };
  };
  sections = writeText "sections" (lib.generators.toINI { } (lib.mapAttrs'
    (dir: attrs: lib.nameValuePair "dither/${dir}" (attrs // { Type = "Scalable"; MaxSize = 512; }))
    own));
in
runCommandLocal id { nativeBuildInputs = [ python3 ]; } ''
  theme=$out/share/icons/${id}
  recolor="python3 ${./recolor.py}"

  # All of Breeze, not just an Inherits: the loader shortens a name it does not find
  # ("audio-volume-high" ends as "audio-x-generic") and tries every short form in
  # one theme before it looks at the next.
  mkdir -p $out/share/icons
  cp -r --no-preserve=mode ${kdePackages.breeze-icons}/share/icons/${base} $theme
  sed -i -e '/^Name\[/d; /^Comment/d; s/^Name=.*/Name=${name}/; s/^Inherits=.*/Inherits=${base},breeze,hicolor/' \
    -e 's#^Directories=#&${lib.concatMapStrings (dir: "dither/${dir},") (lib.attrNames own)}#' \
    $theme/index.theme
  cat ${sections} >> $theme/index.theme
  grep -q '^Directories=dither/' $theme/index.theme
  mkdir -p $theme/dither/{apps,places,mimetypes}
  cd $theme/dither

  # Every fixed colour of Breeze turns to a tone. Its small icons are thin lines, so
  # they do without the tone closest to the background. The accent stays apart: it
  # only paints folder bodies.
  find $theme -mindepth 2 -maxdepth 2 -type d ! -path '*/dither/*' | while read -r dir; do
    case $dir in
      */8 | */12 | */16 | */22 | */24) $recolor tones $dir ${lib.escapeShellArgs smallTones} ;;
      *) $recolor tones $dir ${lib.escapeShellArgs tones} ;;
    esac
  done
  cp -r $theme/places/64/* places/
  find places -type f -exec sed -i 's/class="ColorScheme-Accent"/color="${folder}"/g' {} +
  for name in folder inode-directory; do
    install -m644 ${folderIcon} places/$name.svg
  done
  for name in text-plain text-x-generic text-markdown text-x-nix application-toml; do
    install -m644 ${documentIcon} mimetypes/$name.svg
  done

  set=${arcticons}/arcticons-dark/scalable/apps
  find $set -type f -name '*.svg' -exec $recolor lines apps "${paper}" 3 {} +
  find $set -type l -exec cp -P {} apps/ \;
  mkdir android
  $recolor lines android "${paper}" 3 ${android}/icons/black/*.svg
  ${lib.concatStrings (lib.mapAttrsToList (n: icon: "cp android/${n}.svg apps/${icon}.svg\n") fromAndroid)}
  rm -r android
  ${lib.concatStrings (lib.mapAttrsToList (icon: n: "test -e apps/${n}.svg\nln -s ${n}.svg apps/${icon}.svg\n") aliases)}
  ${lib.concatStrings (lib.mapAttrsToList (n: f: "rm -f apps/${n}.svg; install -m644 ${f} apps/${n}.svg\n") apps)}
  # Aliases of an icon that was not copied: Breeze's own copy answers.
  find -L . -type l -delete
''
