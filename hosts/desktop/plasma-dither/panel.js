// Runs once inside plasmashell (default.nix, dither-setup.service). It configures
// the widgets already on the panel, trades the stock clock for the one of
// applets.nix, in the same place, takes out the show-desktop strip, pins foot, the
// file manager and Zen in the task bar, over whatever was pinned, and centres it.
const wallpaper = "@wallpaper@";
const pixelFont = "@pixelFont@";

// plasmashell answers on the bus before it has loaded its layout. Fail, so that the
// service tries again, instead of configuring nothing.
if (desktops().length === 0)
    throw new Error("plasmashell has not loaded its layout yet");

// addWidget answers an unknown id with a placeholder, not an error, and by then the
// stock clock would be gone.
const ditherClock = "org.kde.plasma.digitalclock.dither";
if (!knownWidgetTypes.includes(ditherClock))
    throw new Error(ditherClock + " is not installed");

function set(widget, group, values) {
    widget.currentConfigGroup = [group];
    for (const key in values)
        widget.writeConfig(key, values[key]);
}

for (const panel of panels()) {
    for (const stock of panel.widgets("org.kde.plasma.digitalclock")) {
        const clock = panel.addWidget(ditherClock);
        if (clock instanceof Error)
            throw clock;
        clock.index = stock.index;
        stock.remove();
    }
    for (const strip of panel.widgets("org.kde.plasma.showdesktop"))
        strip.remove();

    for (const menu of panel.widgets("org.kde.plasma.kickoff")) {
        set(menu, "General", { icon: "dither-menu" });
        menu.reloadConfig();
    }
    for (const tasks of panel.widgets("org.kde.plasma.icontasks")) {
        // Buttons are as wide as the panel is tall (46) plus this many times the side
        // margins of tasks.svg (4 + 4): -1 makes them 38.
        set(tasks, "General", {
            iconSpacing: -1,
            fill: false,
            launchers: ["applications:foot.desktop", "preferred://filemanager", "applications:zen-beta.desktop"]
        });
        tasks.reloadConfig();
        // Two flexible spacers centre what is between them on the whole panel.
        if (panel.widgets("org.kde.plasma.panelspacer").length === 0) {
            const index = tasks.index;
            panel.addWidget("org.kde.plasma.panelspacer").index = index;
            panel.addWidget("org.kde.plasma.panelspacer").index = index + 2;
        }
    }
    for (const pager of panel.widgets("org.dhruv8sh.kara")) {
        // Text labels, Chinese numerals, a rounded fill on the current desktop.
        set(pager, "general", { type: 1, highlightType: 2, spacing: 2 });
        set(pager, "type2", { labelSource: 7, fixedLen: 26, fontSize: 16, activeFontSize: 16, activeBold: false });
        // Dark ink on the gold fill in both themes; the rest follows the scheme.
        set(pager, "appearance", { defaultAltTextColors: false, altColor: "#16130D" });
        set(pager, "highlights", { sqDefaultSize: false, sqHighlightWidth: 26, sqHighlightHeight: 26, sqHighlightRadius: 4 });
        pager.reloadConfig();
    }
    for (const clock of panel.widgets(ditherClock)) {
        set(clock, "Appearance", {
            autoFontAndSize: false, fontFamily: pixelFont, fontSize: 16, use24hFormat: 2,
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
