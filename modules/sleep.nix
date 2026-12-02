{ ... }:

# S3 deep sleep on lid close + 5 % low-battery hibernate
# ======================================================
# Replaces modules/no-suspend.nix (which left the laptop awake overnight when
# shut, draining ~5.3 W until UPower's 4 % emergency poweroff).
#
# Behaviour:
#   - Lid closed on battery:  suspend-then-hibernate (S3 deep sleep first,
#     ~0.25 W / ~0.5 %/hr; HibernateDelaySec is intentionally unset so systemd
#     keeps it in S3 until the ThinkPad ACPI _BTP low-battery alarm (BAT0/alarm)
#     reaches 5 %, then wakes briefly to hibernate to disk at 0 W).
#   - Lid closed on AC:       suspend (pure S3 deep sleep; never hibernates on AC).
#   - Lid closed while docked (external monitor): ignore (clamshell mode).
#
# Swapfile:
#   16 GiB Btrfs nocow swapfile at /var/lib/swapfile (created declaratively via
#   `btrfs filesystem mkswapfile`) with priority 0, below zramSwap (priority 100),
#   so everyday swap stays in fast zram and the SSD swapfile sits idle until
#   hibernation. Systemd 262's systemd-sleep + systemd-hibernate-resume-generator
#   store and read HibernateLocation via UEFI NVRAM automatically.
#
# Check:
#   swapon --show
#   busctl call org.freedesktop.login1 /org/freedesktop/login1 \
#     org.freedesktop.login1.Manager CanSuspendThenHibernate
#   cat /run/current-system/etc/systemd/logind.conf
#   cat /run/current-system/etc/systemd/sleep.conf

{
  services.logind.settings.Login = {
    HandleLidSwitch = "suspend-then-hibernate";
    HandleLidSwitchExternalPower = "suspend";
    HandleLidSwitchDocked = "ignore";
  };

  systemd.sleep.settings.Sleep = {
    AllowSuspend = "yes";
    AllowHibernation = "yes";
    AllowSuspendThenHibernate = "yes";
    MemorySleepMode = "deep";
    HibernateOnACPower = "no";
  };

  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 16 * 1024; # 16 GiB for 15 GiB RAM
      priority = 0;     # Lower than zram0 (100) so normal swap stays in RAM
    }
  ];
}
