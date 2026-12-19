# t3-launcher.nix - the "T3 Code" application: a Chrome app window on the
# local T3 server (X1-local), from which fau-dev is added as a second
# environment (Settings -> Environments -> Add environment, pairing code).
#
# Why not the Electron desktop app: on this Hyprland setup it needs a Secret
# Service keyring for its own credential store and lagged the server version.
# A Chrome app window uses Chrome's normal profile storage (no flags that
# weaken it, sandbox on) and always matches the server it loads from.
#
#   t3-code-app            open the window (one per profile; reuses it)
#   t3-code-app <url>      open a T3 link in it, e.g. the link `t3 pair` prints
{ pkgs, lib, url, src }:

let
  appId = "t3-code";
  # Profile kept outside ~/.config/google-chrome so this window gets its own
  # Chrome process, cookies and storage (T3 sessions and saved environments).
  launcher = pkgs.writeShellScriptBin "t3-code-app" ''
    set -euo pipefail
    data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/${appId}"
    ${pkgs.coreutils}/bin/mkdir -p "$data_dir"
    ${pkgs.coreutils}/bin/chmod 700 "$data_dir"
    target="''${1:-${url}}"
    case "$target" in
      ${url}*) ;;
      *) echo "t3-code-app: only opens ${url} links (got: $target)" >&2; exit 2 ;;
    esac
    exec ${pkgs.google-chrome}/bin/google-chrome-stable \
      --user-data-dir="$data_dir" \
      --app="$target" \
      --class=${appId} \
      --no-first-run \
      --no-default-browser-check
  '';

  # Official T3 Code app icon (pingdotgg/t3code assets/prod), unmodified, under
  # hicolor: Noctalia's launcher (Quickshell) only searches hicolor, and
  # nixpkgs' 1024px t3code.png sits in a size hicolor does not list.
  icons = pkgs.runCommand "${appId}-icons" { } ''
    for s in 32 192 512; do
      case $s in
        32)  f=t3-black-web-favicon-32x32.png ;;
        *)   f=t3-black-web-icon-''${s}x''${s}.png ;;
      esac
      install -Dm444 ${src}/assets/prod/$f "$out/share/icons/hicolor/''${s}x''${s}/apps/${appId}.png"
    done
  '';

  desktopItem = pkgs.makeDesktopItem {
    name = appId;
    desktopName = "T3 Code";
    genericName = "Coding agents";
    comment = "T3 Code: X1-local and fau-dev in one window";
    exec = "t3-code-app";
    icon = appId;
    categories = [ "Development" ];
    keywords = [ "t3" "t3code" "codex" "claude" "antigravity" "agents" "fau-dev" ];
    startupNotify = true;
    # Wayland app id Chrome gives an --app window for this URL and profile.
    startupWMClass = "chrome-127.0.0.1__-Default";
  };
in
pkgs.symlinkJoin {
  name = appId;
  paths = [ launcher icons desktopItem ];
}
