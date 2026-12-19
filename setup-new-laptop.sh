#!/usr/bin/env bash
# Set up this repository on a NEW laptop (the "brother" host), step 3-5 of README.md.
#
#   cd /etc/nixos && sudo bash setup-new-laptop.sh
#
# It asks a few questions (with detected defaults), fills them into
# hosts/brother/default.nix, writes this laptop's hardware-configuration.nix,
# and then offers to build and switch. It never touches the X1 host, and it
# keeps a copy of every file it changes (*.before-setup).
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
host="$repo/hosts/brother"
cfg="$host/default.nix"
hw="$host/hardware-configuration.nix"
installer_dir="/etc/nixos.installer" # where README step 2 moved the installer's files

say()  { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
ask()  { # ask <prompt> <default> -> answer on stdout
  local reply
  read -r -p "$1 [$2]: " reply </dev/tty
  printf '%s' "${reply:-$2}"
}
nix_str() { # a Nix string literal for any text
  local t="$1"
  t="${t//\\/\\\\}"; t="${t//\"/\\\"}"; t="${t//\$\{/\\\$\{}"
  printf '"%s"' "$t"
}
sed_escape() { printf '%s' "$1" | sed -e 's/[\\|&]/\\&/g'; }
set_value() { # set_value <nix attribute name> <nix value: nix_str "text" or a number>
  local v; v="$(sed_escape "$2")"
  grep -qE "^[[:space:]]*$1 = " "$cfg" || { warn "Could not find '$1 =' in $cfg"; return 1; }
  sed -i -E "0,/^([[:space:]]*$1 = )[^;]*;/s||\1$v;|" "$cfg"
}

[ "$(id -u)" = 0 ] || { echo "Please run with sudo: sudo bash $0"; exit 1; }
[ -d /sys/firmware/efi ] || warn "This laptop did not boot in UEFI mode. The config uses systemd-boot, which needs UEFI."
[ -f /etc/NIXOS ] || { echo "This is not NixOS. Install NixOS first (README.md, step 1)."; exit 1; }

owner="${SUDO_USER:-}"
installer_cfg=""
for f in "$installer_dir/configuration.nix" /etc/nixos/configuration.nix; do
  [ -f "$f" ] && { installer_cfg="$f"; break; }
done

# ---- Detect sensible defaults ----------------------------------------------
cpu=intel
grep -qm1 AuthenticAMD /proc/cpuinfo && cpu=amd

gpu=none
for v in /sys/class/drm/card*/device/vendor; do
  [ -f "$v" ] || continue
  case "$(cat "$v")" in
    0x10de) gpu=nvidia ;;                          # NVIDIA wins on hybrid laptops
    0x1002) [ "$gpu" = nvidia ] || gpu=amd ;;
    0x8086) [ "$gpu" = none ] && gpu=intel ;;
  esac
done

