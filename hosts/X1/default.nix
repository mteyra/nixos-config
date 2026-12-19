{ pkgs, inputs, ... }:

# haunted's ThinkPad X1 Yoga Gen 3 (20LGS0GG00): i7-8650U, UHD 620, 16 GB,
# Btrfs on NVMe. Everything shared with other laptops is in modules/shared/;
# this file only holds what belongs to this one machine and its owner.

{
  imports = [
    ./hardware-configuration.nix

    # Personal services, only on this laptop
    ../../modules/personal/agent-bridge.nix        # fixed root actions for AI agents
    ../../modules/personal/ai-lid-guard.nix        # stay awake with the lid shut while an AI agent works
    ../../modules/personal/copilot-council.nix     # isolated Copilot ACP provider for T3 Code
    ../../modules/personal/copilot-council-quota.nix
    ../../modules/personal/fau-remote.nix          # FAU eduVPN + SSH shortcuts
    ../../modules/personal/health.nix              # Fitbit / Google Health sync
    # hands.nix: the agentic secretary's laptop helper, removed on 11 Dec 2026
    # when version zero was parked; the files are kept in
    # mteyra/agentic-secretary archive/laptop/ (ARCHIVE.md says how to put it back)
    ../../modules/personal/laptop-widget.nix       # screen time on the iPhone widget
    ../../modules/personal/tablet-mode.nix         # X1 Yoga touchscreen/pen + 360° hinge fixes
    ../../t3-station/laptop/t3-station.nix         # T3 Code server + app
  ];

  # ---- The one place with this laptop's personal values -----------------------
  my = {
    username = "haunted";
    hostName = "X1";
    repoPath = "/etc/nixos";
    timeZone = "Europe/Berlin";
    locale = "en_US.UTF-8";
    keyboardLayout = "de";
    # git name/email: kept in ~/.gitconfig on this laptop (not in this public repo)
    hardware = {
      cpu = "intel";
      gpu = "intel";
      battery = { chargeStart = 85; chargeStop = 90; }; # thinkpad_acpi, stored in the EC
      swapfileGiB = 16;                                 # 15 GiB RAM
    };
  };

  station.user = "haunted";
  # T3 Code 0.1.16 refuses Codex < 0.159.0, and flake.nix pins the global
  # `codex` to nixpkgs-prev (0.139.0). T3 alone gets current nixpkgs' Codex;
  # the `codex` in your shell stays pinned.
  station.codexPackage = inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.codex;

  # nixcare's local screen-time tracking (feeds the laptop widget)
  services.nixcare.track = {
    enable = true;
    activity.enable = true;
    browserExtensions.enable = true; # ActivityWatch add-on in Firefox
    # Sites with their own screen-time label (laptop widget, MP8). Any other
    # site counts as "firefox". Names are lowercased by laptop-widget-push.
    siteLabels = {
      "claude.ai" = "claude.ai";
      "chatgpt.com" = "chatgpt.com";
      "gemini.google.com" = "gemini";
      "aistudio.google.com" = "gemini";
      "youtube.com" = "youtube";
      "hdtodayz.org" = "hdtoday"; # films and series
      "github.com" = "github";
      "studon.fau.de" = "studon";
    };
  };
  services.nixcare.agentBridge.mode = "off"; # Require password per action (AUTH_ADMIN, no cached window)

  boot.kernelModules = [ "wacom" ]; # pen + touchscreen

  # Installed with 26.05. Never change this on an existing install.
  system.stateVersion = "26.05";
}
