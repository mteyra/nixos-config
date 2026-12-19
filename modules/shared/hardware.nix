{ config, lib, pkgs, ... }:

# CPU and GPU specifics, chosen by my.hardware.cpu / my.hardware.gpu.
# On the X1 (i7-8650U, UHD 620) this is: thermald + Intel iHD video decoding.

let
  hw = config.my.hardware;
in
lib.mkMerge [
  # --- CPU -------------------------------------------------------------------
  (lib.mkIf (hw.cpu == "intel") {
    services.thermald.enable = true; # Intel thermal daemon; keeps fans and clocks sane
  })

  (lib.mkIf (hw.cpu == "amd") {
    boot.kernelParams = [ "amd_pstate=active" ]; # lets the power-profile service set EPP
    hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
  })

  # --- GPU: hardware video decoding (VA-API) ---------------------------------
  # Before (X1): no iHD/i965 driver in /run/opengl-driver -> all video was
  # decoded on the CPU. UHD 620 decodes H.264, HEVC (8/10-bit), VP8, VP9. NOT AV1.
  (lib.mkIf (hw.gpu == "intel") {
    hardware.graphics.extraPackages = with pkgs; [ intel-media-driver ];
    hardware.graphics.extraPackages32 = with pkgs.pkgsi686Linux; [ intel-media-driver ];
    environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";
  })

  (lib.mkIf (hw.gpu == "amd") {
    # Mesa ships radeonsi VA-API by default; just make sure it is picked.
    environment.sessionVariables.LIBVA_DRIVER_NAME = "radeonsi";
  })

  (lib.mkIf (hw.gpu == "nvidia") {
    # Proprietary driver with the open kernel module (Turing / GTX 16xx and
    # newer). For a laptop with Intel/AMD + NVIDIA, also set up PRIME offload:
    # https://wiki.nixos.org/wiki/NVIDIA#Hybrid_graphics_with_PRIME
    services.xserver.videoDrivers = [ "nvidia" ];
    hardware.nvidia = {
      open = lib.mkDefault true;
      modesetting.enable = true;
      powerManagement.enable = true;
    };
    hardware.graphics.extraPackages = with pkgs; [ nvidia-vaapi-driver ];
    environment.sessionVariables = {
      LIBVA_DRIVER_NAME = "nvidia";
      NVD_BACKEND = "direct";
    };
  })
]
