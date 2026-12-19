# t3-station

Files for the T3 Code station: the T3 Code app on the ThinkPad and iPhone, the
agents on a FAU Compute Cloud VM that runs 24/7, reached privately over
Tailscale. The step-by-step guide is the doc "T3 Code station setup".

Put this folder in your nixos-config repo (`~/Projects/nixos-config/t3-station/`)
and commit it: it is machine config, and it lets you rebuild the VM anywhere.
Never commit `vm/cloud-init.yaml` with a real Tailscale auth key in it.

| File | What it is | When |
| --- | --- | --- |
| `vm/cloud-init.yaml` | First-boot script: installs Tailscale and joins your tailnet as `fau-dev` | Phase 2, pasted into the VM launch dialog |
| `vm/bootstrap.sh` | Node.js, GitHub CLI, agent sandbox (bubblewrap + AppArmor `bwrap-userns-restrict`), T3 Code background service, T3 browser, Claude defaults | Phase 3 |
| `vm/after-gh-login.sh` | Git identity from your GitHub account, clones your repos into `~/code` | Phase 3, after `gh auth login` |
| `vm/desktop.sh` + `vm/systemd/*.service` | Agent desktop (Xvnc + XFCE + noVNC) and the computer-use MCP server | Phase 4 |
| `vm/codex-permissions.sh` | Codex per-tool approvals for the desktop MCP server (`~/.codex/config.toml`) | Phase 4, after desktop.sh |
| `vm/mcp-browser-fallback.json` | Playwright MCP, off by default; only if an agent lacks T3's browser tools | Phase 4, only if needed |
| `laptop/t3-station.nix` | NixOS module: `t3` CLI, X1-local server (user service, 127.0.0.1:3773), T3 Code app window, Tailscale, nix-ld, optional local computer use | Phase 1 |
| `laptop/t3code.nix` | T3 Code 0.1.16 built from source with nixpkgs' expression (CLI/server only, no Electron) | Phase 1 |
| `laptop/t3-launcher.nix` | "T3 Code" app: Chrome app window on X1-local, official icon, own profile | Phase 1 |
| `prompts/01-laptop-nixos.md` | Ready prompt: wire the module into your config | Phase 1 |
| `prompts/02-workflow-sync.md` | Ready prompt: one workflow for Claude and Antigravity per repo | Phase 5 |
| `prompts/03-local-computer-use.md` | Ready prompt: computer use on the laptop's own Hyprland | Optional |
| `theme/winter.json` | Winter theme for the T3 app: `t3 theme set <path to winter.json>` on the laptop, or import it under Settings -> Appearance -> Create theme | Any time |

Copy the folder to the VM over Tailscale SSH from the laptop (it lands as
`~/station`, so the scripts run as `bash ~/station/vm/<script>.sh`):

```bash
scp -r ~/Projects/nixos-config/t3-station ubuntu@fau-dev:station
```

Written against T3 Code CLI 0.1.16 (the installer fetches the latest), with
computer-use-linux pinned to v0.7.67, Node.js 24 and Ubuntu 24.04.
