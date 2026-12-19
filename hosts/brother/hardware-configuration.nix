# TEMPLATE - replace this whole file with your laptop's own.
#
# On your new laptop, after installing NixOS, run:
#   sudo nixos-generate-config --show-hardware-config > /etc/nixos/hosts/brother/hardware-configuration.nix
# (README.md, step 3). Until then a rebuild prints a warning and this file
# describes made-up disks, so the laptop would not boot with it.
{ lib, modulesPath, ... }:

{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  my.placeholderHardware = true; # delete this line if you hand-edit this file instead

  boot.initrd.availableKernelModules = [ "xhci_pci" "nvme" "usb_storage" "sd_mod" ];
  boot.kernelModules = [ "kvm-intel" ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "btrfs";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/boot";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
