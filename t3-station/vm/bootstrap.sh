#!/usr/bin/env bash
# bootstrap.sh - turns a fresh Ubuntu 24.04 VM into the T3 Code station.
#
# Run it as the normal user (ubuntu), never as root:
#     bash ~/station/vm/bootstrap.sh
#
# Safe to run again: each step checks before it changes anything.
# What it does: base packages, Node.js, GitHub CLI, T3 Code as an always-on
# background service, T3's built-in browser, Tailscale permission for T3,
# and Claude Code defaults (your commits carry no AI attribution lines).
set -euo pipefail

ENV_NAME="${ENV_NAME:-fau-dev}"   # how this machine is named in every T3 app
NODE_MAJOR="${NODE_MAJOR:-24}"

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mwarning: %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31merror: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run this as your normal user, not root (T3 refuses to run as root)"
command -v sudo >/dev/null || die "sudo is missing"
# Passwordless sudo first: on cloud images `sudo -v` asks for a password the
# ubuntu user doesn't have, because %sudo's rule (not NOPASSWD) also matches.
sudo -n true 2>/dev/null || sudo -v || die "this script needs sudo"
# shellcheck disable=SC1091
. /etc/os-release
[ "${ID:-}" = ubuntu ] || warn "written for Ubuntu 24.04; this is ${PRETTY_NAME:-unknown}"
command -v tailscale >/dev/null || die "tailscale is missing: the cloud-init step did not run (guide, phase 2)"

export PATH="$HOME/.local/bin:$PATH"
XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export XDG_RUNTIME_DIR

say "1/9  System packages"
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  git curl wget ca-certificates gnupg jq unzip zip ripgrep fd-find build-essential \
  pkg-config tmux htop python3 python3-venv dbus-user-session

say "2/9  Agent sandbox: bubblewrap + Ubuntu's AppArmor profile for it"
# Codex runs agent commands inside bubblewrap (bwrap), which needs an unprivileged
# user namespace. Ubuntu 24.04 restricts those through AppArmor
# (kernel.apparmor_restrict_unprivileged_userns=1) and ships a narrow profile that
# lets bwrap create one while its children get no capabilities, but leaves that
# profile in extra-profiles. Install and load it. The global restriction and
# AppArmor itself stay on. fonts-noto-cjk: CJK text in agent screenshots.
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  bubblewrap apparmor apparmor-profiles apparmor-utils fonts-noto-cjk
bwrap_src=/usr/share/apparmor/extra-profiles/bwrap-userns-restrict
bwrap_dst=/etc/apparmor.d/bwrap-userns-restrict
[ -f "$bwrap_src" ] || die "$bwrap_src is missing; apparmor-profiles did not install it"
# Never stack a second profile on /usr/bin/bwrap: stop if one already exists.
bwrap_other="$(sudo grep -l -E '^[[:space:]]*(profile[[:space:]]+[^[:space:]]+[[:space:]]+)?/usr/bin/bwrap([[:space:]]+flags=\([^)]*\))?[[:space:]]*\{' \
  /etc/apparmor.d/* 2>/dev/null | grep -v -x -F "$bwrap_dst" || true)"
[ -z "$bwrap_other" ] || die "another AppArmor profile already confines /usr/bin/bwrap: $bwrap_other (resolve it, then re-run)"
if ! sudo cmp -s "$bwrap_src" "$bwrap_dst"; then
  if [ -e "$bwrap_dst" ]; then
    # Back up outside /etc/apparmor.d, which AppArmor loads whole at boot.
    sudo install -d -m 0700 /var/backups/t3-station
    sudo cp -a "$bwrap_dst" "/var/backups/t3-station/bwrap-userns-restrict.$(date +%Y%m%d%H%M%S)"
  fi
  sudo install -m 0644 -o root -g root "$bwrap_src" "$bwrap_dst"
fi
sudo apparmor_parser -r -W "$bwrap_dst"   # load, or replace if already loaded
[ "$(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2>/dev/null || echo 0)" = 1 ] \
  || warn "kernel.apparmor_restrict_unprivileged_userns is not 1; this script leaves it as found"
# Codex appears once T3 installs it (Settings -> Providers); re-run this script then to test.
codex_bin="$(command -v codex || true)"
if [ -n "$codex_bin" ]; then
  if "$codex_bin" sandbox -- /bin/true; then echo "codex sandbox: ok"
  else warn "codex sandbox -- /bin/true failed; agent commands will not run sandboxed"; fi
else
  echo "codex not installed yet; test later with: codex sandbox -- /bin/true"
fi

say "3/9  Node.js ${NODE_MAJOR} (npx-based MCP servers need it)"
node_major() { node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0; }
if ! command -v node >/dev/null || [ "$(node_major)" -lt "$NODE_MAJOR" ]; then
  curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | sudo -E bash -
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nodejs
fi
echo "node $(node --version)"

say "4/9  GitHub CLI"
if ! command -v gh >/dev/null; then
  sudo install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
  sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gh
fi
gh --version | head -1

say "5/9  Keep your services running with nobody logged in (lingering)"
sudo loginctl enable-linger "$USER"
for _ in $(seq 1 30); do
  [ -S "$XDG_RUNTIME_DIR/systemd/private" ] && break
  sleep 1
done
systemctl --user daemon-reload
systemctl --user start dbus.socket 2>/dev/null || true   # per-user D-Bus, used by the agent desktop later

say "6/9  T3 Code: CLI, background service, built-in browser"
if ! command -v t3 >/dev/null; then
  curl -fsSL https://t3.codes/install.sh | sh
  hash -r
fi
command -v t3 >/dev/null || die "t3 did not land in ~/.local/bin; check the installer output above"
t3 --version
t3 service install
# Libraries, fonts and the Chrome sandbox profile for T3's built-in browser (agents browse with it).
sudo "$(command -v t3)" browser setup
# Lower the chance that the kernel's out-of-memory killer stops T3 when agents eat RAM.
t3 service protect --yes || warn "t3 service protect failed; run it again later"
t3 environment name "$ENV_NAME" || warn "could not set the environment name; set it later with: t3 environment name $ENV_NAME"

say "7/9  Tailscale: let T3 publish itself on your tailnet without sudo"
sudo tailscale set --operator="$USER"

say "8/9  Claude Code: commits stay yours (no Co-Authored-By, no PR footer)"
mkdir -p "$HOME/.claude"
settings="$HOME/.claude/settings.json"
[ -s "$settings" ] || echo '{}' > "$settings"
tmp="$(mktemp)"
jq '.attribution = {"commit": "", "pr": ""}' "$settings" > "$tmp" && mv "$tmp" "$settings"
echo "wrote $settings"

say "9/9  Workspace folder"
mkdir -p "$HOME/code"

cat <<EOF

Done. T3 Code runs as a background service and survives reboots and logouts.
  t3 status            shows how other devices can reach it
  t3 service status    shows the log path and health checks

Next steps (guide, phase 3):
  1. t3 pair --tailscale                          QR code for the iPhone app, link for the laptop app
  2. t3 connect link --publish-only --headless    push notifications only; no tunnel, no public endpoint
  3. gh auth login, then: bash $(dirname "$0")/after-gh-login.sh <owner/repo> ...
EOF
