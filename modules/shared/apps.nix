{ pkgs, inputs, ... }:

# Every app on the laptop. Add or remove a line, then rebuild.
# Also installed elsewhere:
#   Firefox + add-ons ........ modules/shared/firefox.nix
#   Steam, Blip .............. modules/shared/core.nix
#   Noctalia, noctalia-ipc ... modules/shared/noctalia.nix
#   Flatpaks (Sober) ......... modules/shared/flatpak.nix
#   Diagnostics tools ........ modules/shared/performance.nix

let
  system = pkgs.stdenv.hostPlatform.system;

  # WhatsApp Web in its own Chrome app window (replaces ZapZap)
  whatsapp-web = pkgs.symlinkJoin {
    name = "whatsapp-web";
    paths = with pkgs; [
      (writeShellScriptBin "whatsapp-web" ''
        set -euo pipefail
        data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/whatsapp-web"
        ${coreutils}/bin/mkdir -p "$data_dir"
        exec ${google-chrome}/bin/google-chrome-stable \
          --user-data-dir="$data_dir" \
          --app=https://web.whatsapp.com \
          --class=whatsapp-web \
          --no-first-run \
          --no-default-browser-check \
          "$@"
      '')
      # Noctalia's launcher (Quickshell) looks icons up in hicolor only, and no
      # hicolor icon is called "whatsapp": ship Papirus's WhatsApp logo there
      # under this app's own name.
      (runCommand "whatsapp-web-icon" { } ''
        install -Dm444 ${papirus-icon-theme}/share/icons/Papirus/64x64/apps/whatsapp.svg \
          "$out/share/icons/hicolor/scalable/apps/whatsapp-web.svg"
      '')
      (makeDesktopItem {
        name = "whatsapp-web";
        desktopName = "WhatsApp";
        genericName = "Instant Messenger";
        comment = "WhatsApp Web in an isolated Chrome app window";
        exec = "whatsapp-web %U";
        icon = "whatsapp-web";
        categories = [ "Network" "InstantMessaging" "Chat" ];
        keywords = [ "whatsapp" "chat" "messaging" "zapzap" ];
        startupWMClass = "chrome-web.whatsapp.com__-Default";
      })
    ];
  };

  # Super+Shift+S: freeze the screen (so hover popups stay), select an area,
  # annotate it in swappy.
  freeze-screenshot = with pkgs; writeShellScriptBin "freeze-screenshot" ''
    set -euo pipefail
    ${procps}/bin/pgrep -x wayfreeze >/dev/null && exit 0
    tmp=$(${coreutils}/bin/mktemp /tmp/screenshot-XXXXXX.png)
    trap '${coreutils}/bin/rm -f "$tmp"' EXIT
    ${wayfreeze}/bin/wayfreeze --hide-cursor --after-freeze-cmd \
      "geom=\$(${slurp}/bin/slurp); if [ -n \"\$geom\" ]; then ${grim}/bin/grim -g \"\$geom\" \"$tmp\"; fi; ${procps}/bin/pkill -x wayfreeze || true" || true
    if [ -s "$tmp" ]; then
      ${swappy}/bin/swappy -f "$tmp"
    fi
  '';
in
{
  environment.systemPackages = with pkgs; [
    # Core terminal tools
    vim
    neovim
    vscode
    nano
    wget
    curl
    git
    tree
    unzip
    file-roller
    fastfetch
    btop
    bat
    eza
    fd
    ripgrep
    fzf
    jq
    whatsapp-web
    libreoffice

    # Coding etc.
    (python3.withPackages (ps: with ps; [
      dbus-python
    ]))
    pixi
    uv
    gh
    jupyter

    # AI coding agents
    claude-code
    codex
    github-copilot-cli # `copilot`; was a `nix profile install`, now declarative
    inputs.antigravity-nix.packages.${system}.google-antigravity
    inputs.antigravity-nix.packages.${system}.google-antigravity-cli
    google-chrome

    # Shell / prompt
    fish
    starship

    # Terminal / files
    kitty
    thunar
    thunar-archive-plugin
    tumbler
    logseq
    thunar-volman
    dosfstools
    exfatprogs
    ntfs3g

    # Hyprland tools
    rofi
    wl-clipboard
    grim
    slurp
    wayfreeze
    satty
    swappy
    freeze-screenshot
    hyprcursor
    libinput
    usbutils
    wev

    # Theme tooling
    papirus-icon-theme
    papirus-folders
    numix-icon-theme-circle
    tela-icon-theme
    bibata-cursors
    adw-gtk3
    orchis-theme
    colloid-gtk-theme
    nwg-look
    libsForQt5.qt5ct
    qt6Packages.qt6ct
    glib
    gsettings-desktop-schemas

    # GUI utilities
    gedit
    pavucontrol
    brightnessctl
    playerctl
    networkmanagerapplet
    wdisplays
    libnotify

    # Fun / monitoring
    cava
    cmatrix

    # Media / creator
    vlc
    ffmpeg-full
    obs-studio
    kdePackages.kdenlive

    # Social / gaming
    vesktop
    protonplus
    zoom-us
  ];
}
