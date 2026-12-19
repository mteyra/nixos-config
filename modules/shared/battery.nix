{ config, lib, pkgs, ... }:

# Battery care
# ============
# 1. Charge limit: stop charging at my.hardware.battery.chargeStop (90 %),
#    resume below chargeStart (85 %). Keeping a Li-ion cell below 100 % slows
#    wear a lot (the X1's battery was at 78 % health after 282 cycles).
#    Uses the standard kernel files charge_control_{start,end}_threshold, which
#    ThinkPads (thinkpad_acpi), ASUS (asus-wmi, stop only), Dell, Huawei, LG,
#    Framework, System76, Samsung, MSI and others provide. Laptops without them
#    are left alone; see README.md -> "Battery charge limit" for brands that
#    use something else (e.g. Lenovo IdeaPad "conservation mode").
#    To charge to 100 % once:
#      echo 100 | sudo tee /sys/class/power_supply/BAT*/charge_control_end_threshold
#
# 2. Low-battery warnings and a clean shutdown
#    Before: no warning at all, and UPower's default last step was "hybrid
#    sleep" at 2 %, which can't work with zram only, so the battery ran flat
#    mid-task. Now:
#      20 %  pop-up "Battery at 20 %"
#      10 %  urgent pop-up "Plug in now"
#       7 %  urgent pop-up "Shutting down soon"
#       4 %  UPower powers off cleanly (open files closed, no half-done updates)
#    Pop-ups appear once per drop while discharging and reset when you plug in.
#    Test a pop-up:  notify-send -u critical "Test" "Pop-ups work"

let
  bat = config.my.hardware.battery;

  batteryWarnings = pkgs.writeShellScript "battery-warnings" ''
    notify() { ${pkgs.libnotify}/bin/notify-send -a Battery -i battery-caution "$@"; }
    last=100
    while true; do
      battery=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -n1)
      level=$(cat "$battery/capacity" 2>/dev/null || echo 100)
      state=$(cat "$battery/status" 2>/dev/null || echo Unknown)
      if [ "$state" = Discharging ]; then
        if [ "$level" -le 7 ] && [ "$last" -gt 7 ]; then
          notify -u critical "Battery at $level %" "Shutting down soon. Plug in now to keep working."
        elif [ "$level" -le 10 ] && [ "$last" -gt 10 ]; then
          notify -u critical "Battery at $level %" "Plug in now. The laptop shuts down by itself at 4 %."
        elif [ "$level" -le 20 ] && [ "$last" -gt 20 ]; then
          notify -u normal "Battery at $level %" "Time to find a charger."
        fi
        last=$level
      else
        last=100
      fi
      sleep 60
    done
  '';
in
{
  assertions = [{
    assertion = bat.chargeStart < bat.chargeStop;
    message = "my.hardware.battery.chargeStart must be below chargeStop.";
  }];

  systemd.services.battery-charge-threshold = {
    description = "Battery charge limit (${toString bat.chargeStart}-${toString bat.chargeStop} %)";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      found=0
      for b in /sys/class/power_supply/BAT*; do
        [ -w "$b/charge_control_end_threshold" ] || continue
        found=1
        # Order matters: the start value must stay below the stop value at
        # every step, so set the stop value, then the start, then the stop again.
        echo ${toString bat.chargeStop} > "$b/charge_control_end_threshold" 2>/dev/null || true
        if [ -w "$b/charge_control_start_threshold" ]; then
          echo ${toString bat.chargeStart} > "$b/charge_control_start_threshold" 2>/dev/null || true
        fi
        echo ${toString bat.chargeStop} > "$b/charge_control_end_threshold"
        echo "$b: charge limit $(cat "$b/charge_control_start_threshold" 2>/dev/null || echo -)-$(cat "$b/charge_control_end_threshold") %"
      done
      [ "$found" = 1 ] || echo "No battery with a charge limit (charge_control_end_threshold) found; nothing to do."
    '';
  };

  services.upower = {
    enable = true;
    usePercentageForPolicy = true;
    percentageLow = 20;
    percentageCritical = 10;
    percentageAction = 4;
    criticalPowerAction = "PowerOff";
  };

  systemd.user.services.battery-warnings = {
    description = "Low-battery pop-ups at 20, 10 and 7 %";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = batteryWarnings;
      Restart = "always";
      RestartSec = 10;
    };
  };
}
