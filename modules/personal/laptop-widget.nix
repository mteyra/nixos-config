{ pkgs, ... }:

# Laptop screen time on the iPhone home screen (MP8)
# ===================================================
# Every 5 minutes, `laptop-widget-push` (laptop-widget-push.py) checks today's
# screen time and, only if the active time changed since its last push, sends
# it to the Cloudflare Worker of github.com/mteyra/laptop-widget, which the
# Scriptable widget reads. It also pushes once right before the laptop suspends.
# What leaves the laptop: active time, the top 10 labels from nixcare's fixed
# list (services.nixcare.track.siteLabels, Claude Code, kitty-shell, app names),
# active minutes per hour, yesterday's total at the same time. No window
# titles, URLs or unlisted sites.
#
# The token is read at run time from ~/.secrets/laptop-widget.token (chmod 600),
# so it is never in the Nix store or this repository. Until that file exists,
# the timer does nothing.
#
# Check:  systemctl --user list-timers laptop-widget-push
#         journalctl --user -u laptop-widget-push -n 20
#         laptop-widget-push --print      (shows what would be sent)
#         laptop-widget-push --history 3 --print   (whole past days, D138)

let
  push = pkgs.writers.writePython3Bin "laptop-widget-push" {
    flakeIgnore = [ "E501" ]; # long lines are fine
  } (builtins.readFile ./laptop-widget-push.py);

  environment = [
    "LAPTOP_REPORT=/run/current-system/sw/bin/laptop-report" # from nixcare
    "LAPTOP_WIDGET_URL=https://laptop-widget.mteyra.workers.dev/laptop"
  ];
in
{
  home-manager.users.haunted = {
    home.packages = [ push ];

    systemd.user.services.laptop-widget-push = {
      Unit = {
        Description = "Send today's laptop screen time to the iPhone widget";
        ConditionPathExists = "%h/.secrets/laptop-widget.token";
      };
      # No Restart=: the timer below is the retry (a failed push, e.g. with no
      # Wi-Fi right after waking up, is tried again at the next 5 minutes).
      # Restarting every minute on top of it multiplied a failing push and
      # ran it into systemd's start limit (4 in 10 min) on 1 Dec.
      Service = {
        Type = "oneshot";
        ExecStart = "${push}/bin/laptop-widget-push";
        Environment = environment;
      };
    };

    systemd.user.timers.laptop-widget-push = {
      Unit.Description = "Laptop widget every 5 min, catching up after sleep";
      Timer = {
        OnCalendar = "*:0/5";
        # Runs once right away if a time was missed while the laptop was off;
        # calendar times missed during suspend fire on resume anyway.
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # Whole past days for the council's screen-time page (agentic-secretary
    # D138): every night, yesterday and the day before, complete (the 5-minute
    # push above only ever sends today). Once, by hand, for the history:
    #   laptop-widget-push --history 30
    systemd.user.services.laptop-history-push = {
      Unit = {
        Description = "Send yesterday's whole laptop day to the agentic secretary";
        ConditionPathExists = "%h/.secrets/atlas-laptop-history.token";
        StartLimitIntervalSec = "30min";
        StartLimitBurst = 4;
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${push}/bin/laptop-widget-push --history 2";
        Environment = environment ++ [
          "SECRETARY_EVENTS_URL=https://atlas-core.mteyra.workers.dev/events"
          "EVENTS_TOKEN_FILE=/home/haunted/.secrets/atlas-laptop-history.token"
        ];
        Restart = "on-failure";
        RestartSec = "5min";
      };
    };

    systemd.user.timers.laptop-history-push = {
      Unit.Description = "Yesterday's laptop day, every night, catching up after sleep";
      Timer = {
        OnCalendar = "*-*-* 04:20:00";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # Today so far for the council's screen-time page (WO-019): every 30
    # minutes, the same laptop.day event as the nightly push, which Atlas
    # updates in place. No restart loop: the timer below is the retry, as for
    # laptop-widget-push above.
    systemd.user.services.laptop-today-push = {
      Unit = {
        Description = "Send today's laptop screen time so far to Atlas";
        ConditionPathExists = "%h/.secrets/atlas-laptop-history.token";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${push}/bin/laptop-widget-push --today";
        Environment = environment ++ [
          "SECRETARY_EVENTS_URL=https://atlas-core.mteyra.workers.dev/events"
          "EVENTS_TOKEN_FILE=/home/haunted/.secrets/atlas-laptop-history.token"
        ];
      };
    };

    systemd.user.timers.laptop-today-push = {
      Unit.Description = "Today's laptop screen time every 30 min, catching up after sleep";
      Timer = {
        OnCalendar = "*:0/30";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };

  # One push right before suspend, so the phone has the last value while the
  # laptop sleeps. A system unit, because user units don't see sleep.target.
  # Short timeout: a dead network must never hold up the suspend.
  systemd.services.laptop-widget-push-sleep = {
    description = "Send the laptop widget its last value before suspend";
    wantedBy = [ "sleep.target" ];
    before = [ "sleep.target" ];
    unitConfig.ConditionPathExists = "/home/haunted/.secrets/laptop-widget.token";
    serviceConfig = {
      Type = "oneshot";
      User = "haunted";
      ExecStart = "${push}/bin/laptop-widget-push";
      Environment = environment;
      TimeoutStartSec = "15s";
    };
  };
}
