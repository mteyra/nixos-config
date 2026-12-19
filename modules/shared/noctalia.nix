{ pkgs, inputs, ... }:

# Noctalia shell (github:noctalia-dev/noctalia, legacy-v4 branch).
# Its settings, colour scheme and plugins are in home/noctalia/ and linked to
# ~/.config/noctalia by modules/shared/home.nix. The binary caches are in core.nix.

let
  noctalia = inputs.noctalia.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  environment.systemPackages = [
    noctalia
    # `noctalia-ipc launcher toggle` etc. from a terminal or script
    (pkgs.writeShellScriptBin "noctalia-ipc" ''
      exec ${noctalia}/bin/noctalia-shell ipc call "$@"
    '')
  ];

  # Supervised user service for Noctalia shell & launcher daemon.
  # Automatically restarts if Wayland disconnects or after system sleep/resume.
  systemd.user.services.noctalia-shell = {
    description = "Noctalia Desktop Shell & Launcher Daemon";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    environment = {
      QSG_RHI_BACKEND = "vulkan";
    };
    serviceConfig = {
      ExecStart = "${noctalia}/bin/noctalia-shell";
      Restart = "always";
      RestartSec = 2;
    };
  };
}
