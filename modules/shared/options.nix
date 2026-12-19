{ lib, ... }:

# The `my.*` settings: everything that differs between two laptops
# ================================================================
# Each host sets these once, at the top of hosts/<name>/default.nix. Every
# shared module (modules/shared/) reads them instead of hard-coding a user name,
# host name or hardware detail, so the same desktop, apps, keybinds and battery
# care work on any laptop.

let
  inherit (lib) mkOption types;
in
{
  options.my = {
    username = mkOption {
      type = types.str;
      example = "alex";
      description = "Linux login name. Must match the user created by the NixOS installer, so its password keeps working.";
    };

    fullName = mkOption {
      type = types.str;
      default = "";
      description = "Display name of the user account.";
    };

    hostName = mkOption {
      type = types.str;
      example = "alex-laptop";
      description = "Network name of this laptop.";
    };

    repoPath = mkOption {
      type = types.str;
      default = "/etc/nixos";
      description = ''
        Where this repository is checked out. Dotfiles in home/ are linked from
        here (not copied), so settings changed in an app show up in `git status`.
      '';
    };

    timeZone = mkOption { type = types.str; default = "Europe/Berlin"; };
    locale = mkOption { type = types.str; default = "en_US.UTF-8"; };
    keyboardLayout = mkOption {
      type = types.str;
      default = "de";
      description = "XKB layout for the console, the login screen and Hyprland (e.g. de, us, gb, fr).";
    };

    git = {
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Name on your git commits. null leaves ~/.gitconfig untouched.";
      };
      email = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Email on your git commits. null leaves ~/.gitconfig untouched.";
      };
    };

    hardware = {
      cpu = mkOption {
        type = types.enum [ "intel" "amd" ];
        default = "intel";
        description = "CPU vendor: Intel gets thermald, AMD gets amd-pstate.";
      };

      gpu = mkOption {
        type = types.enum [ "intel" "amd" "nvidia" "none" ];
        default = "intel";
        description = ''
          Graphics for hardware video decoding. intel = Intel iGPU (iHD VA-API),
          amd = Radeon (Mesa VA-API), nvidia = NVIDIA dGPU (proprietary driver),
          none = no extra driver.
        '';
      };

      battery = {
        chargeStart = mkOption {
          type = types.ints.between 0 100;
          default = 85;
          description = "Resume charging below this percentage (where the laptop supports it).";
        };
        chargeStop = mkOption {
          type = types.ints.between 1 100;
          default = 90;
          description = "Stop charging at this percentage. 100 turns battery care off.";
        };
      };

      swapfileGiB = mkOption {
        type = types.ints.unsigned;
        default = 16;
        description = ''
          Size of /var/lib/swapfile, used only for hibernation (everyday swap is
          zram). Use about your RAM size. 0 = no swapfile, so the lid only
          suspends and never hibernates.
        '';
      };
    };

    placeholderHardware = mkOption {
      type = types.bool;
      default = false;
      internal = true;
      description = "Set by the template hardware-configuration.nix until a real one replaces it.";
    };
  };
}
