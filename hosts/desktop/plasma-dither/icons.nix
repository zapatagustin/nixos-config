# Breeze's icons with the design's folders, documents and line glyphs.
#
# Breeze paints folders with the accent, which KDE takes from the selection: they
# would be as gold as whatever is selected. Here the folder and paper colours are
# fixed, one theme for each palette.
{ lib, runCommandLocal, writeText, kdePackages }:
{ id, name, base, folder, paper, ink }:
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
  apps = {
    foot = app "M2 3h12v10H2zM4.5 6l2 2-2 2M8.5 10h3";
    "org.kde.dolphin" = app "M2 4h4l1.5 1.5H14V13H2z";
    zen-browser = app "M8 2v12M2 8h12M3 3h10v10H3z";
    preferences-system = app "M8 5.5v5M5.5 8h5M3 3h10v10H3z";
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
runCommandLocal id { } ''
  theme=$out/share/icons/${id}
  breeze=${kdePackages.breeze-icons}/share/icons/${base}
  mkdir -p $theme/dither/{apps,places,mimetypes}

  # All of Breeze, not just an Inherits: the loader shortens a name it does not find
  # ("audio-volume-high" ends as "audio-x-generic") and tries every short form in
  # one theme before it looks at the next.
  ln -s $breeze/*/ $theme/
  sed -e '/^Name\[/d; /^Comment/d; s/^Name=.*/Name=${name}/; s/^Inherits=.*/Inherits=${base},breeze,hicolor/' \
    -e 's#^Directories=#&${lib.concatMapStrings (dir: "dither/${dir},") (lib.attrNames own)}#' \
    $breeze/index.theme > $theme/index.theme
  cat ${sections} >> $theme/index.theme
  grep -q '^Directories=dither/' $theme/index.theme

  # Folders and documents. The accent only paints folder bodies; white and
  # near-white, only paper.
  cd $theme/dither
  cp -r --no-preserve=mode $breeze/places/64/*folder* places/
  cp -r --no-preserve=mode $breeze/mimetypes/64/text-* mimetypes/
  find places -type f -exec sed -i 's/class="ColorScheme-Accent"/color="${folder}"/g' {} +
  find mimetypes -type f -exec sed -i 's/fill="#\(ffffff\|eeeeee\|fbfbfb\|fff\|eee\)"/fill="${paper}"/g' {} +
  for name in folder inode-directory; do
    install -m644 ${folderIcon} places/$name.svg
  done
  for name in text-plain text-x-generic text-markdown text-x-nix application-toml; do
    install -m644 ${documentIcon} mimetypes/$name.svg
  done
  ${lib.concatStrings (lib.mapAttrsToList (n: f: "install -m644 ${f} apps/${n}.svg\n") apps)}
  # Aliases of an icon that was not copied: Breeze's own copy answers.
  find -L . -type l -delete
''
