# copilot-council-quota.nix - Read-only Copilot Council quota adapter for T3 Code
#
# Architecture (strict credential separation):
#   1. copilot-council-quota-fetch.service (+ 5-min timer)
#      - Runs as `copilot-council` with the existing encrypted systemd credential
#        (/etc/credstore.encrypted/copilot-council-token) and identical OS isolation.
#      - Calls official `copilot --headless --stdio` -> `account.getQuota`.
#      - Writes ONLY sanitized numeric quota fields to /run/copilot-council-quota/snapshot.json.
#   2. copilot-council-quota-http.service
#      - Runs as separate unprivileged user `copilot-council-quota` with ZERO access
#        to the PAT or the internet (IPAddressDeny=any, IPAddressAllow=127.0.0.1/32).
#      - Serves T3 Code's version 1 JSON quota schema at http://127.0.0.1:8791/quota
#        bound to providerInstanceId = "copilot_shs".
#
# Rollback:
#   Remove `../../modules/personal/copilot-council-quota.nix` from hosts/X1/default.nix and rebuild.
{ config, lib, pkgs, ... }:

let
  fetchUser = "copilot-council";
  httpUser = "copilot-council-quota";
  quotaGroup = "copilot-council-quota";

  ghHost = "shs.ghe.com";
  credName = "copilot_github_token";
  credFile = "/etc/credstore.encrypted/copilot-council-token";

  cacheDir = "/run/copilot-council-quota";
  cacheFile = "${cacheDir}/snapshot.json";
  listenPort = 8791;

  fetchExec = pkgs.writeShellScript "copilot-council-quota-fetch" ''
    set -euo pipefail
    export COPILOT_QUOTA_BIN=${lib.escapeShellArg (lib.getExe pkgs.github-copilot-cli)}
    export COPILOT_QUOTA_GH_HOST=${lib.escapeShellArg ghHost}
    export COPILOT_QUOTA_CRED_NAME=${lib.escapeShellArg credName}
    export COPILOT_QUOTA_CACHE_PATH=${lib.escapeShellArg cacheFile}
    exec ${pkgs.python3}/bin/python3 -I ${./copilot-council-quota-fetch.py}
  '';

  httpExec = pkgs.writeShellScript "copilot-council-quota-http" ''
    set -euo pipefail
    export COPILOT_QUOTA_CACHE_PATH=${lib.escapeShellArg cacheFile}
    export COPILOT_QUOTA_PORT=${lib.escapeShellArg (toString listenPort)}
    export COPILOT_QUOTA_PROVIDER_ID="copilot_shs"
    exec ${pkgs.python3}/bin/python3 -I ${./copilot-council-quota-http.py}
  '';
in
{
  # Dedicated credential-free user/group for the local HTTP adapter.
  users.groups.${quotaGroup} = { };
  users.users.${httpUser} = {
    isSystemUser = true;
    group = quotaGroup;
    home = "/var/empty";
    shell = "${pkgs.shadow}/bin/nologin";
    description = "Credential-free local HTTP quota adapter for Copilot Council";
  };

  # Runtime directory for sanitized numeric quota snapshot only:
  # writable by `copilot-council`, readable by `copilot-council-quota`, inaccessible to others.
  systemd.tmpfiles.rules = [
    "d ${cacheDir} 0750 ${fetchUser} ${quotaGroup} - -"
  ];

  # 1. Isolated periodic fetcher (reuses existing service identity & encrypted PAT).
  systemd.services.copilot-council-quota-fetch = {
    description = "Fetch sanitized Copilot Council quota via official account.getQuota";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = fetchUser;
      Group = quotaGroup;
      WorkingDirectory = "/var/empty";

      LoadCredentialEncrypted = [
        "${credName}:${credFile}"
      ];

      # Same mandatory OS-level isolation as copilot-council@.service
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      AmbientCapabilities = "";
      UMask = "0027";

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

      ReadWritePaths = [ cacheDir ];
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

      TasksMax = 64;
      MemoryMax = "1G";
      TimeoutStartSec = "30s";

      ExecStart = fetchExec;
    };
  };

  systemd.timers.copilot-council-quota-fetch = {
    description = "Refresh Copilot Council quota cache every 5 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "20s";
      OnUnitInactiveSec = "5min";
      AccuracySec = "15s";
    };
  };

  # 2. Credential-free loopback-only HTTP adapter for T3 Code (127.0.0.1:8791).
  systemd.services.copilot-council-quota-http = {
    description = "Copilot Council read-only local HTTP quota adapter (127.0.0.1:${toString listenPort})";
    after = [ "network.target" ];
    wants = [ "copilot-council-quota-fetch.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      User = httpUser;
      Group = quotaGroup;
      WorkingDirectory = "/var/empty";

      # Strictly credential-free & loopback-only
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
      MemoryDenyWriteExecute = true;

      ReadOnlyPaths = [ cacheDir ];
      InaccessiblePaths = [
        "-/etc/credstore.encrypted"
        "-/etc/nixos"
        "-/etc/ssh"
        "-/run/user"
        "-/run/dbus"
        "-/run/tailscale"
        "-/var/lib/copilot-council"
        "-/var/lib/agent-bridge"
        "-/var/lib/tailscale"
        "-/var/lib/nixcare"
      ];

      RestrictAddressFamilies = [ "AF_INET" ];
      IPAddressDeny = [ "any" ];
      IPAddressAllow = [ "127.0.0.1/32" ];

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

      TasksMax = 32;
      MemoryMax = "128M";
      Restart = "on-failure";
      RestartSec = "3s";

      ExecStart = httpExec;
    };
  };
}
