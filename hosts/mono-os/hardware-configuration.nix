# Hand-written, unlike the other hosts' generated copies: labels instead of
# UUIDs, so the same prebuilt system boots from any disk ./install.sh formats.
{
  fileSystems."/" = {
    device = "/dev/disk/by-label/mono_root";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/MONO_BOOT";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  # Storage and USB drivers for whatever the target turns out to be.
  hardware.enableAllHardware = true;
  boot.initrd.availableKernelModules = [ "xhci_pci" "usb_storage" "sd_mod" "vmd" "sdhci_acpi" ];

  # hardware.nix covers Intel; an unknown machine may be either.
  hardware.cpu.amd.updateMicrocode = true;

  nixpkgs.hostPlatform = "x86_64-linux";
}
