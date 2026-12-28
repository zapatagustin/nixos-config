_: {
  # Sound settings
  security.rtkit.enable = true;
  services.pulseaudio.enable = false;
  # Never suspend the HDA codec. The kernel default
  # (CONFIG_SND_HDA_POWER_SAVE_DEFAULT=10) does so after 10 s idle, and speakers
  # on the jack hiss until the next playback wakes it (seen on desktop, ALC897).
  # TLP rewrites this at runtime: keep its SOUND_POWER_SAVE_* at 0 (hardware.nix).
  boot.extraModprobeConfig = "options snd_hda_intel power_save=0";
  # CLI is wpctl (wireplumber) + pipewire's pulse shim — no full pulseaudio pkg needed
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
    # No sink priority rules: stock wireplumber already ranks USB sinks
    # (dock 3.5mm jack, USB-C dongle: 1109) above the built-in card (1009).
    # A sink picked by hand with `wpctl set-default` is remembered in
    # ~/.local/state/wireplumber/default-nodes and overrides that ranking.
  };
}
