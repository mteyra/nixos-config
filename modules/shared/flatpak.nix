{ lib, pkgs, ... }:

# Flatpak apps that aren't in nixpkgs, installed declaratively.
# Two minutes after boot (so login is never delayed), a service adds Flathub
# and installs every app listed below that is missing (system-wide). It never
# removes anything: `flatpak uninstall <id>` does that. Retries every 5 minutes
# while offline. Log: journalctl -u flatpak-declarative

let
  apps = [
    "org.vinegarhq.Sober" # Roblox client (not packaged in nixpkgs)
  ];
in
{
  services.flatpak.enable = true;

  systemd.services.flatpak-declarative = {
    description = "Install the Flatpak apps listed in modules/shared/flatpak.nix";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.flatpak ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure"; # e.g. no network yet
      RestartSec = "5min";
    };
    unitConfig.StartLimitIntervalSec = 0;
    script = ''
      flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
      for app in ${lib.escapeShellArgs apps}; do
        if ! flatpak info --system "$app" >/dev/null 2>&1; then
          echo "Installing $app"
          flatpak install --system --noninteractive --assumeyes flathub "$app"
        fi
      done
    '';
  };

  systemd.timers.flatpak-declarative = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnBootSec = "2min";
  };
}
