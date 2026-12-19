# t3-station.nix - laptop side of the T3 Code station (ThinkPad X1 Yoga, NixOS + Hyprland).
#
# Import this file from your host configuration. It provides:
#   - the `t3` CLI and server, T3 Code 0.1.16 built from source (t3code.nix),
#     the same release fau-dev runs;
#   - the X1-local environment: `t3 serve` as a systemd user service while you
#     are logged in, on 127.0.0.1:3773 (private Tailscale Serve is configured
#     separately; see remote-access.md for pairing and publish-only alerts);
#   - the "T3 Code" app (t3-launcher.nix): a Chrome app window on X1-local in
#     which fau-dev is added as a second environment;
#   - Tailscale and nix-ld, as before.
#
# Optional: `station.localComputerUse.enable = true;` lets an agent drive this
# laptop's own Hyprland session (it moves your real pointer). Off by default;
# the FAU VM is where computer use normally runs.
{ config, lib, pkgs, ... }:

let
  cfg = config.station;
  local = cfg.local;
  url = "http://127.0.0.1:${toString local.port}/";
  # Stable path to the Codex T3 runs. T3 puts your login shell's PATH (with the
  # pinned global `codex`) ahead of its own, so it is named explicitly instead:
  # Settings -> Providers -> Codex -> Binary path.
  codexPath = "/etc/t3code/codex";

  # Fills in X1-local's settings on first start. A key that is already set
  # (for example, renamed in Settings) is left alone, so the UI stays in charge.
  seedSettings = pkgs.writeShellScript "t3code-seed-settings" ''
    set -euo pipefail
    umask 077
    dir="''${T3CODE_HOME:-$HOME/.t3}/userdata"
    settings="$dir/settings.json"
    ${pkgs.coreutils}/bin/mkdir -p "$dir"
    [ -s "$settings" ] || printf '{}\n' > "$settings"
    tmp="$(${pkgs.coreutils}/bin/mktemp "$settings.seed.XXXXXX")"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
    ${pkgs.jq}/bin/jq \
      --arg name ${lib.escapeShellArg local.environmentName} \
      --arg mode ${lib.escapeShellArg local.defaultRuntimeMode} \
      --arg codex ${lib.escapeShellArg codexPath} '
        (if ((.environmentName // "") == "") then .environmentName = $name else . end)
        | (if has("defaultRuntimeMode") then . else .defaultRuntimeMode = $mode end)
        | (if ((.providerInstances.codex.config.binaryPath // "") == "")
           then .providerInstances.codex.driver = (.providerInstances.codex.driver // "codex")
              | .providerInstances.codex.config.binaryPath = $codex
           else . end)
      ' "$settings" > "$tmp"
    if ! ${pkgs.diffutils}/bin/cmp -s "$tmp" "$settings"; then
      ${pkgs.coreutils}/bin/mv "$tmp" "$settings"
    fi
  '';
in
{
  options.station = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "haunted";
      description = "Your login name on this laptop.";
    };

    codexPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.codex;
      defaultText = lib.literalExpression "pkgs.codex";
      description = ''
        Codex CLI that T3 runs, linked at /etc/t3code/codex and set as the
        Codex binary path on first start. T3 Code 0.1.16 refuses Codex older
        than 0.159.0. Your shell's `codex` is not affected.
      '';
    };

    t3codePackage = lib.mkOption {
      type = lib.types.package;
      default = import ./t3code.nix { inherit pkgs lib; codex = cfg.codexPackage; };
      defaultText = lib.literalExpression "import ./t3code.nix { inherit pkgs lib; codex = config.station.codexPackage; }";
      description = ''
        T3 Code CLI and server (`t3`). Defaults to 0.1.16 built from source with
        nixpkgs' own expression; switch to pkgs.t3code once nixpkgs catches up.
      '';
    };

    local = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run this laptop's T3 server (X1-local) while you are logged in.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 3773;
        description = "Loopback port of the X1-local server.";
      };
      environmentName = lib.mkOption {
        type = lib.types.str;
        default = "X1-local";
        description = "Environment name, written only if none is set yet.";
      };
      defaultRuntimeMode = lib.mkOption {
        type = lib.types.enum [ "approval-required" "auto-accept-edits" "auto" "full-access" ];
        # T3's own default is full-access. On the laptop, edits inside the project
        # are fine, commands run in Codex's sandbox, and anything beyond that asks
        # you (not an automatic reviewer).
        default = "auto-accept-edits";
        description = "Permission mode for new threads, written only if none is set yet.";
      };
    };

    app.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "The T3 Code app window (Chrome app on X1-local).";
    };

    localComputerUse.enable = lib.mkEnableOption
      "computer use on this laptop's own Hyprland session (the agent moves your real pointer)";
  };

  config = lib.mkMerge [
    {
      assertions = [{
        assertion = lib.versionAtLeast (lib.getVersion cfg.codexPackage) "0.159.0";
        message = "station.codexPackage is Codex ${lib.getVersion cfg.codexPackage}; T3 Code 0.1.16 needs >= 0.159.0.";
      }];

      environment.systemPackages = [ cfg.t3codePackage ];

      # Private network between the laptop, the iPhone and the FAU VM.
      services.tailscale.enable = true;
      networking.firewall.trustedInterfaces = [ "tailscale0" ];
      networking.firewall.allowedUDPPorts = [ config.services.tailscale.port ];

      # Prebuilt Linux binaries expect a normal dynamic loader; nix-ld provides one.
      programs.nix-ld.enable = true;
    }

    (lib.mkIf local.enable {
      environment.etc."t3code/codex".source = lib.getExe' cfg.codexPackage "codex";

      # Not `t3 service install`: that downloads a prebuilt runtime into ~/.t3
      # and runs it from there. Here the server is the Nix package, so updates
      # only come from a rebuild. A plain `t3 serve` has no self-updater.
      systemd.user.services.t3code = {
        description = "T3 Code server (${local.environmentName}, ${url})";
        documentation = [ "https://t3.codes/docs/background-service" ];
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        unitConfig = {
          ConditionUser = cfg.user;
          StartLimitIntervalSec = 300;
          StartLimitBurst = 5;
        };
        # Agents find claude, codex, agy, gh and git here, as in your shell.
        path = [
          "/run/wrappers"
          "/etc/profiles/per-user/${cfg.user}"
          "/run/current-system/sw"
        ];
        # Public upstream application identifiers, not credentials. Supplying
        # them only makes Connect available; user authorization with
        # `connect link --publish-only` is a separate, explicit step.
        environment = (builtins.fromJSON (builtins.readFile ./connect-public.json)) // {
          T3CODE_HOME = "%h/.t3";
        };
        serviceConfig = {
          Type = "simple";
          WorkingDirectory = "%h";
          ExecStartPre = "-${seedSettings}";
          ExecStart = "${lib.getExe' cfg.t3codePackage "t3"} serve --host 127.0.0.1 --port ${toString local.port}";
          # Same process settings as the unit `t3 service install` writes.
          KillMode = "mixed";
          OOMPolicy = "continue";
          Restart = "always";
          RestartSec = 5;
          # Agents run as you but cannot gain privileges (no sudo, no setuid).
          NoNewPrivileges = true;
        };
      };
    })

    (lib.mkIf cfg.app.enable {
      environment.systemPackages = [
        (import ./t3-launcher.nix {
          inherit pkgs lib url;
          src = cfg.t3codePackage.unwrapped.src;
        })
      ];
    })

    (lib.mkIf cfg.localComputerUse.enable {
      # Input fallback through uinput (ydotoold) for Wayland.
      programs.ydotool.enable = true;
      users.users.${cfg.user}.extraGroups = [ "ydotool" ];

      # Accessibility trees for GTK, Qt and Electron apps.
      services.gnome.at-spi2-core.enable = true;

      # Screenshots (grim) and Unicode typing (wtype) on Hyprland.
      environment.systemPackages = with pkgs; [ grim wtype jq ];
    })
  ];
}
