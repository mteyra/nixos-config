# copilot-council.nix - Strongly isolated, reasoning-only Copilot Council ACP provider
#
# Architecture:
#   T3 Code (user: haunted, NoNewPrivileges=true)
#     -> /etc/t3code/copilot-council/copilot --acp --stdio   (unprivileged socat bridge)
#     -> /run/copilot-council/acp.sock                       (mode 0600, owned by haunted)
#     -> systemd socket activation (Accept=true)
#     -> copilot-council@<conn>.service                      (user: copilot-council)
#        * LoadCredentialEncrypted=copilot_github_token:/etc/credstore.encrypted/copilot-council-token
#        * Mandatory systemd sandboxing (ProtectHome, ProtectSystem=strict, PrivateTmp,
#          PrivateDevices, PrivateIPC, ProtectProc=invisible, InaccessiblePaths,
#          IPAddressDeny=localhost + IPAddressAllow=127.0.0.53/32)
#        * Dedicated read-only empty working directory (/var/lib/copilot-council/empty)
#        * Thin ACP stdio sanitizer + immutable Nix-store github-copilot-cli in reasoning-only mode
#
# Rollback:
#   Remove `../../modules/personal/copilot-council.nix` from hosts/X1/default.nix and rebuild.
{ config, lib, pkgs, ... }:

