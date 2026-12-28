{ lib, username, ... }:
{
  # Generic host for a machine this repo does not know yet: what the mono_os ISO
  # (./iso.nix) installs. The system is built once, before the target exists, so
  # nothing here may depend on its hardware. A machine that needs secrets, wifi
  # profiles or tuning gets its own hosts/<name>.
  imports = [ ../../configuration.nix ];

  # A new machine's SSH host key is not a recipient in .sops.yaml, so nothing
  # can be decrypted there. The declarations stay (home-manager reads the paths,
  # and its wrappers tolerate a missing file); only the decryption is dropped,
  # together with the wifi profiles, which are useless without their PSKs.
  # Once the host key is enrolled (README, "Enrolling a new host"), delete both.
  system.activationScripts.setupSecrets = lib.mkForce "";
  disabledModules = [ ../../modules/networking/wifi.nix ];

  # Display name (boot menu, os-release). Not the host name: systemd drops the
  # underscore from that at runtime, and nh would look for a host "monoos".
  system.nixos.distroName = "mono_os";

  home-manager.users.${username} = {
    # The peers in syncthing.nix are real machines that do not know this one.
    services.syncthing.enable = lib.mkForce false;
    # Unknown panel: only the dithered images are rendered to this size.
    myDesktop.panelResolution = { width = 1920; height = 1080; };
    # Same reason: Hyprland derives the scale from the real panel's DPI.
    myDesktop.internalScale = "auto";
  };
}
