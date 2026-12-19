{ ... }:

# A second laptop with exactly the same desktop, apps, keybinds, battery care
# and tuning as the X1 (everything in modules/shared/), without the X1 owner's
# personal services. README.md walks through it step by step.
#
# ┌──────────────────────────────────────────────────────────────────────────┐
# │  Edit the block below (the only place you need to touch), then rebuild:  │
# │    sudo nixos-rebuild switch --flake /etc/nixos#brother                  │
# └──────────────────────────────────────────────────────────────────────────┘

{
  imports = [
    ./hardware-configuration.nix # replace with your own: README.md, step 3
  ];

  my = {
    # Your login name: the SAME one you created in the NixOS installer,
    # so your password keeps working.
    username = "brother";
    fullName = "";               # e.g. "Alex"
    hostName = "brother-laptop"; # any name for this laptop (letters, digits, -)

    # Where you cloned this repository
    repoPath = "/etc/nixos";

    timeZone = "Europe/Berlin";
    locale = "en_US.UTF-8";
    keyboardLayout = "de";       # us, gb, fr, ... (console, login screen and Hyprland)

    # Name and email on your git commits (leave null to set them yourself later)
    git = {
      name = null;               # e.g. "Alex Example"
      email = null;              # e.g. "alex@example.com"
    };

    hardware = {
      cpu = "intel";             # "intel" or "amd"    (check: lscpu | grep 'Model name')
      gpu = "intel";             # "intel", "amd", "nvidia" or "none" (check: lspci | grep -i vga)
      battery = {
        chargeStart = 85;        # resume charging below 85 %
        chargeStop = 90;         # stop at 90 % (battery lasts years longer); 100 = off
      };
      swapfileGiB = 16;          # about your RAM size (free -g), for hibernation; 0 = none
    };
  };

  # The NixOS release you first installed: copy it from the
  # system.stateVersion line of the /etc/nixos/configuration.nix the installer
  # wrote, and never change it afterwards.
  system.stateVersion = "26.05";
}
