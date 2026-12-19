# Prompt (optional): computer use on the laptop's own Hyprland session

Only for tasks that must happen on the ThinkPad itself (testing your waybar or
Hyprland config, a GUI app that only runs locally). The agent moves your real
pointer and keyboard while it works. Everything else belongs on fau-dev.
Paste everything below the line into Claude Code on the laptop.

---

Task: give my local T3 environment a computer-use MCP server for this Hyprland
session. Stop at each CHECK-IN.

1. In ~/Projects/nixos-config set `station.localComputerUse.enable = true;`
   next to the other `station.*` settings and run `nixos-rebuild build` (not
   switch). Show me the diff. CHECK-IN. I switch and log out and back in.
2. Install computer-use-linux v0.7.67 from its GitHub release into
   ~/.local/bin: download `computer-use-linux-x86_64-unknown-linux-gnu` and its
   `.sha256`, verify with `sha256sum -c`, install as
   ~/.local/bin/computer-use-linux. nix-ld is already on, so the prebuilt
   binary runs.
3. Run `computer-use-linux doctor | jq .readiness` and show me the result.
   If a blocker names a missing package or setting, tell me which NixOS option
   fixes it; do not install anything imperatively. CHECK-IN.
4. Tell me the exact JSON to add in T3 under Settings -> Tools for the laptop
   environment only (server name `desktop`, command = the absolute binary
   path, args `["mcp"]`). I add it myself.

You may not: run `nixos-rebuild switch`, install packages with nix-env or
nix profile, change Hyprland or waybar config, or enable shell access in the
MCP server (COMPUTER_USE_LINUX_ENABLE_SHELL stays unset).
