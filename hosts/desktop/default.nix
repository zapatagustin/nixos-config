{ config, lib, pkgs, username, ... }:
let
  # This node's tailnet address. Container ports are published on it explicitly
  # (see myContainers.publishAddresses). /var/lib/tailscale was NOT carried over
  # in the 2026-10 reinstall, so this is the fresh login's address (2026-10-25).
  tailnetAddress = "100.70.43.27";

  # Local Qwen weights: bartowski's Q3_K_M of OpenUncensored/Qwen4-35B-A3B-Uncensored
  # (repo bartowski/OpenUncensored_Qwen4-35B-A3B-Uncensored-GGUF, sha256 f9f6ec43...).
  # 29.7G on disk, ~18G resident: the other 11.5G is the per-layer n-gram table,
  # which llama.cpp reads from the file on demand. On the NVMe and NOT on
  # /mnt/datos: llama-server mmaps the file and 16G of RAM cannot hold the
  # ~10G of CPU-side experts next to the desktop, so tokens page-fault
  # into the file. From the WD10EZEX HDD the previous Qwen3.6 weights measured
  # 0.27 tok/s (iowait ~40%); from the NVMe the same config did 23 tok/s and
  # loaded in 25s instead of 5min.
  # Rollback: qwen3.6-35b-a3b-uncensored-iq4_xs.gguf is still in the same
  # directory, with its cold copy in /mnt/datos/models/.
  qwenModel = "/home/${username}/models/qwen4-35b-a3b-uncensored-q3_k_m.gguf";
  # Vision projector from the HauhauCS Qwen3.6 repo. It does NOT match the Qwen4
  # weights above: those need mmproj-OpenUncensored_Qwen4-35B-A3B-Uncensored-f16.gguf
  # from the bartowski repo (not downloaded). Without a projector llama-server
  # rejects every image part with "image input is not supported", which opencode
  # shows as an error on any message with an attachment. f16 is the only quant
  # published; ~0.9G, loaded next to the LLM.
  # disabled until image input is needed (see --mmproj in llama-server below):
  # qwenMmproj = "/home/${username}/models/mmproj-qwen3.6-35b-a3b-uncensored-f16.gguf";

  # llama.cpp 1.2.0 builds its own Shaderc and downloads the sources at build
  # time, which the Nix sandbox blocks. This hands it the nixpkgs sources instead,
  # laid out like Shaderc's utils/git-sync-deps would.
  # ecomono: copy of NixOS/nixpkgs#605331. Once the locked nixpkgs has it, delete
  # this binding and use pkgs.llama-cpp-vulkan in llama-server below.
  llama-cpp-vulkan = pkgs.llama-cpp-vulkan.overrideAttrs (old: {
    nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.python3 ];
    cmakeFlags = old.cmakeFlags ++ [
      (lib.cmakeFeature "GGML_VULKAN_SHADERC_SOURCE_DIR" "${pkgs.runCommand "llama-cpp-shaderc-sources" { } ''
        cp -r --no-preserve=mode ${pkgs.shaderc.src} $out
        ln -s ${pkgs.glslang.src} $out/third_party/glslang
        ln -s ${pkgs.spirv-tools.src} $out/third_party/spirv-tools
        ln -s ${pkgs.spirv-headers.src} $out/third_party/spirv-headers
      ''}")
    ];
  });
