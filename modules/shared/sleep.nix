{ config, lib, ... }:

# S3 deep sleep on lid close + low-battery hibernate
# ==================================================
# Behaviour:
#   - Lid closed on battery:  suspend-then-hibernate (deep sleep first,
#     ~0.25 W / ~0.5 %/hr on the X1; HibernateDelaySec is intentionally unset
#     so systemd keeps it asleep until the firmware's low-battery alarm, then
#     wakes briefly to hibernate to disk at 0 W).
#   - Lid closed on AC:       suspend (never hibernates on AC).
#   - Lid closed while docked (external monitor): ignore (clamshell mode).
#
# Swapfile:
#   my.hardware.swapfileGiB (16 GiB on the X1) at /var/lib/swapfile, created
#   automatically (Btrfs-safe), priority 0, below zramSwap (priority 100), so
#   everyday swap stays in fast zram and the SSD swapfile sits idle until
#   hibernation. systemd stores and reads the resume location via UEFI NVRAM
#   automatically. With swapfileGiB = 0 the lid just suspends.
#
# Check:
#   swapon --show
#   cat /run/current-system/etc/systemd/logind.conf
#   cat /run/current-system/etc/systemd/sleep.conf

let
  swapGiB = config.my.hardware.swapfileGiB;
  canHibernate = swapGiB > 0;
in
{
  services.logind.settings.Login = {
    HandleLidSwitch = if canHibernate then "suspend-then-hibernate" else "suspend";
    HandleLidSwitchExternalPower = "suspend";
    HandleLidSwitchDocked = "ignore";
  };

  systemd.sleep.settings.Sleep = {
    AllowSuspend = "yes";
    AllowHibernation = if canHibernate then "yes" else "no";
    AllowSuspendThenHibernate = if canHibernate then "yes" else "no";
    MemorySleepMode = "deep s2idle"; # S3 where the firmware has it (X1), else modern standby
    HibernateOnACPower = "no";
  };

  swapDevices = lib.optional canHibernate {
    device = "/var/lib/swapfile";
    size = swapGiB * 1024; # MiB
    priority = 0;          # Lower than zram0 (100) so normal swap stays in RAM
  };
}
