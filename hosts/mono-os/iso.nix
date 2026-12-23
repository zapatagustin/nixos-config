# The mono_os installer ISO: a console-only live system carrying the prebuilt
# mono-os toplevel, so installing needs neither a network nor an evaluation.
#
#   nix build .#mono_os-iso    # -> result/iso/mono_os.iso
{ config, lib, pkgs, modulesPath, inputs, target, ... }:
let
  installer = pkgs.writeShellApplication {
    name = "mono-install";
    runtimeInputs = with pkgs; [ dosfstools e2fsprogs gptfdisk util-linux ];
    # Referencing the toplevel here is what puts its closure on the ISO.
    runtimeEnv = {
      SYSTEM = target.config.system.build.toplevel;
      USERNAME = target.config.networking.hostName; # user == host, see mkHost
      KEYMAP = target.config.console.keyMap;
      SOURCE = inputs.self;
      VOLUME = config.isoImage.volumeID;
    };
    text = builtins.readFile ./install.sh;
  };
in
{
  imports = [ "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix" ];

  nixpkgs.hostPlatform = "x86_64-linux";
  system.nixos.distroName = "mono_os";
  image.baseName = lib.mkForce "mono_os";
  isoImage = {
    volumeID = "mono_os";
    # Default is level 19: several times the build time for a slightly smaller file.
    squashfsCompression = "zstd -Xcompression-level 12";
  };

  # Same layout as the installed login screen, or the password typed in the
  # installer would not match the keys pressed there.
  console.keyMap = target.config.console.keyMap;

  environment.systemPackages = [ installer ];
  # Starts by itself on the main console only; leaving it drops to a shell.
  programs.bash.loginShellInit = ''
    if [ "$(tty)" = /dev/tty1 ]; then sudo mono-install || true; fi
  '';
}
