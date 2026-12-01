{ config, pkgs, ... }:

# The agentic secretary's laptop helper (design step 9; D63 in mteyra/agentic-secretary)
# ===========================================================================
# `laptop-hands` (laptop-hands.py) connects *out* to the council and asks every
# 20 seconds whether there is anything to do (every 10 minutes while the
# council's hands are paused). Nothing on this laptop listens on the network.
# It runs only commands from a fixed list, each with its own handler (D77):
# `notify` (a desktop notification), `open` (a plain web link in the browser)
# and `close` (the Coach's focus guard, D114: the active window, only if it is
# the laptop label named; a browser loses only the tab). No lock: this laptop
# has no lock screen (D92). A new command is a new handler here, so nothing can
# appear by surprise.
#
# The token is read at run time from ~/.secrets/secretary-hands.token (chmod
# 600), never in the Nix store or this repository. Until it exists, the
# service doesn't start.
#
# Check:  systemctl --user status laptop-hands
#         journalctl --user -u laptop-hands -n 20
#         laptop-hands --once      (ask once, by hand)

let
  hands = pkgs.writers.writePython3Bin "laptop-hands" {
    flakeIgnore = [ "E501" ]; # long lines are fine
  } (builtins.readFile ./laptop-hands.py);
in
{
  environment.systemPackages = [ hands ];

  systemd.user.services.laptop-hands = {
    description = "Agentic secretary: the laptop helper (asks the council for commands)";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionPathExists = "%h/.secrets/secretary-hands.token";
    # notify-send for notifications; xdg-open for links, and the browser it
    # starts by name (firefox.desktop says `Exec=firefox`), which is in the
    # system profile; hyprctl for close (the same package tablet-mode uses)
    path = [ pkgs.libnotify pkgs.xdg-utils config.programs.hyprland.package "/run/current-system/sw" ];
    environment.SECRETARY_HANDS_URL = "https://secretary.mteyra.workers.dev/hands";
    serviceConfig = {
      ExecStart = "${hands}/bin/laptop-hands";
      Restart = "always";
      RestartSec = "30s";
    };
  };
}
