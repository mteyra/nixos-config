# nixos-config

My NixOS laptop, fully reproducible: **Hyprland** with the **Noctalia** shell,
the CachyOS kernel, every app, every keybind, battery care and performance
tuning. It runs on my **ThinkPad X1 Yoga Gen 3** (host `X1`), and the same
setup installs on any other x86 laptop (host `brother`) so it looks, feels and
behaves exactly the same.

- **Setting up a second laptop?** Follow [Install on a new laptop](#install-on-a-new-laptop) below.
- **Keybinds:** [KEYBINDS.md](KEYBINDS.md)
- **What a rebuild can't bring back** (logins, keys, accounts): [MANUAL-SETUP.md](MANUAL-SETUP.md)

## What you get

| | |
| --- | --- |
| **Desktop** | `ly` login screen → Hyprland (Lua config) → Noctalia shell: floating bottom bar, app launcher, control center, notification history, on-screen display, session menu, lock screen |
| **Look** | the same Noctalia colour scheme and Frostglass GTK accents, blur and soft shadows, slightly transparent windows (95 % / 90 %), 1–3 px gaps, 5 px rounded corners, Bibata Modern Ice cursor, Papirus-Dark icons, adw-gtk3-dark GTK theme, Inter + JetBrainsMono Nerd Font, the same wallpaper |
| **Keybinds** | all of them, see [KEYBINDS.md](KEYBINDS.md): `Super+Enter` terminal, `Super+D` launcher, `Super+Shift+S` screenshot, … |
| **Apps** | Firefox (+ the same add-ons), Chrome, WhatsApp (web app), VS Code (+ the same extensions), kitty, fish + starship, Thunar, LibreOffice, Logseq, VLC, OBS, Kdenlive, Vesktop (Discord), Zoom, Steam, ProtonPlus, Sober (Roblox, Flatpak), Claude Code, Codex, Copilot CLI, Antigravity, Python/uv/pixi/Jupyter, btop, cava, … — full list in [`modules/shared/apps.nix`](modules/shared/apps.nix) |
| **Battery care** | stops charging at 90 %, resumes below 85 % ([which laptops](#battery-charge-limit)); pop-ups at 20/10/7 %; clean shutdown at 4 % instead of dying mid-task |
| **Sleep** | lid closed on battery: deep sleep, then hibernate when the battery runs low (0 W); on AC: sleep; with an external monitor: keep running |
| **Speed** | CachyOS BORE kernel, zram swap (zstd) tuned with sysctl, zswap off, Btrfs `noatime` + compression, power profile/EPP that follows the charger (cool and quiet at idle, full boost on demand), GPU video decoding, Firefox disk-cache in RAM, Wi-Fi power-save off, 1 s boot menu |
| **Upkeep** | [nixcare](https://github.com/mteyra/nixcare): daily health and update checks, weekly store cleanup and deduplication while plugged in (keeps 5 generations / 14 days) |

Only on the X1 (in `modules/personal/`, never on the other laptop): my Fitbit
sync, university VPN/SSH, screen-time widget, Copilot/T3 Code agent setup,
AI lid guard, and the X1 Yoga touchscreen/hinge fixes.

## Install on a new laptop

About an hour, most of it downloading. You need: an x86-64 laptop with UEFI
(any laptop from the last ~10 years), a USB stick (4 GB+), internet, and
40 GB+ of free disk.

### 1. Install NixOS

1. Download the **graphical ISO** from <https://nixos.org/download> (NixOS → *Graphical ISO image*) and write it to the USB stick (e.g. with [balenaEtcher](https://etcher.balena.io/) or Ventoy).
2. Boot from the stick (usually F12, F2 or Esc at power-on) and run the installer:
   - **Desktop:** choose **No desktop**. This repository brings its own.
   - **User:** pick your login name and password. **Remember the login name**, you type it again in step 3.
   - **Partitions:** *Erase disk* is easiest. For the file system pick **btrfs** if offered (ext4 also works). Swap: **No swap** (this setup makes its own).
3. Reboot into your new NixOS and log in on the text screen.

### 2. Get this repository

```sh
nix-shell -p git                     # a shell that has git
sudo mv /etc/nixos /etc/nixos.installer
sudo git clone https://github.com/mteyra/nixos-config /etc/nixos
cd /etc/nixos
```

(Tip: fork the repository on GitHub first and clone your fork, so you can save your own changes.)

### 3. Fill in your details — the easy way

```sh
sudo bash setup-new-laptop.sh
```

It detects your CPU, graphics, RAM, time zone and keyboard, asks you to confirm
them along with your login name, laptop name and git name/email, writes them
into [`hosts/brother/default.nix`](hosts/brother/default.nix), generates your
laptop's `hosts/brother/hardware-configuration.nix`, tells you whether your
battery supports a charge limit, and then offers to build. If you say yes, skip
to step 5.

<details>
<summary>…or by hand</summary>

1. Open `hosts/brother/default.nix` and edit the `my = { … };` block. It is
   the only place you need to touch:

   | Setting | What to put |
   | --- | --- |
   | `username` | the login name from step 1 (same name, so your password keeps working) |
   | `fullName` | your name, or `""` |
   | `hostName` | any name for the laptop, e.g. `alex-laptop` |
   | `timeZone`, `locale`, `keyboardLayout` | e.g. `"Europe/Berlin"`, `"en_US.UTF-8"`, `"de"` / `"us"` |
   | `git.name`, `git.email` | for your commits, or leave `null` |
   | `hardware.cpu` | `"intel"` or `"amd"` (`lscpu \| grep 'Model name'`) |
   | `hardware.gpu` | `"intel"`, `"amd"`, `"nvidia"` or `"none"` (`lspci \| grep -iE 'vga\|3d'`) |
   | `hardware.battery` | charge window, default 85–90 % |
   | `hardware.swapfileGiB` | about your RAM in GiB (`free -g`), for hibernation; `0` = none |
   | `system.stateVersion` | copy it from `/etc/nixos.installer/configuration.nix`, never change it later |

2. Replace the template hardware file with your laptop's own:
   ```sh
   sudo nixos-generate-config --show-hardware-config | sudo tee hosts/brother/hardware-configuration.nix
   ```
3. Make the folder yours (the desktop saves its settings here) and let git see the changes:
   ```sh
   sudo chown -R $USER:users /etc/nixos
   git add -A
   ```
</details>

### 4. Build and switch

```sh
sudo env NIX_CONFIG=$'experimental-features = nix-command flakes\naccept-flake-config = true' \
  nixos-rebuild switch --flake /etc/nixos#brother
```

The first build downloads a few GB (kernel and Noctalia come pre-built from
their caches). From then on, the short form is enough:

```sh
sudo nixos-rebuild switch --flake /etc/nixos#brother
```

### 5. Reboot and log in

```sh
sudo reboot
```

Log in at the `ly` login screen; Hyprland and Noctalia start by themselves.
Press `Super+D` for apps, `Super+Enter` for a terminal. If you created a new
user name in step 3 that the installer didn't know, set its password first:
`sudo passwd <name>`.

On first login, a few things finish in the background: the Firefox add-ons
install when Firefox first opens, VS Code extensions install within a minute,
and the Flatpak app (Sober) installs ~2 minutes after boot.

### 6. Things only you can do

- Sign in: Firefox (Sync), Chrome, WhatsApp (scan the QR code), Vesktop, Zoom, Steam, VS Code, Logseq.
- GitHub: `ssh-keygen -t ed25519` then `gh auth login`.
- AI tools (optional): `claude`, `codex`, `copilot` each ask you to log in on first run.
- Profile picture for the lock screen: save a square image as `~/.face`.
- More wallpapers: put them in `~/Pictures/Wallpapers` and pick one in Noctalia's settings (right-click the bar → Settings → Wallpaper).

## Day to day

| To… | Do |
| --- | --- |
| apply a change to the config | `sudo nixos-rebuild switch --flake /etc/nixos#brother` (or `#X1`) |
| update all apps and the system | `cd /etc/nixos && nix flake update && sudo nixos-rebuild switch --flake .#brother` |
| add an app | add a line to [`modules/shared/apps.nix`](modules/shared/apps.nix) (find names at <https://search.nixos.org>), then switch |
| undo a bad update | reboot and pick an older entry in the boot menu (hold Space), or `sudo nixos-rebuild switch --rollback` |
| change a keybind | edit [`home/hypr/hyprland.lua`](home/hypr/hyprland.lua); Hyprland reloads on save |
| keep a settings change | Noctalia/Hyprland/kitty/… settings are files in `home/`, linked into `~/.config`: change them in the app, then `git commit` |

## Battery charge limit

`modules/shared/battery.nix` writes the standard Linux files
`/sys/class/power_supply/BAT*/charge_control_{start,end}_threshold`. Check
yours with `ls /sys/class/power_supply/BAT*/charge_control_*` and
`systemctl status battery-charge-threshold`.

| Laptop | Status |
| --- | --- |
| Lenovo ThinkPad, Dell, Huawei, LG, Framework, System76, MSI, Samsung (newer) | works as is (85–90 %) |
| ASUS | works, stop value only (it ignores `chargeStart`) |
| Lenovo IdeaPad / Yoga (non-ThinkPad) / Legion | uses "conservation mode" (fixed ~60–80 %). Add to your `hosts/brother/default.nix`: `systemd.tmpfiles.rules = [ "w /sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/conservation_mode - - - - 1" ];` (check the folder name with `ls /sys/bus/platform/drivers/ideapad_acpi/`) |
| HP, Acer, Microsoft Surface, Apple | no Linux control; many HP/Acer have a battery-care option in the BIOS/UEFI setup instead |

Everything else (warnings, clean shutdown, sleep) works on every laptop.
To charge to 100 % once (e.g. before a trip):
`echo 100 | sudo tee /sys/class/power_supply/BAT*/charge_control_end_threshold`;
it goes back to 90 % at the next boot.

## Layout

```
nixos-config/
├── flake.nix                 inputs; nixosConfigurations.X1 and .brother (mkHost)
├── setup-new-laptop.sh       fills in hosts/brother for a new laptop (above)
├── KEYBINDS.md               every keybind
├── MANUAL-SETUP.md           what a rebuild doesn't bring back
├── hosts/
│   ├── X1/                   my ThinkPad: my.* values, personal imports, hardware
│   └── brother/              template for a second laptop: my.* values, hardware
├── modules/
│   ├── shared/               everything both laptops get
│   │   ├── options.nix       the my.* settings (user, host, keyboard, CPU/GPU, battery, swap)
│   │   ├── core.nix          Nix, boot, kernel, locale, network, audio, user, nixcare
│   │   ├── hardware.nix      Intel/AMD/NVIDIA specifics
│   │   ├── desktop.nix       ly, Hyprland, portals, cursor, fonts
│   │   ├── noctalia.nix      Noctalia shell + noctalia-ipc
│   │   ├── apps.nix          every app
│   │   ├── firefox.nix       Firefox prefs + add-ons
│   │   ├── flatpak.nix       Flatpak apps not in nixpkgs (Sober)
│   │   ├── performance.nix   zram/sysctl, Btrfs, power profiles, Wi-Fi, diag tools
│   │   ├── battery.nix       charge limit, low-battery pop-ups, safe shutdown
│   │   ├── sleep.nix         lid: suspend / hibernate, swapfile
│   │   └── home.nix          home-manager: links ~/.config to home/, seeds wallpaper,
│   │                         default apps, VS Code extensions, git identity
│   └── personal/             X1 only: agent bridge, AI lid guard, Copilot council,
│                             FAU remote, Fitbit sync, laptop widget, X1 Yoga tablet mode
├── home/                     the dotfiles, linked (not copied) into ~/.config
│   ├── hypr/hyprland.lua     Hyprland: keybinds, input, gestures, look, animations
│   ├── noctalia/             Noctalia settings, colours, Frostglass Grove scheme, plugins
│   ├── kitty/ fish/ rofi/ cava/ Thunar/ gtk-3.0/ gtk-4.0/ Code/User/
│   ├── mimeapps.list         default apps (copied once, if missing)
│   ├── wallpapers/           the active wallpaper (Pexels, free licence)
│   └── adopt.sh              add more of ~/.config to the repository
├── t3-station/               T3 Code station (X1 + FAU VM)
└── vm/fau/                   the FAU Ubuntu VM: setup.sh, AGENTS.md, vmcheck
```

## Inputs

| Input | Used for |
| --- | --- |
| `nixpkgs` (unstable) | everything by default |
| `nixpkgs-prev` | a pinned older nixpkgs for Noctalia, Codex and Pixi |
| `noctalia` | the desktop shell (legacy-v4 branch) |
| `nix-cachyos-kernel` | the CachyOS BORE kernel |
| `nixcare` | my [NixOS care tool](https://github.com/mteyra/nixcare): store cleanup and update checks |
| `antigravity-nix` | Google Antigravity |
| `home-manager` | links the dotfiles in `home/` into `~/.config` |
| `blip` | Blip peer-to-peer file transfer |

## The X1

```sh
sudo nixos-rebuild switch --flake /etc/nixos#X1
nix flake update            # update all inputs, then rebuild
```

`hosts/X1/hardware-configuration.nix` belongs to that one laptop.

### Agent bridge

AI agents run in sandboxes where `sudo` can't work. `modules/personal/agent-bridge.nix` exposes three fixed systemd units instead: rebuild-and-switch, rebuild-for-next-boot (never reboots), and a root-only diagnostics snapshot. Logs go to `/var/lib/agent-bridge/`. With `services.nixcare.agentBridge.mode = "auth"`, starting them asks for the password once per session; `"off"` (current) asks every time. `"open"` would make them passwordless, which is effectively root for any process running as my user. To remove the bridge, delete it from `hosts/X1/default.nix` and rebuild.

## License

[MIT](LICENSE). The wallpaper is from [Pexels](https://www.pexels.com/) (Pexels licence).
