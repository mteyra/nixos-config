{ config, inputs, lib, pkgs, ... }:

# Personal settings (dotfiles) tracked in this repository
# =========================================================
# Hyprland, Noctalia, kitty, fish, GTK, rofi, cava, Thunar and VS Code keep
# their settings in ~/.config. Each of them lives in home/ in this repository,
# and home-manager links ~/.config/<name> to it.
#
# The links point at the live files in the checkout (my.repoPath, normally
# /etc/nixos/home), not read-only copies in the Nix store, so editing a config
# file, or a settings screen such as Noctalia's, works as usual; the change
# just shows up in `git status`. Commit and push it like any other change.
#
# A name below is only linked once home/<name> is in git. To add more of your
# current settings, run home/adopt.sh. Whatever was in ~/.config before is kept
# next to it as <name>.hm-backup.
#
# Files apps rewrite by replacing them (mimeapps.list) and things that are
# yours to change (wallpaper) are copied once, on first switch, if missing;
# after that they are never overwritten.

let
  my = config.my;
  repo = my.repoPath;

  linked = [
    "hypr"                       # Hyprland: keybinds, animations, blur, gaps (hyprland.lua)
    "noctalia"                   # Noctalia: bar, dock, launcher, colours, OSD, notifications
    "kitty"                      # terminal
    "fish"                       # shell (+ completions)
    "starship.toml"              # prompt (none yet = starship defaults)
    "gtk-3.0"                    # GTK3 theme, icons, cursor, font + Frostglass Thunar CSS
    "gtk-4.0"                    # GTK4 / libadwaita colours
    "rofi"                       # rofi launcher theme
    "cava"                       # audio visualizer theme
    "Thunar"                     # file manager actions and shortcuts
    "Code/User/settings.json"    # VS Code
    "Code/User/keybindings.json"
  ];

  tracked = builtins.filter (name: builtins.pathExists (../../home + "/${name}")) linked;

  wallpaper = "pexels-itsehsanh-18442653.jpg";

  vscodeExtensions = [
    "anthropic.claude-code"
    "ms-toolsai.jupyter-keymap"
    "ms-vscode.remote-explorer"
    "ms-vscode-remote.remote-ssh"
    "ms-vscode-remote.remote-ssh-edit"
  ];
in
{
  imports = [ inputs.home-manager.nixosModules.home-manager ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "hm-backup";

    users.${my.username} = { config, lib, ... }: { # this lib includes lib.hm
      home.stateVersion = "26.05";

      xdg.configFile = lib.genAttrs tracked (name: {
        source = config.lib.file.mkOutOfStoreSymlink "${repo}/home/${name}";
      }) // {
        # Start the desktop portal with the graphical session instead of
        # refusing to start when it isn't up yet (file pickers, screen sharing).
        "systemd/user/xdg-desktop-portal.service.d/override.conf".text = ''
          [Unit]
          Requisite=
          Wants=graphical-session.target
        '';
      };

      # First switch on a new laptop: default apps, wallpaper and Noctalia's
      # wallpaper choice. Existing files are never touched.
      home.activation.seedPersonalDefaults = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        seed() { # seed <source> <target>
          if [ ! -e "$2" ] && [ ! -L "$2" ]; then
            run mkdir -p "$(dirname "$2")"
            run install -m 644 "$1" "$2"
          fi
        }
        seed ${../../home/mimeapps.list} "$HOME/.config/mimeapps.list"
        seed ${../../home/wallpapers + "/${wallpaper}"} "$HOME/Pictures/Wallpapers/${wallpaper}"
        if [ ! -e "$HOME/.cache/noctalia/wallpapers.json" ]; then
          run mkdir -p "$HOME/.cache/noctalia"
          if [ -z "''${DRY_RUN:-}" ]; then
            printf '{\n  "defaultWallpaper": "%s",\n  "usedRandomWallpapers": {},\n  "wallpapers": {}\n}\n' \
              "$HOME/Pictures/Wallpapers/${wallpaper}" > "$HOME/.cache/noctalia/wallpapers.json"
          fi
        fi
      '';

      # VS Code extensions: installs any that are missing, once per login.
      systemd.user.services.vscode-extensions = {
        Unit.Description = "Install the VS Code extensions listed in modules/shared/home.nix";
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure"; # offline: try again later
          RestartSec = "10min";
          ExecStart = toString (pkgs.writeShellScript "vscode-extensions" ''
            have=$(${pkgs.vscode}/bin/code --list-extensions 2>/dev/null | tr 'A-Z' 'a-z')
            for ext in ${lib.escapeShellArgs vscodeExtensions}; do
              lower=$(echo "$ext" | tr 'A-Z' 'a-z')
              if ! printf '%s\n' "$have" | grep -qx "$lower"; then
                ${pkgs.vscode}/bin/code --install-extension "$ext" || exit 1
              fi
            done
          '');
        };
        Install.WantedBy = [ "default.target" ];
      };

      programs.git = lib.mkIf (my.git.name != null || my.git.email != null) {
        enable = true;
        settings.user = lib.filterAttrs (_: v: v != null) {
          name = my.git.name;
          email = my.git.email;
        };
      };
    };
  };
}