ram_gib=$(( ( $(awk '/MemTotal/ {print $2}' /proc/meminfo) + 1048575 ) / 1048576 ))
tz="$(timedatectl show -p Timezone --value 2>/dev/null || true)"; tz="${tz:-Europe/Berlin}"
kb="de"; state="26.05"
if [ -n "$installer_cfg" ]; then
  kb="$(sed -nE 's/.*(xkb\.layout|layout) = "([^"]+)".*/\2/p' "$installer_cfg" | head -n1)"; kb="${kb:-de}"
  state="$(sed -nE 's/.*system\.stateVersion = "([^"]+)".*/\1/p' "$installer_cfg" | head -n1)"; state="${state:-26.05}"
fi

say "Questions (press Enter to keep the value in [brackets])"
username="$(ask "Your login name (the one you created in the installer)" "${owner:-brother}")"
id "$username" >/dev/null 2>&1 || warn "  Note: user '$username' does not exist yet. It will be created; set its password with: sudo passwd $username"
fullname="$(ask "Your full name (shown on the login screen)" "")"
hostname_="$(ask "Name for this laptop (letters, digits, -)" "$(hostname 2>/dev/null || echo brother-laptop)")"
git_name="$(ask "Name for git commits (empty = skip)" "")"
git_email="$(ask "Email for git commits (empty = skip)" "")"
tz="$(ask "Time zone" "$tz")"
kb="$(ask "Keyboard layout (de, us, gb, fr, ...)" "$kb")"
cpu="$(ask "CPU: intel or amd" "$cpu")"
gpu="$(ask "GPU: intel, amd, nvidia or none" "$gpu")"
swap="$(ask "Swapfile for hibernation in GiB (about your RAM; 0 = none)" "$ram_gib")"
state="$(ask "NixOS version you installed (system.stateVersion)" "$state")"

case "$cpu" in intel|amd) ;; *) echo "CPU must be intel or amd"; exit 1 ;; esac
case "$gpu" in intel|amd|nvidia|none) ;; *) echo "GPU must be intel, amd, nvidia or none"; exit 1 ;; esac
[[ "$username" =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "Login names use lowercase letters, digits, - and _"; exit 1; }
[[ "$hostname_" =~ ^[A-Za-z0-9-]+$ ]] || { echo "Laptop names use letters, digits and -"; exit 1; }
[[ "$swap" =~ ^[0-9]+$ ]] || { echo "Swapfile size must be a whole number"; exit 1; }

# ---- Write hosts/brother/default.nix ---------------------------------------
say "Writing $cfg"
cp -n "$cfg" "$cfg.before-setup" || true
set_value username "$(nix_str "$username")"
set_value fullName "$(nix_str "$fullname")"
set_value hostName "$(nix_str "$hostname_")"
set_value repoPath "$(nix_str "$repo")"
set_value timeZone "$(nix_str "$tz")"
set_value keyboardLayout "$(nix_str "$kb")"
[ -n "$git_name" ]  && set_value name  "$(nix_str "$git_name")"
[ -n "$git_email" ] && set_value email "$(nix_str "$git_email")"
set_value cpu "$(nix_str "$cpu")"
set_value gpu "$(nix_str "$gpu")"
set_value swapfileGiB "$swap"
set_value system.stateVersion "$(nix_str "$state")"

# ---- Hardware configuration -------------------------------------------------
say "Writing $hw (disks, kernel modules) for THIS laptop"
cp -n "$hw" "$hw.before-setup" || true
nixos-generate-config --show-hardware-config > "$hw.new"
mv "$hw.new" "$hw"

# ---- Battery charge limit support ------------------------------------------
say "Battery charge limit"
if ls /sys/class/power_supply/BAT*/charge_control_end_threshold >/dev/null 2>&1; then
  echo "Supported: the laptop will stop charging at 90 % (change chargeStop in $cfg)."
elif ls /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode >/dev/null 2>&1; then
  warn "This Lenovo IdeaPad/Legion has 'conservation mode' (stops at ~60-80 %) instead."
  warn "README.md -> 'Battery charge limit' shows the one line to add."
else
  warn "No charge-limit control found on this laptop; the rest of battery care still applies."
  warn "README.md -> 'Battery charge limit' lists what to check for your brand."
fi

# ---- Ownership and git ------------------------------------------------------
# The desktop's settings (Noctalia, Hyprland, ...) are linked to files in this
# folder and saved by the apps as you, so you must own it.
if [ -n "$owner" ]; then
  chown -R "$owner:users" "$repo"
elif id "$username" >/dev/null 2>&1; then
  chown -R "$username:users" "$repo"
fi
if command -v git >/dev/null 2>&1; then
  git -c safe.directory="$repo" -C "$repo" add -A   # flakes only see files git knows about
else
  warn "git not found; run 'git add -A' in $repo before building (nix-shell -p git)."
fi

say "Done. Your settings are in $cfg"
echo "Build and switch with:"
echo "  sudo env NIX_CONFIG=\$'experimental-features = nix-command flakes\\naccept-flake-config = true' nixos-rebuild switch --flake $repo#brother"
reply="$(ask "Build and switch now? This downloads a few GB (y/N)" "n")"
if [ "$reply" = y ] || [ "$reply" = Y ]; then
  env NIX_CONFIG=$'experimental-features = nix-command flakes\naccept-flake-config = true' \
    nixos-rebuild switch --flake "$repo#brother"
  say "All set. Reboot, log in at the login screen, and you are in Hyprland + Noctalia."
  id "$username" >/dev/null 2>&1 && [ -z "$(passwd -S "$username" 2>/dev/null | awk '$2=="P"')" ] &&
    warn "Set your password first: sudo passwd $username"
fi
