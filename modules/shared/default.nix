# Everything shared by every laptop that uses this repository: the desktop,
# apps, keybinds, look and feel, battery care and performance tuning.
# Machine-specific values come from the `my.*` options (options.nix), which
# each host sets in hosts/<name>/default.nix.
{
  imports = [
    ./options.nix
    ./core.nix         # Nix, boot, kernel, locale, network, audio, user, nixcare
    ./hardware.nix     # CPU/GPU specifics (thermald, video decoding)
    ./desktop.nix      # ly -> Hyprland -> Noctalia, cursor, fonts, portals
    ./noctalia.nix     # Noctalia shell package + user service
    ./apps.nix         # every app
    ./firefox.nix      # Firefox prefs + add-ons
    ./flatpak.nix      # Flatpak apps not in nixpkgs
    ./performance.nix  # zram, sysctl, Btrfs, power profiles, Wi-Fi
    ./battery.nix      # charge limit, low-battery pop-ups, safe shutdown
    ./sleep.nix        # lid close: suspend / hibernate
    ./home.nix         # dotfiles from home/ via home-manager
  ];
}
