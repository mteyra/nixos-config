# Keybinds cheat sheet

`Super` is the Windows key. Source of truth: [`home/hypr/hyprland.lua`](home/hypr/hyprland.lua)
(Hyprland) and [`home/noctalia/settings.json`](home/noctalia/settings.json) (Noctalia).
Change a bind there; Hyprland reloads by itself when the file is saved.

## Apps and the shell

| Keys | Does |
| --- | --- |
| `Super + Enter` | Terminal (kitty) |
| `Super + B` | Browser (Firefox) |
| `Super + E` | Files (Thunar) |
| `Super + D` | App launcher (Noctalia) |
| `Super + C` | Control center (Wi-Fi, Bluetooth, audio, brightness, power profile) |
| `Super + N` | Notification history |
| `Super + M` | Session menu: then `4` reboot, `5` log out, `6` shut down, `7` reboot into firmware/UEFI |
| `Super + Shift + S` | Screenshot: the screen freezes, drag a box, then annotate/save/copy in swappy |

## Windows

| Keys | Does |
| --- | --- |
| `Super + Q` | Close window. Press again within 2 s if it refuses, and it is force-killed |
| `Super + Shift + Q` | Force-kill window now |
| `Super + F` | Fullscreen |
| `Super + V` or `Super + Space` | Toggle floating |
| `Super + Shift + Space` | Float, resize to 75 % and center |
| `Super + P` | Pseudo-tile |
| `Super + G` | Group windows into tabs (toggle) |
| `Super + Tab` | Next window in the group |
| `Super + left mouse drag` | Move window |
| `Super + right mouse drag` | Resize window |
| `Super + Shift + M` | Exit Hyprland (log out immediately) |

## Workspaces

| Keys | Does |
| --- | --- |
| `Super + 1` … `Super + 9` | Go to workspace 1–9 |
| `Super + Shift + 1` … `9` | Move window to workspace 1–9 |
| `Super + →` / `Super + ←` | Next / previous workspace |
| 3-finger swipe left/right (touchpad) | Switch workspace |
| Swipe on the touchscreen | Switch workspace |

## Laptop keys (also work on the lock screen)

| Keys | Does |
| --- | --- |
| Volume up / down / mute | ±5 % / mute (`wpctl`) |
| Brightness up / down | ±5 % (`brightnessctl`) |
| Play-pause / next / previous | Media control (`playerctl`) |

Volume and brightness changes show Noctalia's on-screen display (top right).

## Inside Noctalia panels (launcher, menus)

| Keys | Does |
| --- | --- |
| `↑ ↓ ← →` | Move |
| `Enter` | Open / confirm |
| `Del` | Remove (e.g. a history entry) |
| `Esc` | Close |

## Mouse on the bar (bottom, floating)

| Click | Does |
| --- | --- |
| Right-click | Control center |
| Middle-click | Noctalia settings |

## Only on the X1

| Keys | Does |
| --- | --- |
| `Super + I` / `Super + Shift + I` | IrisGuard panel / toggle (private app, `home/hypr/irisguard.lua`) |
| Fold the screen past 180° | Keyboard, touchpad and TrackPoint turn off (tent/tablet mode) |
