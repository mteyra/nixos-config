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
in
{
  environment.systemPackages = [ ghealth healthSync healthPush ];

  systemd.user.services.health-sync = {
    description = "Save recent Fitbit (Google Health) data to ~/.local/share/health";
    unitConfig.ConditionPathExists = "%h/.config/ghealth/credentials.json";
    path = [ pkgs.libnotify ];
    environment.GHEALTH = "${ghealth}/bin/ghealth";
    environment.SECRETARY_EVENTS_URL = "https://secretary.mteyra.workers.dev/events";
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
}
