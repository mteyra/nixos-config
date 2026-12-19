{ pkgs, lib, ... }:

# AI lid guard: close the lid while an AI agent works, sleep when it is done
# ==========================================================================
# Extends modules/shared/sleep.nix (lid close = suspend-then-hibernate on battery,
# suspend on AC). Nothing changes when no AI work is running.
#
# While an AI agent is working, a user daemon holds a systemd-logind
# "handle-lid-switch" block inhibitor. If the lid is closed during that time
# the laptop stays awake (Wi-Fi up, agent keeps running) with the internal
# screen switched off. When the work is finished (+90 s grace) the inhibitor is
# released and logind runs the normal lid action from sleep.nix on the
# still-closed lid. The daemon re-issues that action itself if logind has not
# acted within 20 s.
#
# What counts as "AI work":
#   - Antigravity: hooks in ~/.gemini/config/hooks.json (every conversation and
#     subagent, from the first model call to Stop), plus recent writes to a
#     conversation's transcript/database (covers conversations that were
#     already running before the hooks existed).
#   - Claude Code: /etc/claude-code/managed-settings.json hooks
#     (UserPromptSubmit -> Stop/SessionEnd).
#   - Codex CLI: /etc/codex/hooks.json hooks (UserPromptSubmit -> Stop), plus
#     the CPU heuristic below as a fallback.
#   - Other agent CLIs / local models (gemini, aider, opencode, goose, crush,
#     cursor-agent, amp, qwen, ollama, llama.cpp): their process tree using
#     >= 1.5 % CPU within the last 5 min.
#   - Anything else (e.g. a browser tab): `ai-lid-guard hold 45m`.
#
# Safety caps (release early -> normal lid sleep): battery <= 20 % on battery,
# 4 h held with the lid closed, CPU package >= 95 C for 3 min.
#
# Use:
#   ai-lid-guard status       would closing the lid now wait? for what?
#   ai-lid-guard hold 45m     manual hold (e.g. browser AI); `hold off` cancels
#   ai-lid-guard history      past guarded lid closes
#   journalctl --user -u ai-lid-guard
#
# Rollback: remove its import from hosts/X1/default.nix and rebuild (switch).

let
  settings = {
    AILG_GRACE_S = "90"; # quiet time after the last activity before release
    AILG_AGY_ACTIVITY_S = "120"; # Antigravity file-write activity window
    AILG_HEUR_CPU_PCT = "1.5"; # CPU-heuristic busy threshold (% of one core)
    AILG_HEUR_GRACE_S = "300"; # CPU-heuristic linger after the last busy sample
    AILG_MAX_HOLD_S = toString (4 * 3600);
    AILG_BATTERY_FLOOR = "20";
    AILG_TEMP_LIMIT_C = "95";
    AILG_TEMP_LIMIT_S = "180";
    AILG_INTERNAL_OUTPUT = "eDP-1";
  };

  guard = pkgs.runCommand "ai-lid-guard" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    install -Dm755 ${./ai-lid-guard.py} $out/libexec/ai-lid-guard.py
    makeWrapper ${pkgs.python3}/bin/python3 $out/bin/ai-lid-guard \
      --add-flags $out/libexec/ai-lid-guard.py \
      --prefix PATH : ${lib.makeBinPath [ pkgs.libnotify pkgs.coreutils ]} \
      --suffix PATH : /run/current-system/sw/bin \
      ${lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "--set-default ${k} ${v}") settings)}
  '';

  hook = src: event: "${guard}/bin/ai-lid-guard hook ${src} ${event}";

  # Claude Code / Codex share the same hooks.json shape.
  cliHooks = src: events: {
    hooks = lib.mapAttrs (_: event: [
      { hooks = [ { type = "command"; command = hook src event; } ]; }
    ]) events;
  };
in
{
  environment.systemPackages = [ guard ];

  systemd.user.services.ai-lid-guard = {
    description = "Keep the laptop awake with the lid closed while AI agents work";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${guard}/bin/ai-lid-guard daemon";
      Restart = "always";
      RestartSec = 5;
      KillMode = "control-group"; # the inhibitor child never outlives the daemon
    };
  };

  # Antigravity (global customization root ~/.gemini/config).
  home-manager.users.haunted.home.file.".gemini/config/hooks.json".text = builtins.toJSON {
    ai-lid-guard = {
      PreInvocation = [ { type = "command"; command = hook "antigravity" "start"; timeout = 5; } ];
      Stop = [ { type = "command"; command = hook "antigravity" "stop"; timeout = 5; } ];
    };
  };

  # Claude Code managed (system) settings: merged with ~/.claude/settings.json.
  environment.etc."claude-code/managed-settings.json".text = builtins.toJSON (
    cliHooks "claude" {
      UserPromptSubmit = "start";
      Stop = "stop";
      SessionEnd = "stop";
    }
  );

  # Codex system-level hooks.
  environment.etc."codex/hooks.json".text = builtins.toJSON (
    cliHooks "codex" {
      UserPromptSubmit = "start";
      Stop = "stop";
    }
  );
}
