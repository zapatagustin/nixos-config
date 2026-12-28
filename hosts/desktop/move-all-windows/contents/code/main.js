// Registered without a key: plasma-shortcuts.nix assigns them.
for (let n = 1; n <= 9; n++) {
    const name = "Move All Windows to Desktop " + n;
    registerShortcut(name, name, "", () => {
        const source = workspace.currentDesktop;
        const target = workspace.desktops[n - 1];
        if (!target || target === source) {
            return;
        }
        for (const w of workspace.windowList()) {
            // Windows on all desktops report an empty list, so they stay put.
            if ((w.normalWindow || w.dialog) && w.desktops.includes(source)) {
                w.desktops = [target];
            }
        }
    });
}
