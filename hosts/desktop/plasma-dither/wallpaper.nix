# The two planets behind the desktop, as ONE Plasma wallpaper package: Mars in
# contents/images_dark, Saturn in contents/images. Plasma picks the side that
# matches the active colour scheme.
#
# Both sources are NASA, public domain:
#   Mars, Valles Marineris hemisphere, Viking Orbiter mosaic (NASA/USGS, PIA04304)
#   https://commons.wikimedia.org/wiki/File:Mars_Valles_Marineris.jpeg
#   Saturn during equinox, Cassini (NASA/JPL/Space Science Institute)
#   https://commons.wikimedia.org/wiki/File:Saturn_during_Equinox.jpg
{ lib, callPackage, runCommand, fetchurl, imagemagick, writeText, dark, light, font }:
let
  width = 1920;
  height = 1080;
  dither = callPackage ../../../modules/theme/dore-dither.nix { };

  # The source blacks are not 0, so -level crushes them first; without it the
  # picture's own rectangle shows up as a grid of stray dots.
  mars = dither {
    name = "mars";
    plate = fetchurl {
      url = "https://upload.wikimedia.org/wikipedia/commons/5/56/Mars_Valles_Marineris.jpeg";
      hash = "sha256-wuhH7bK9E45tFPAwrxS3OV66esqFe/F6S0uBI/Qyhuw=";
    };
    inherit width height;
    bg = dark.base00;
    fg = dark.base09;
    prepare = "-level 12%,88% -resize 460x460 -clahe 25x25%+128+3 -level 10%,95% -clamp "
      + "-background black -gravity center -extent 960x540+0+10 +level 0,99%";
  };

  # A negative, like an astronomical plate: ink on paper instead of a black sky.
  # Tilted so the rings clear the usual window positions.
  saturn = dither {
    name = "saturn";
    plate = fetchurl {
      url = "https://upload.wikimedia.org/wikipedia/commons/c/c7/Saturn_during_Equinox.jpg";
      hash = "sha256-lGEKbkg9i2oSBtOnkp4SBVU3zQhfQkfqzNF/uZIFYs8=";
    };
    inherit width height;
    bg = dark.base00;
    fg = light.base01;
    prepare = "-level 6%,96% -background black -rotate -14 -clamp -fuzz 4% -trim +repage "
      + "-resize 800x -gravity center -extent 960x540+0-22 -clamp -negate +level 0,99%";
  };

  metadata = writeText "metadata.json" (builtins.toJSON {
    KPackageStructure = "Wallpaper/Images";
    KPlugin = {
      Id = "dither-planets";
      Name = "Dither planets";
      License = "Public Domain";
      Authors = [{ Name = "NASA/USGS, NASA/JPL/Space Science Institute"; }];
    };
  });

  # Captions sit at native size, outside the 2x dot grid, in the 8x16 pixel font.
  caption = src: ink: text: out: ''
    magick ${src} -font ${font} -pointsize 16 +antialias -fill '#${lib.removePrefix "#" ink}' \
      -gravity south -annotate +0+76 '${text}' -type Palette PNG8:${out}
  '';
in
runCommand "dither-planets-wallpaper" { nativeBuildInputs = [ imagemagick ]; } ''
  pkg=$out/share/wallpapers/dither-planets
  mkdir -p $pkg/contents/images $pkg/contents/images_dark
  cp ${metadata} $pkg/metadata.json
  ${caption mars dark.base05 "Marte. Valles Marineris. Viking, NASA/USGS"
    "$pkg/contents/images_dark/${toString width}x${toString height}.png"}
  ${caption saturn dark.base00 "Saturno en equinoccio. Cassini, NASA/JPL/SSI"
    "$pkg/contents/images/${toString width}x${toString height}.png"}
''