let
  clientUser = config.station.user or "haunted";
  clientGroup = "users";
  serviceUser = "copilot-council";
  serviceGroup = "copilot-council";

  ghHost = "shs.ghe.com";
  credName = "copilot_github_token";
  credFile = "/etc/credstore.encrypted/copilot-council-token";

  socketPath = "/run/copilot-council/acp.sock";
  stateRoot = "/var/lib/copilot-council";
  emptyWorkdir = "${stateRoot}/empty";
  copilotHome = "${stateRoot}/copilot-home";
  launcherPath = "/etc/t3code/copilot-council/copilot";

  # Thin server-side ACP wrapper executed inside the isolated systemd unit.
  councilExec = pkgs.writeShellScript "copilot-council-exec" ''
    set -euo pipefail
    export COPILOT_COUNCIL_BIN=${lib.escapeShellArg (lib.getExe pkgs.github-copilot-cli)}
    export COPILOT_COUNCIL_EMPTY_DIR=${lib.escapeShellArg emptyWorkdir}
    export COPILOT_COUNCIL_HOME=${lib.escapeShellArg copilotHome}
    export COPILOT_COUNCIL_GH_HOST=${lib.escapeShellArg ghHost}
    export COPILOT_COUNCIL_CRED_NAME=${lib.escapeShellArg credName}
    exec ${pkgs.python3}/bin/python3 -I ${./copilot-council-exec.py}
  '';

  # Unprivileged client launcher invoked by T3 Code as a Local ACP provider.
  # Basename is deliberately `copilot` so T3 Code keeps native Copilot ACP
  # session-event handling while never touching ~/.nix-profile/bin/copilot.
  clientLauncher = pkgs.writeShellScript "copilot" ''
    set -euo pipefail
    for arg in "$@"; do
      case "$arg" in
        --acp|--stdio) ;;
        *)
          echo "copilot-council: unsupported argument: $arg (only --acp --stdio is permitted)" >&2
          exit 64
          ;;
      esac
    done
    if [ ! -S ${lib.escapeShellArg socketPath} ]; then
      echo "copilot-council: service socket ${socketPath} is unavailable" >&2
      exit 69
    fi
    exec ${pkgs.socat}/bin/socat -t 2 STDIO UNIX-CONNECT:${lib.escapeShellArg socketPath}
  '';

  # Syncs ONLY providerInstances.copilot_shs in T3 Code's settings.json so T3
  # cannot accidentally launch the legacy PATH `copilot` / OAuth login, while
  # keeping all other providers, themes, and routing untouched.
  syncT3Provider = pkgs.writeShellScript "copilot-council-t3-sync" ''
    set -euo pipefail
    umask 077
    dir="''${T3CODE_HOME:-$HOME/.t3}/userdata"
    settings="$dir/settings.json"
    [ -s "$settings" ] || exit 0
    tmp="$(${pkgs.coreutils}/bin/mktemp "$settings.council.XXXXXX")"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
    ${pkgs.jq}/bin/jq \
      --arg cmd ${lib.escapeShellArg launcherPath} '
        .providerInstances = (.providerInstances // {})
        | .providerInstances.copilot_shs = (
            (.providerInstances.copilot_shs // {})
            | .driver = "acpRegistry"
            | .displayName = "Copilot - SHS (Council)"
            | .enabled = (if has("enabled") then .enabled else true end)
            | .usageAccess = "denied"
            | del(.environment)
            | .config = {
                source: "local",
                commandPath: $cmd,
                commandArgs: ["--acp", "--stdio"]
              }
          )
      ' "$settings" > "$tmp"
    if ! ${pkgs.diffutils}/bin/cmp -s "$tmp" "$settings"; then
      ${pkgs.coreutils}/bin/mv "$tmp" "$settings"
    fi
  '';
in
{
  users.groups.${serviceGroup} = { };
  users.users.${serviceUser} = {
    isSystemUser = true;
    group = serviceGroup;
    home = "/var/empty";
    shell = "${pkgs.shadow}/bin/nologin";
    description = "Isolated reasoning-only Copilot Council service";
  };

  # Ensure root-only encrypted credstore dir and isolated state/empty dirs exist.
  systemd.tmpfiles.rules = [
    "d /etc/credstore.encrypted 0700 root root - -"
    "d ${stateRoot} 0710 root ${serviceGroup} - -"
    "d ${emptyWorkdir} 0550 root ${serviceGroup} - -"
    "d ${copilotHome} 0700 ${serviceUser} ${serviceGroup} - -"
  ];

  # Stable root-owned launcher path for T3 Code Local ACP (mirrors /etc/t3code/codex).
  environment.etc."t3code/copilot-council/copilot".source = clientLauncher;

  systemd.sockets.copilot-council = {
    description = "Copilot Council isolated ACP stdio socket";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = socketPath;
      Accept = true;
      DirectoryMode = "0755";
      SocketUser = clientUser;
      SocketGroup = clientGroup;
      SocketMode = "0600";
      MaxConnections = 8;
      MaxConnectionsPerSource = 8;
    };
  };

  systemd.services."copilot-council@" = {
    description = "Copilot Council isolated ACP session";
    serviceConfig = {
      Type = "simple";
      User = serviceUser;
      Group = serviceGroup;
      WorkingDirectory = emptyWorkdir;

      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "journal";

      # Decrypted exclusively in PID 1 into a private per-instance ramfs mount.
      # Fails closed (243/CREDENTIALS) if the encrypted credential file is absent.
      LoadCredentialEncrypted = [
        "${credName}:${credFile}"
      ];

      # Mandatory OS-level isolation
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      AmbientCapabilities = "";
      UMask = "0077";

      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      PrivateIPC = true;
      ProtectProc = "invisible";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      # Node.js V8 JIT requires W+X mappings.
      MemoryDenyWriteExecute = false;

      ReadWritePaths = [ copilotHome ];
      InaccessiblePaths = [
        "-/etc/nixos"
        "-/etc/ssh"
        "-/run/user"
        "-/run/dbus"
        "-/run/tailscale"
        "-/var/lib/agent-bridge"
        "-/var/lib/tailscale"
        "-/var/lib/nixcare"
      ];

      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
      # Block loopback (T3 server :3773, local HTTP MCP servers), LAN, Tailscale,
      # FAU VM, link-local, and multicast while allowing systemd-resolved DNS.
      IPAddressDeny = [
        "localhost"
        "link-local"
        "multicast"
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "100.64.0.0/10"
        "fd7a:115c:a1e0::/48"
      ];
      IPAddressAllow = [ "127.0.0.53/32" ];

      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
        "~@mount"
        "~@reboot"
        "~@swap"
        "~@raw-io"
        "~@debug"
        "~@obsolete"
        "~@cpu-emulation"
        "~@module"
        "~@clock"
      ];

      # Resource caps to keep runaway sessions bounded.
      TasksMax = 128;
      MemoryMax = "2G";
      CPUQuota = "200%";

      ExecStart = councilExec;
    };
  };

  # Keep T3 Code's copilot_shs provider pointed at the isolated launcher.
  systemd.user.services.copilot-council-t3-sync = {
    description = "Sync T3 Code Copilot SHS provider to isolated Copilot Council launcher";
    before = [ "t3code.service" ];
    wantedBy = [ "t3code.service" ];
    unitConfig.ConditionUser = clientUser;
    serviceConfig = {
      Type = "oneshot";
      Environment = [ "T3CODE_HOME=%h/.t3" ];
      ExecStart = syncT3Provider;
      NoNewPrivileges = true;
    };
  };
}
