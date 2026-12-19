{ config, pkgs, lib, ... }:

# Performance tuning, first measured on the ThinkPad X1 Yoga Gen 3 (i7-8650U,
# UHD 620), written so it is safe on any laptop.
# Video decoding per GPU: hardware.nix. Firefox disk-wear prefs: firefox.nix.

let
  ppctl = "${config.services.power-profiles-daemon.package}/bin/powerprofilesctl";
  rootIsBtrfs = (config.fileSystems."/".fsType or "") == "btrfs";
in
{
  # ---------------------------------------------------------------------------
  # 1. Memory: one compressed swap layer, tuned for zram (zramSwap in core.nix).
  #    Before: CachyOS kernel enables zswap by default; it intercepted ~530 MiB
  #    while the 7.7 GiB zram device held ~20 KiB (double layering).
  #    Values follow the kernel/Fedora/Pop!_OS guidance for zram-only swap.
  # ---------------------------------------------------------------------------
  boot.kernelParams = [ "zswap.enabled=0" ];
  systemd.services.zswap-disable = {
    description = "Disable zswap and apply Btrfs noatime+zstd at runtime";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.util-linux ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      if [ -w /sys/module/zswap/parameters/enabled ]; then
        echo N > /sys/module/zswap/parameters/enabled
      fi
      if [ -w /sys/module/zswap/parameters/shrink ]; then
        echo 1 > /sys/module/zswap/parameters/shrink 2>/dev/null || true
      fi
    '' + lib.optionalString rootIsBtrfs ''
      mount -o remount,noatime,compress=zstd:1 / 2>/dev/null || true
    '';
  };
  boot.kernel.sysctl = {
    "vm.swappiness" = 180;              # zram is far cheaper than dropping page cache
    "vm.page-cluster" = 0;              # no swap readahead on zram
    "vm.watermark_boost_factor" = 0;
    "vm.watermark_scale_factor" = 125;  # reclaim earlier, fewer allocation stalls
  };

  # Btrfs root: no access-time writes, transparent zstd compression.
  # (Only on Btrfs: `compress` would stop an ext4 root from mounting.)
  fileSystems."/".options = lib.mkIf rootIsBtrfs [ "noatime" "compress=zstd:1" ];

  # ---------------------------------------------------------------------------
  # 2. Boot: systemd-boot menu waited the default 5 s (loader phase = 5.7 s).
  #    Press any key / hold Space during boot to get the menu & older generations.
  # ---------------------------------------------------------------------------
  boot.loader.timeout = 1;
  boot.loader.systemd-boot.configurationLimit = 20;  # caps /boot entries, deletes nothing

  # ---------------------------------------------------------------------------
  # 3. Power profile & EPP follow the charger.
  #    Setting PPD `performance` on AC forced EPP=`performance`, locking all 8
  #    threads at 3.6-4.1 GHz even at 10 % CPU load and pushing package temp to
  #    90-94 C at idle. PPD `balanced` + EPP=`balance_performance` on AC lets
  #    idle cores drop to 800 MHz / C-states (~60-68 C) while still boosting
  #    active threads immediately on demand.
  #    On battery: PPD `balanced` + EPP=`balance_power`.
  #    Works with intel_pstate and amd-pstate (active); does nothing elsewhere.
  # ---------------------------------------------------------------------------
  systemd.services.power-profile-auto = {
    description = "Select power profile and CPU EPP from AC state";
    after = [ "power-profiles-daemon.service" ];
    wants = [ "power-profiles-daemon.service" ];
    wantedBy = [ "power-profiles-daemon.service" ];
    serviceConfig.Type = "oneshot";
    script = ''
      sleep 1
      ${ppctl} set balanced
      # On mains power if any "Mains" supply (AC, ADP1, ACAD, ...) is online
      epp=balance_power
      for s in /sys/class/power_supply/*; do
        if [ "$(cat "$s/type" 2>/dev/null)" = Mains ] && [ "$(cat "$s/online" 2>/dev/null)" = 1 ]; then
          epp=balance_performance
        fi
      done
      for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
        [ -w "$f" ] && echo "$epp" > "$f"
      done
    '';
  };
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ACTION=="change", RUN+="${config.systemd.package}/bin/systemctl --no-block start power-profile-auto.service"
  '';

  # ---------------------------------------------------------------------------
  # 4. Wi-Fi stability: aggressive Wi-Fi powersave caused missed beacons and
  #    GTK rekey glitches (Intel 8265). Sensor proxy for auto-rotation, hinge
  #    and ambient light sensors (convertibles).
  # ---------------------------------------------------------------------------
  networking.networkmanager.wifi.powersave = false;
  hardware.sensor.iio.enable = true;

  # ---------------------------------------------------------------------------
  # 5. Diagnostic tools: vainfo, intel_gpu_top, turbostat, powertop, ...
  # ---------------------------------------------------------------------------
  environment.systemPackages = with pkgs; [
    libva-utils        # vainfo
    intel-gpu-tools    # intel_gpu_top
    pkgs.linuxPackages.turbostat
    powertop
    nvme-cli
    sysstat
    iotop-c
  ];
}
