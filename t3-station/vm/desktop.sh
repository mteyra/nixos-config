#!/usr/bin/env bash
# desktop.sh - computer use, lane 2: a virtual desktop the agents own.
#
#   bash ~/station/vm/desktop.sh
#
# Display :1 runs XFCE inside Xvnc (VNC bound to localhost only). noVNC shows it
# in any browser on your tailnet at https://<vm>.<tailnet>.ts.net:8443/vnc.html,
# so you can watch the agent or take over for a login. computer-use-linux is the
# MCP server agents use to see and drive that desktop. Run bootstrap.sh first.
set -euo pipefail

CU_VERSION="${CU_VERSION:-v0.7.67}"   # computer-use-linux release, checked against its .sha256
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mwarning: %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31merror: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run this as your normal user, not root"
command -v t3 >/dev/null 2>&1 || [ -x "$HOME/.local/bin/t3" ] || die "run bootstrap.sh first"
# Passwordless sudo first: on cloud images `sudo -v` asks for a password the
# ubuntu user doesn't have, because %sudo's rule (not NOPASSWD) also matches.
sudo -n true 2>/dev/null || sudo -v || die "this script needs sudo"
export PATH="$HOME/.local/bin:$PATH"
XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export XDG_RUNTIME_DIR

say "1/6  Desktop packages (XFCE, TigerVNC, noVNC, accessibility bus, X11 input tools)"
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  tigervnc-standalone-server tigervnc-tools \
  xfce4-session xfwm4 xfce4-panel xfdesktop4 xfce4-terminal xfce4-settings thunar \
  dbus-x11 dbus-user-session at-spi2-core \
  novnc websockify xdotool wmctrl x11-utils \
  fonts-dejavu-core fonts-noto-color-emoji

say "2/6  Google Chrome (a full browser on the agent desktop)"
if ! command -v google-chrome >/dev/null; then
  deb="$(mktemp --suffix=.deb)"
  curl -fsSL -o "$deb" https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
  chmod 644 "$deb"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$deb"
  rm -f "$deb"
fi

say "3/6  VNC password (8 characters, stays on this VM)"
cfg="$HOME/.config/agent-desktop"
install -d -m 700 "$cfg"
if [ ! -s "$cfg/passwd" ]; then
  pw="$(python3 -c 'import secrets,string; a=string.ascii_letters+string.digits; print("".join(secrets.choice(a) for _ in range(8)))')"
  printf '%s\n' "$pw" | vncpasswd -f > "$cfg/passwd"
  printf '%s\n' "$pw" > "$cfg/password.txt"
  chmod 600 "$cfg/passwd" "$cfg/password.txt"
fi

say "4/6  Desktop services: Xvnc :1 + XFCE + noVNC (all on localhost)"
install -d "$HOME/.config/systemd/user"
install -m 644 "$HERE/systemd/agent-xvnc.service" "$HERE/systemd/agent-xfce.service" \
  "$HERE/systemd/agent-novnc.service" "$HOME/.config/systemd/user/"
systemctl --user daemon-reload
systemctl --user start dbus.socket 2>/dev/null || true
systemctl --user enable --now agent-xvnc.service agent-xfce.service agent-novnc.service
sleep 3
systemctl --user --no-pager --lines=0 status agent-xvnc.service agent-xfce.service agent-novnc.service || true

say "5/6  Show noVNC on your tailnet only (HTTPS port 8443)"
tailscale serve --bg --https=8443 http://127.0.0.1:6080
host="$(tailscale status --json | jq -r '.Self.DNSName' | sed 's/\.$//')"

say "6/6  computer-use-linux ${CU_VERSION}"
case "$(uname -m)" in
  x86_64)  target=x86_64-unknown-linux-gnu ;;
  aarch64) target=aarch64-unknown-linux-gnu ;;
  *) die "unsupported CPU: $(uname -m)" ;;
esac
base="https://github.com/agent-sh/computer-use-linux/releases/download/${CU_VERSION}"
work="$(mktemp -d)"
(
  cd "$work"
  asset="computer-use-linux-$target"
  curl -fsSLO "$base/$asset"
  curl -fsSLO "$base/$asset.sha256"
  sha256sum -c "$asset.sha256"
  install -D -m 0755 "$asset" "$HOME/.local/bin/computer-use-linux"
)
rm -rf "$work"

# GUI apps that agents start from their shell should land on the agent desktop.
envfile="$HOME/.t3/service.env"
mkdir -p "$(dirname "$envfile")"
touch "$envfile"
grep -q '^DISPLAY=' "$envfile" || echo 'DISPLAY=:1' >> "$envfile"
t3 service restart || warn "restart T3 yourself: t3 service restart"

# MCP entry for T3 (Settings -> Tools -> Add): paths filled in for this machine.
cat > "$HOME/station-mcp-desktop.json" <<EOF
{
  "mcpServers": {
    "desktop": {
      "command": "$HOME/.local/bin/computer-use-linux",
      "args": ["mcp"],
      "env": {
        "DISPLAY": ":1",
        "XDG_RUNTIME_DIR": "$XDG_RUNTIME_DIR",
        "DBUS_SESSION_BUS_ADDRESS": "unix:path=$XDG_RUNTIME_DIR/bus"
      }
    }
  }
}
EOF

# Turn on AT-SPI accessibility (GNOME toolkit-accessibility key, kept in dconf): XFCE leaves
# it off, and without it agents get no accessibility trees.
DISPLAY=:1 DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus" \
  "$HOME/.local/bin/computer-use-linux" setup >/dev/null || warn "computer-use-linux setup failed; accessibility trees stay off"

say "Readiness check (want: can_register_mcp_tools, can_build_accessibility_tree, can_query_windows = true)"
DISPLAY=:1 DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus" \
  "$HOME/.local/bin/computer-use-linux" doctor | jq '.readiness' || warn "doctor failed; see the guide's troubleshooting table"

cat <<EOF

Agent desktop is up.
  Watch or take over:  https://${host}:8443/vnc.html?autoconnect=1&resize=scale
  VNC password:        $(cat "$cfg/password.txt")
  MCP entry for T3:    $HOME/station-mcp-desktop.json  (paste into Settings -> Tools)
  Then tool approvals: bash $HERE/codex-permissions.sh
EOF
