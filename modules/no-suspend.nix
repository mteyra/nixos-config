{ ... }:

# No suspend (D93 in mteyra/agentic-secretary)
# ============================================
# Marc: "And ALSO NO SUSPENSIONSSSSSS." The laptop never sleeps: closing the
# lid does nothing, and systemd refuses suspend and hibernate, so no menu,
# key or program can put it to sleep. With D92 (no lock screen) there is then
# nothing on this laptop that can lock Marc out.
#
# A closed laptop keeps running: in a bag it stays warm and the battery drains,
# so shut it down instead. At 4 % UPower still powers off cleanly
# (battery-guard.nix).
#
# Option names checked for this nixpkgs (26.11, f4a03c0) and systemd 262:
# services.logind.settings.Login is logind.conf(5), systemd.sleep.settings.Sleep
# is systemd-sleep.conf(5).
#
# Check:  systemd-analyze cat-config systemd/logind.conf | grep HandleLid
#         systemctl suspend      (refused: "Sleep verb … not supported")

{
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };

  # AllowSuspend=no and AllowHibernation=no also rule out hybrid sleep and
  # suspend-then-hibernate (systemd-sleep.conf(5)).
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
  };
}
