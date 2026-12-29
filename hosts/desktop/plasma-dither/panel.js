// Runs once inside plasmashell (default.nix, dither-setup.service). It only
// configures widgets that are already on the panel: it adds and removes nothing.
const wallpaper = "@wallpaper@";
const pixelFont = "@pixelFont@";

// plasmashell answers on the bus before it has loaded its layout. Fail, so that the
// service tries again, instead of configuring nothing.
if (desktops().length === 0)
    throw new Error("plasmashell has not loaded its layout yet");

function set(widget, group, values) {
    widget.currentConfigGroup = [group];
    for (const key in values)
        widget.writeConfig(key, values[key]);
}

for (const panel of panels()) {
    for (const pager of panel.widgets("org.dhruv8sh.kara")) {
        // Text labels, Chinese numerals, a rounded fill on the current desktop.
        set(pager, "general", { type: 1, highlightType: 2, spacing: 2 });
        set(pager, "type2", { labelSource: 7, fixedLen: 26 });
        // Dark ink on the gold fill in both themes; the rest follows the scheme.
        set(pager, "appearance", { defaultAltTextColors: false, altColor: "#16130D" });
        set(pager, "highlights", { sqDefaultSize: false, sqHighlightWidth: 26, sqHighlightHeight: 26, sqHighlightRadius: 4 });
        pager.reloadConfig();
    }
    for (const clock of panel.widgets("org.kde.plasma.digitalclock")) {
        set(clock, "Appearance", {
            autoFontAndSize: false, fontFamily: pixelFont, fontSize: 12, use24hFormat: 2,
            // The trailing spaces are the gap to the time.
            showDate: true, dateDisplayFormat: 1, dateFormat: "custom", customDateFormat: "ddd d MMM  "
        });
        clock.reloadConfig();
    }
}

for (const desktop of desktops()) {
    desktop.wallpaperPlugin = "org.kde.image";
    desktop.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    desktop.writeConfig("Image", wallpaper);
    desktop.reloadConfig();
}
