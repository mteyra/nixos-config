{ config, pkgs, ... }:

# The desktop: ly login screen -> Hyprland (Lua config in home/hypr) -> Noctalia
# shell (bar, launcher, control center, notifications, OSD, lock screen; config
# in home/noctalia; package and service in noctalia.nix). Cursor, fonts and
# portals live here too.

{
  # Minimal ASCII/TUI login manager
  services.displayManager.ly.enable = true;

  programs.hyprland = {
    enable = true;
    xwayland.enable = true;
  };

  xdg.portal = {
    enable = true;
    extraPortals = [
      pkgs.xdg-desktop-portal-gtk
    ];
  };

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1"; # Electron/Chromium apps run natively on Wayland
    XCURSOR_THEME = "Bibata-Modern-Ice";
    XCURSOR_SIZE = "24";
    HYPRCURSOR_THEME = "Bibata-Modern-Ice";
    HYPRCURSOR_SIZE = "24";
    # Read by home/hypr/hyprland.lua (falls back to "de" when unset).
    HYPR_KB_LAYOUT = config.my.keyboardLayout;
  };

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono # kitty, Noctalia
    spleen
    inter                     # GTK
    fira-sans
    font-awesome
    noto-fonts
    noto-fonts-color-emoji
  ];
}
