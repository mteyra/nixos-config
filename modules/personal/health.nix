{ pkgs, lib, ... }:

# Fitbit (Google Health) data on this laptop
# ==========================================
# `ghealth` is Google's official command-line tool for the Google Health API,
# which replaced the Fitbit Web API (turned off on 2 November 2026).
# `health-sync` (health-sync.py) uses it to save the data as JSON files in
# ~/.local/share/health/<type>/<day>.json, for the agentic secretary.
#
# After every successful sync, `health-push` (health-push.py) sends the days
# that changed to the agentic secretary's event door, where its Health agent
# keeps them (D54 in mteyra/agentic-secretary). Only that agent holds the
# numbers; Telegram and HQ only ever get its interpretations. The token is read
# at run time from ~/.secrets/secretary-events.token; without it nothing is sent.
# See what would be sent: `health-push --print` (dataset names and counts).
#
# One-time setup, with your Google account: `ghealth setup` (see MANUAL-SETUP.md).
# Until that is done, the timer below does nothing.
# Your login stays in ~/.config/ghealth/ and is never part of this repository.

let
  # Pinned to the commit that was built and tested (all 5 test packages pass).
  ghealth = pkgs.buildGoModule {
    pname = "ghealth";
    version = "0.1.0-unstable-2026-07-09";
    src = pkgs.fetchFromGitHub {
      owner = "Google-Health-API";
      repo = "google-health-cli";
      rev = "9cf02743d9ca051500b7c1c181eb88a9ae8988a5";
      hash = "sha256-InH3mYQT1TuyNKzvXKiD7XmKG08a8CODUbj6EhLdJJE=";
    };
    vendorHash = "sha256-rXAoAIis/4bhzDVswVfqpWdwFN72UOGKxUcA1fbCcAo=";
    ldflags = [ "-s" "-w" "-X ghealth/internal/version.GitCommit=9cf0274" ];
    meta = {
      description = "Command-line tool for the Google Health API (Fitbit and Pixel Watch data)";
      homepage = "https://github.com/Google-Health-API/google-health-cli";
      license = lib.licenses.asl20;
      mainProgram = "ghealth";
    };
  };

  healthSync = pkgs.writers.writePython3Bin "health-sync" {
    flakeIgnore = [ "E501" ]; # long lines are fine
  } (builtins.readFile ./health-sync.py);

  healthPush = pkgs.writers.writePython3Bin "health-push" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./health-push.py);

  # Exits 0 (run the morning check) while today's sleep file is missing or
  # empty, 1 (skip) once it's there.
  sleepMissing = pkgs.writeShellScript "health-sleep-missing" ''
    ! ${pkgs.coreutils}/bin/test -s "$HOME/.local/share/health/sleep/$(${pkgs.coreutils}/bin/date +%F).json"
  '';
in
{
  environment.systemPackages = [ ghealth healthSync healthPush ];

  systemd.user.services.health-sync = {
    description = "Save recent Fitbit (Google Health) data to ~/.local/share/health";
    unitConfig.ConditionPathExists = "%h/.config/ghealth/credentials.json";
    path = [ pkgs.libnotify ];
    environment.GHEALTH = "${ghealth}/bin/ghealth";
    environment.SECRETARY_EVENTS_URL = "https://atlas-core.mteyra.workers.dev/events";
    environment.HEALTH_TOKEN_FILE = "/home/haunted/.secrets/atlas-health-sync.token";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${healthSync}/bin/health-sync";
      # Only runs if the sync worked.
      ExecStartPost = "${healthPush}/bin/health-push";
    };
  };

  systemd.user.timers.health-sync = {
    description = "Save Fitbit data twice a day, catching up after the laptop was off";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 08,20:00:00";
      Persistent = true;
      RandomizedDelaySec = "10m";
    };
  };

  # The morning check (D100, scope/logic.md §7.5 in mteyra/agentic-secretary):
  # the agents learn that Marc is awake from last night's sleep, so until it's
  # in, only the sleep and the resting heart rate are fetched, every 15
  # minutes from 05:00 to 12:45. Once today's sleep file exists, the check
  # skips (ExecCondition) and costs nothing. The watch has to sync with the
  # phone first, so the council usually hears 15–60 minutes after waking.
  systemd.user.services.health-sync-morning = {
    description = "Check every 15 minutes in the morning whether last night's Fitbit sleep is in";
    unitConfig.ConditionPathExists = "%h/.config/ghealth/credentials.json";
    path = [ pkgs.libnotify ];
    environment.GHEALTH = "${ghealth}/bin/ghealth";
    environment.SECRETARY_EVENTS_URL = "https://atlas-core.mteyra.workers.dev/events";
    environment.HEALTH_TOKEN_FILE = "/home/haunted/.secrets/atlas-health-sync.token";
    serviceConfig = {
      Type = "oneshot";
      # Skip (not fail) once today's sleep is saved (systemd.service(5),
      # ExecCondition: exit 1 to 254 skips the unit).
      ExecCondition = "${sleepMissing}";
      ExecStart = "${healthSync}/bin/health-sync --days 1 --types sleep,daily-resting-heart-rate";
      ExecStartPost = "${healthPush}/bin/health-push";
    };
  };

  systemd.user.timers.health-sync-morning = {
    description = "The morning sleep check, every 15 minutes from 05:00 to 12:45";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 05..12:00/15:00";
    };
  };

  # The health row (MP19, D133 in mteyra/agentic-secretary): during the day,
  # today's workouts and steps every 30 minutes, so the widget's health
  # minutes stay about as fresh as its screen time. Three small requests a
  # run; the full sync above still runs at 08:00 and 20:00. The watch has to
  # sync with the phone first, so a workout shows up when the Fitbit app has
  # synced it.
  systemd.user.services.health-sync-day = {
    description = "Save today's Fitbit workouts and steps for the health row";
    unitConfig.ConditionPathExists = "%h/.config/ghealth/credentials.json";
    path = [ pkgs.libnotify ];
    environment.GHEALTH = "${ghealth}/bin/ghealth";
    environment.SECRETARY_EVENTS_URL = "https://atlas-core.mteyra.workers.dev/events";
    environment.HEALTH_TOKEN_FILE = "/home/haunted/.secrets/atlas-health-sync.token";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${healthSync}/bin/health-sync --days 1 --types exercise,steps,steps-5min";
      ExecStartPost = "${healthPush}/bin/health-push";
    };
  };

  systemd.user.timers.health-sync-day = {
    description = "Today's workouts and steps, every 30 minutes from 08:00 to 23:30";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 08..23:00/30:00";
    };
  };
}
