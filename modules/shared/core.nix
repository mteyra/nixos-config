{ config, lib, pkgs, inputs, ... }:

# The base system every laptop gets: Nix, boot, kernel, locale, network,
# sound, Bluetooth, the user account, the shell and system services.

let
  my = config.my;
in
{
  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.permittedInsecurePackages = [
    "electron-39.8.10"
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.settings.auto-optimise-store = true; # hard-links identical store files

  # Binary caches for Noctalia and the CachyOS kernel, so they download
  # instead of compiling.
  nix.settings.extra-substituters = [
    "https://noctalia.cachix.org"
    "https://cache.lantian.pub/lantian"
  ];
  nix.settings.extra-trusted-public-keys = [
    "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
  ];

  # Store care (github:mteyra/nixcare): daily health and update checks, weekly
  # cleanup and deduplication while plugged in. Never removes personal caches.
  services.nixcare = {
    enable = true;
    user = my.username;
    flakePath = my.repoPath;
    hostName = my.hostName;
    onACPower = true;
    optimise.enable = true;
    clean = {
      enable = true;
      keepGenerations = 5;
      keepDays = 14;
      caches = [ ];
      journalMaxUse = "500M";
      # Monthly Btrfs integrity check, only if this laptop has a Btrfs disk
      btrfsAutoScrub = lib.any (fs: fs.fsType == "btrfs") (lib.attrValues config.fileSystems);
    };
    update = {
      enable = true;
      maxJobs = 1;
      cores = 2;
      check.enable = true;
    };
    agentBridge.mode = lib.mkDefault "off";
  };

  # Boot: systemd-boot (UEFI), CachyOS kernel with the BORE scheduler
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.cachyosKernels.linuxPackages-cachyos-bore;
  boot.kernelParams = [
    "quiet"
    "loglevel=3"
    "udev.log_level=3"
  ];

  # Identity / locale
  networking.hostName = my.hostName;
  time.timeZone = my.timeZone;
  environment.etc."timezone".text = "${my.timeZone}\n";
  i18n.defaultLocale = my.locale;
  console.keyMap = my.keyboardLayout;
  services.xserver.xkb.layout = my.keyboardLayout;

  # Network / laptop basics
  networking.networkmanager.enable = true;
  services.resolved.enable = true;

  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  services.fwupd.enable = true;
  services.upower.enable = true;
  services.power-profiles-daemon.enable = true;
  services.libinput.enable = true;
  services.udisks2.enable = true;
  services.gvfs.enable = true;
  services.fprintd.enable = true;

  zramSwap = {
    enable = true;
    memoryPercent = 50;
    priority = 100;
    algorithm = "zstd";
  };

  # Graphics / audio
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  security.polkit.enable = true;
  security.rtkit.enable = true;
  programs.dconf.enable = true;
  programs.nix-ld.enable = true;
  programs.git = {
    enable = true;
    config.safe.directory = [ my.repoPath ];
  };

  # Shell / prompt: fish with the starship prompt
  programs.fish = {
    enable = true;
    interactiveShellInit = ''
      starship init fish | source
    '';
  };

  users.users.${my.username} = {
    isNormalUser = true;
    description = if my.fullName != "" then my.fullName else my.username;
    shell = pkgs.fish;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
      "audio"
      "input"
    ];
  };

  # Gaming basics
  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
  };

  # Blip peer-to-peer file transfer (github:blip-net/nix)
  programs.blip = {
    enable = true;
    autostart.enable = true;
  };

  warnings = lib.optional my.placeholderHardware ''
    This host still uses the template hardware-configuration.nix. Replace it
    with your laptop's own (README.md, step 3) before switching, or the laptop
    will not find its disks.
  '';
}
