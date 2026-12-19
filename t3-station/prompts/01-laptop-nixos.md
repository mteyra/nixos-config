# Prompt: add the T3 station module to my NixOS config

Paste everything below the line into Claude Code or Antigravity, running on the
laptop in ~/Projects/nixos-config.

---

Task: wire `t3-station/laptop/t3-station.nix` (already in this repo, read it first)
into my NixOS config for this ThinkPad (NixOS + Hyprland, user `haunted`).

Work in four parts and stop at each CHECK-IN for my answer.

1. Read only. Find out how this config builds: flake or channels, which nixpkgs
   branch, the host name, and where modules are imported. Tell me in at most
   five lines. CHECK-IN.
2. Import `t3-station/laptop/t3-station.nix` from the host's configuration and
   set `station.user = "haunted";`. Leave `station.localComputerUse.enable` off.
3. Only if `pkgs.t3code` does not exist on my nixpkgs branch: add nixos-unstable
   (a flake input, or a pinned import for channels) and set
   `station.t3codePackage` from it. Take nothing else from unstable.
4. Build without switching (`nixos-rebuild build --flake .#<host>`, or
   `nixos-rebuild build` for channels). Fix only errors this change caused.
   Show me the diff and the build result. CHECK-IN. I run
   `sudo nixos-rebuild switch` myself.

You may not: refactor or reformat other files, update flake.lock beyond adding
the new input, touch other modules, enable localComputerUse, run
`nixos-rebuild switch` or `boot`, or commit before I say so. Commits are
authored as me with no AI attribution lines.