in
{
  imports = [ ../../configuration.nix ];

  # Ryzen 5 5600G + RX 6700 (Navi 22, 10G) tower, single 1920x1080 HDMI-A-1 monitor.
  # Not a dock host: multiMonitor stays at its default (false).
  home-manager.users.${username} = {
    imports = [ ./plasma-shortcuts.nix ./plasma-dither ];
    myDesktop.panelResolution = { width = 1920; height = 1080; };
    home.packages = with pkgs; [
      bitwarden-desktop
      qbittorrent
      transmission_4
      haruna
      code-cursor
      vscode
      lazygit
      meld
      kdePackages.filelight
      overskride
    ];

    # Plasma's plasma-workspace.target BindsTo graphical-session.target, so every
    # unit the shared hyprland module hangs off that target would also start under
    # Plasma: the bar over Plasma's panel, hypridle locking with hyprlock and
    # suspending behind powerdevil, hyprpaper, duplicate audio notifications.
    # uwsm exports XDG_CURRENT_DESKTOP=Hyprland to the user manager before the
    # target is reached; Plasma exports KDE. keepassxc is left running in both.
    # mkForce: hypridle/hyprpaper already carry HM's own "WAYLAND_DISPLAY" one.
    systemd.user.services = lib.genAttrs [ "quickshell" "audio-device-watcher" "hypridle" "hyprpaper" ] (_: {
      Unit.ConditionEnvironment = lib.mkForce [ "WAYLAND_DISPLAY" "XDG_CURRENT_DESKTOP=Hyprland" ];
    });

    # home.nix's qt.platformTheme "gtk3" exports QT_QPA_PLATFORMTHEME globally
    # (hm-session-vars and environment.d). Qt tries that before the desktop's own
    # theme, so under Plasma it would replace plasma-integration's "kde" theme.
    # Here it is scoped to the Hyprland session through uwsm's per-desktop env file.
    qt.platformTheme.name = lib.mkForce null;
    xdg.configFile."uwsm/env-hyprland".text = "export QT_QPA_PLATFORMTHEME=gtk3\n";
  };

  # Plasma-only host (2026-10-23, by request): Hyprland is dropped on the
  # desktop — the shared wm module keeps providing it for the laptops. SDDM +
  # Plasma 6 Wayland mirrors the installer generation this machine actually
  # boots. greetd is force-disabled; so is programs.hyprland, which also kills
  # the old tuigreet session menu's hyprland-uwsm.desktop source. The HM
  # hyprland units stay inert here: they condition on
  # XDG_CURRENT_DESKTOP=Hyprland (block above) and no Hyprland session exists.
  services.desktopManager.plasma6.enable = true;
  programs.hyprland.enable = lib.mkForce false;
  services.greetd.enable = lib.mkForce false;
  services.displayManager = {
    sddm.enable = true;
    sddm.wayland.enable = true;
    defaultSession = "plasma";
  };
  # gnome-keyring stays the one Secret Service (kwalletrc below); greetd's PAM
  # hook used to unlock it at login — give SDDM the same hook.
  security.pam.services.sddm.enableGnomeKeyring = true;

  # One Secret Service provider in both sessions: gnome-keyring (modules/wm/
  # hyprland.nix) holds the existing secrets. Without this, kwalletd6 also
  # claims org.freedesktop.secrets under Plasma and whichever starts first
  # wins, splitting secrets per session.
  environment.etc."xdg/kwalletrc".text = ''
    [org.freedesktop.secrets]
    apiEnabled=false
  '';

  # kde-gtk-config's kded module (applyAllSettings at every Plasma login) deletes
  # and rewrites ~/.gtkrc-2.0, turning HM's symlink into a plain file that HM backs
  # up once (hm-bak) and then refuses to clobber, failing activation. It also writes
  # its own font/icon/cursor/color-scheme into the org.gnome.desktop.interface dconf
  # keys HM sets, which the Hyprland session then reads until the next HM
  # activation. Off: GTK apps keep the stylix look in both sessions. Set as a
  # system default (kded reads kded5rc, even on KF6), so the Background Services
  # KCM can still re-enable it per user.
  environment.etc."xdg/kded5rc".text = ''
    [Module-gtkconfig]
    autoload=false
  '';

  hardware.trackpoint.enable = false; # desktop, no TrackPoint
  # thermald only supports Intel CPUs; on this Ryzen it fails at start.
  services.thermald.enable = lib.mkForce false;
  hardware.cpu.intel.updateMicrocode = false; # Ryzen; amd.updateMicrocode in hardware-configuration.nix
  # TLP is laptop power tuning (hardware.nix header says "ThinkPad power/thermal"):
  # on a wall-powered tower, USB_AUTOSUSPEND and RUNTIME_PM only earn suspended
  # peripherals. The CachyOS install never ran it either.
  services.tlp.enable = lib.mkForce false;

  # ecomono: kernel is the shared chaotic linuxPackages_cachyos from default.nix,
  # not xddxdd/nix-cachyos-kernel. chaotic is archived but still locked and cached,
  # and nixpkgs follows its pin; moving one host to another kernel input would add a
  # second nixpkgs (its `pinned` overlay) or lose the cache. Migrate all hosts at once.

  # GPU overclock/undervolt: unlocks the full PowerPlay mask (was
  # amdgpu.ppfeaturemask=0xffffffff on CachyOS); LACT applies the profile.
  # Ruled out as the GPU-init culprit during the 2026-10 bisect (the failure
  # reproduced WITHOUT the mask, journals 2026-10-23 16:56 and 18:10).
  hardware.amdgpu.overdrive = {
    enable = true;
    ppfeaturemask = "0xffffffff";
  };
  services.lact.enable = true;
  # Fan curve on the junction (hotspot) sensor. The stock automatic curve held
  # 66% PWM with junction at 109-111C (crit 110C) at 134W; this one reaches 100%
  # at 90C. The fan never stops: 30% is the floor.
  # Literal YAML, not services.lact.settings: that option quotes the curve's
  # integer keys and lactd refuses to start (invalid type: string "50", expected
  # i32). The file is a read-only store symlink, so changes made in the LACT GUI
  # do not persist: edit them here.
  # Performance profile (2026-12-25, FurMark at 1080p): 170W with -50mV gives the
  # same FPS as 181W (the card's maximum) at stock voltage, 5% over the stock 158W,
  # with junction settling at 102-103C instead of still climbing at 106C. VRAM at
  # 1075MHz (the maximum) adds 6.5% bandwidth. Core stays at 2700, not the 2800
  # limit: the extra 100MHz gained nothing measurable. If games crash or show
  # artifacts, drop voltage_offset first, then the two clocks.
  environment.etc."lact/config.yaml".text = ''
    version: 7
    daemon:
      log_level: info
      admin_group: wheel
      disable_clocks_cleanup: false
    apply_settings_timer: 5
    gpus:
      1002:73DF-148C:2417-0000:03:00.0:
        fan_control_enabled: true
        fan_control_settings:
          mode: curve
          temperature_key: junction
          interval_ms: 500
          curve:
            50: 0.3
            65: 0.5
            80: 0.8
            90: 1.0
          spindown_delay_ms: 5000
          change_threshold: 2
        power_cap: 170.0
        voltage_offset: -50
        max_core_clock: 2700
        max_memory_clock: 1075
  '';
  systemd.services.lactd.restartTriggers = [ config.environment.etc."lact/config.yaml".source ];

  # Bisect verdict (2026-10, GPU-init black screen): the kernel BUILD was the
  # culprit. On chaotic's cachyos 7.3 (LLVM/LTO) the PSP fails loading the SMU
  # fw ("failed to load ucode SMC(0x34)" + AMD-Vi IO_PAGE_FAULT); on stock
  # 6.18 LTS the journal stops right before the SMU step. Stock 7.3
  # (linuxPackages_latest) initializes the SMU and boots — so this host pinned
  # it over the shared chaotic linuxPackages_cachyos (default.nix). Also ruled
  # out: wrong root UUID, overdrive, firmware files (byte-identical), early-KMS
  # amdgpu. If a kernel bump regresses this, bisect generations from the
  # systemd-boot menu before touching the config.
  #
  # HDMI FreeSync (2026-12): stock 7.3.9 marks the Samsung LF27T35 as not VRR
  # capable because its EDID has no MCCS VCP code; cachyos-gcc 7.4.0 has the same
  # check, the prebuilt eac-bin 7.3.9 does not. Although it is an LLVM build, it
  # initializes the SMU and boots here, and vrr_capable reads 1. If a bump
  # regresses GPU init, fall back to pkgs.linuxPackages_latest (no FreeSync).
  # It cannot take boot.kernelPatches.
  boot.kernelPackages = lib.mkForce pkgs.linuxPackages_cachyos-eac-bin;

  # On some boots the monitor answers the EDID read with all 0xff bytes. amdgpu
  # does not retry a bad checksum, so the session stays at 640x480 until the
  # cable is replugged. Load the monitor's own EDID from the initrd (where amdgpu
  # starts) instead of reading it over HDMI. The file is a dump of
  # /sys/class/drm/card1-HDMI-A-1/edid with the text serial number blanked; it
  # keeps the AMD block FreeSync needs. It applies to whatever is plugged into
  # HDMI-A-1: remove this block or replace the file when the monitor changes.
  hardware.display = {
    edid.packages = [
      (pkgs.runCommand "edid-lf27t35" { } ''
        install -Dm444 ${./lf27t35-edid.bin} $out/lib/firmware/edid/lf27t35.bin
      '')
    ];
    outputs."HDMI-A-1".edid = "lf27t35.bin";
  };
  boot.initrd.extraFirmwarePaths = [ "edid/lf27t35.bin" ];

  # Process priorities from CachyOS's rule set (ananicy-cpp runs on the current
  # install). Off in modules/performance for the laptops, on here.
  services.ananicy = {
    enable = true;
    package = pkgs.ananicy-cpp;
    rulesProvider = pkgs.ananicy-rules-cachyos;
  };

  # Values from the running CachyOS install. zramSwap is already on (hardware.nix);
  # swappiness overrides performance.nix's 180. max_map_count is also nixpkgs'
  # default, pinned here because games (Proton, some anti-cheats) need it.
  boot.kernel.sysctl = {
    "vm.swappiness" = lib.mkForce 150;
    "vm.max_map_count" = 1048576;
    # Swap readahead off (kernel default 3 = 8 pages): zram has no seek cost,
    # so reading neighbours ahead only decompresses pages nobody asked for.
    "vm.page-cluster" = 0;
  };

  services.gaming.enable = true;
  # Mod managers and some launchers only ship as Flatpak; flatpak itself is enabled
  # for every host in default.nix.

  # Game streaming host for the laptops' moonlight-qt, reached over the tailnet
  # (tailscale0 is trusted, network.nix); no LAN ports are opened.
  services.sunshine = {
    enable = true;
    autoStart = false;
    capSysAdmin = true; # KMS capture
    openFirewall = false;
  };
  programs.kdeconnect.enable = true; # opens 1714-1764 tcp/udp itself

  # ── LAN services (previously rootless podman quadlets) ─────────────────
  # Tailnet-only, as the quadlets were: ports are published on loopback + the
  # tailnet address (never 0.0.0.0) and tailscale0 is trusted, so no
  # networking.firewall port is opened for Immich (2283), Jellyfin (8096) or
  # Pi-hole (53, web 8080).
  myContainers.publishAddresses = [ "127.0.0.1" tailnetAddress ];
  services.immich-podman.enable = true;
  services.jellyfin-podman.enable = true;

  # Disabled until the nas host is deployed: this tower is not always-on, and as
  # the tailnet's only global nameserver (Override on) every power-off took DNS
  # down on all tailnet devices. Pi-hole comes back on the NAS; the tailnet runs
  # without a sinkhole until then. The Tailscale admin console must NOT list
  # tailnetAddress as a nameserver while this is off.
  services.pihole.enable = false;

  # DoH/DNSCrypt upstream for Pi-hole, same split as the NAS host: Pi-hole on 53,
  # dnscrypt-proxy on localhost 5053. Settings from the old dnscrypt-proxy.toml.
  # Follows services.pihole.enable: it has no other consumer.
  services.dnscrypt-proxy = {
    inherit (config.services.pihole) enable;
    settings = {
      listen_addresses = [ "127.0.0.1:5053" ];
      server_names = [ "quad9-doh-ip4-port443-nofilter-pri" "quad9-dnscrypt-ip4-nofilter-pri" "cloudflare" ];
      ipv6_servers = false;
      require_dnssec = true;
      require_nolog = true;
      require_nofilter = true;
      bootstrap_resolvers = [ "9.9.9.11:53" "8.8.8.8:53" ];
      block_unqualified = true;
      block_undelegated = true;
      cache = false; # Pi-hole caches
    };
  };
  # pihole runs with --network=host, so localhost is the host's dnscrypt-proxy.
  # mkIf on the attrset, not the leaf: any definition under containers.pihole
  # declares the container, which then has no image while the module is off.
  virtualisation.oci-containers.containers = lib.mkIf config.services.pihole.enable {
    pihole.environment.FTLCONF_dns_upstreams = lib.mkForce "127.0.0.1#5053";
  };

  # Reached over `tailscale serve` (https://desktop.<tailnet>/ -> 127.0.0.1:4533).
  services.navidrome = {
    enable = true;
    settings = {
      MusicFolder = "/mnt/datos/Music";
      # 0.0.0.0 is safe for a NATIVE service: nixos-fw filters its INPUT (unlike
      # podman-published ports, which netavark DNATs past the firewall — that is
      # what the "never 0.0.0.0" rule below is about). No LAN port is opened, so
      # it is reachable only via the trusted tailscale0. Binding tailnetAddress
      # instead would fail at boot until tailscaled brings the address up.
      Address = "0.0.0.0";
      Port = 4533;
      # The nixpkgs module defaults Plugins.Enabled to true with Folder at
      # ${finalPackage}/share/plugins, a path withPlugins = [] never creates;
      # navidrome >= 0.64 then tries to mkdir it inside /nix/store and dies
      # (FATAL: creating directory ... read-only file system). No plugins here.
      Plugins.Enabled = false;
    };
  };
  # The music lives on the nofail data disk: never index an empty mountpoint. Not
  # RequiresMountsFor: a failed nofail mount would fail this unit as a dependency,
  # which is never retried. Not an ExecStartPre mountpoint check either: the
  # module sandboxes the service (BindReadOnlyPaths bind-mounts only MusicFolder),
  # so inside the unit /mnt/datos is never a mountpoint and the check looped
  # forever (observed: 53 restarts). A Condition runs in PID1's host namespace.
  # Tradeoff: a dead disk SKIPS the start (shows in `systemctl status`) instead
  # of retrying — `systemctl start navidrome` by hand once the disk is back.
  systemd.services.navidrome = {
    after = [ "mnt-datos.mount" ];
    wants = [ "mnt-datos.mount" ];
    unitConfig.ConditionPathIsMountPoint = "/mnt/datos";
  };

  # Local LLM inference: llama.cpp built with Vulkan, serving the Qwen MoE above
  # on the RX 6700. The opencode provider "llama-desktop" in
  # modules/home-manager/ai points at this port over the tailnet; its declared
  # 64k context is the -c below, so the two must move together. Port 8081, not
  # llama.cpp's default 8080: Pi-hole runs with --network=host and its admin UI
  # already holds 0.0.0.0:8080 (modules/containers/pihole.nix webPort).
  #
  # --fit on instead of a hand-tuned -ngl: ~18G of weights do not fit 10G of
  # VRAM, so llama.cpp derives the split from what is actually free (attention
  # and embeddings on the GPU, MoE experts streamed from the CPU-side mmap).
  # --cache-ram 2048 keeps the host-side KV cache bounded on a 16G machine.
  # The mmap is deliberate: it is what lets a model this size run here at all, and
  # it is why -t 6 (the 5600G's physical cores) matters, not 12 (measured 13
  # tok/s at 12 threads against 21 at 6).
  # -ub 1024 (default 512): with experts on the CPU, prompt processing is
  # bound by how many tokens each pass over the weights covers, so a bigger
  # ubatch cuts the ~80s an agent's 12k-token system prompt cost at 512. It
  # costs VRAM for compute buffers, which --fit takes back from offloaded layers:
  # that is why it is not 2048. --fit-target 1024 (MiB left free, the default)
  # is spelled out because less is a trap: at 384, llama.cpp 1.2.0 spills
  # ~370 MiB from VRAM to GTT on prompts past ~4-6k tokens, and a 2k-token chunk
  # goes from ~7s to 30-56s. Same 11k-token prompt (2026-12-29): 121 tok/s at
  # best and under 75 at worst with 384, 251-278 with 1024; generation ties at
  # ~22. 1.1.1 did not spill at 384 (275-290), so re-measure before lowering it.
  # The model's own MTP draft head (--spec-type draft-mtp) is left off: +8%
  # generation for -20% prompt speed, a bad trade for an agent.
  #
  # Sampling is set HERE because opencode sends none (verified through a logging
  # proxy: only model/stream/max_completion_tokens), so llama-server's defaults
  # (temp 0.8, top-k 40, min-p 0.05) would apply. These are the Qwen4 model
  # card's thinking-mode values. --reasoning-budget is the
  # hard stop: thinking that never closes was eating the whole 8192-token output
  # limit opencode declares, which then compacted and retried forever. 4096 is
  # half of that limit, so the answer always has room after the thinking.
  # No presence penalty: the Qwen4 card asks for 1.5 only with thinking off.
  # --reasoning-effort low is the default for clients that send none. In a small
  # local coding eval it solved 9 of 12 tasks against 2 of 6 for high, whose
  # thinking mostly ran into the budget above.
  #
  # --sleep-idle-seconds unloads the weights after 30 idle minutes and the next
  # request loads them again: VRAM went from 9754 to 851 MiB and waking took
  # ~12s, plus a full prefill because the prompt cache goes with them.
  #
  # 0.0.0.0 is safe for a NATIVE service: nixos-fw filters INPUT and only
  # tailscale0 is trusted (same reasoning as navidrome above), so no port is
  # opened and the tailnet is the only way in. Binding ${tailnetAddress} directly
  # would fail at boot until tailscaled raised the address.
  systemd.services.llama-server = {
    description = "llama.cpp server - Qwen4-35B-A3B Uncensored (Vulkan)";
    # wantedBy disabled until the model should load at boot again: loaded, it
    # takes up to 13.9G of the 16G of RAM and most of the VRAM away from games.
    # Start it on demand with `systemctl start llama-server`.
    # wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = [ qwenModel ];

    serviceConfig = {
      User = username;
      Group = "users";
      StateDirectory = "llama-server";
      WorkingDirectory = "/var/lib/llama-server";
      ExecStart =
        "${lib.getExe' llama-cpp-vulkan "llama-server"}"
        + " --model ${qwenModel} --alias qwen4-35b-uncensored"
        + " --host 0.0.0.0 --port 8081"
        + " -c 65536 -np 1 --cache-ram 2048 --flash-attn on -t 6"
        + " --fit on --fit-target 1024 --jinja -b 2048 -ub 1024"
        + " --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0"
        + " --reasoning-effort low --reasoning-budget 4096"
        + " --sleep-idle-seconds 1800";
      # --mmproj disabled until image input is needed: its 0.9G of VRAM goes
      # to offloaded experts instead. Re-add + " --mmproj ${qwenMmproj}" above,
      # restore qwenMmproj in let and in ConditionPathExists.
      Restart = "on-failure";
      RestartSec = 10;
      # Loading ~18G from disk before the first token is not a hang.
      TimeoutStartSec = 600;

      NoNewPrivileges = true;
      PrivateTmp = true;
      # read-only, not true: the weights live under /home (see qwenModel) and
      # `true` hides it entirely. StateDirectory already covers the cache.
      ProtectHome = "read-only";
      ProtectSystem = "strict";
    };
  };

  # This host IS the remote builder in hosts/host.nix: never delegate to itself.
  # The laptops' nix-daemon connects as the dedicated nix-ssh user (forced command
  # `nix-store --serve --write`, no shell/forwarding) instead of ${username}, so the
  # main user is not root-equivalent via trusted-users. `trusted` adds nix-ssh to
  # trusted-users, which --write needs to accept unsigned paths. Each laptop's
  # buildMachines.sshKey is its own ~/.ssh/id_ed25519_personal, and those are
  # exactly the keys configuration.nix already authorizes for ${username}, so
  # reuse that list instead of pinning one of them here (a single pinned key
  # locked out surface, whose personal key is the atlas.red one).
  # riscv64 runs via boot.binfmt.emulatedSystems, already set in host.nix.
  nix.sshServe = {
    enable = true;
    write = true;
    trusted = true;
    protocol = "ssh";
    keys = config.users.users.${username}.openssh.authorizedKeys.keys;
  };
  nix = {
    distributedBuilds = lib.mkForce false;
    buildMachines = lib.mkForce [ ];
    # Dedup on every build, on top of host.nix's weekly nix.optimise and weekly
    # 14d gc (both already apply here): this host builds for every machine.
    settings.auto-optimise-store = true;
  };
}
