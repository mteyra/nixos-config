{
  description = "haunted's NixOS laptop: Hyprland + Noctalia, shareable with any laptop";

  nixConfig = {
    extra-substituters = [
      "https://cache.nixos.org"
      "https://noctalia.cachix.org"
      "https://cache.lantian.pub/lantian"
    ];
    extra-trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
      "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-prev.url = "github:NixOS/nixpkgs/567a49d1913ce81ac6e9582e3553dd90a955875f";

    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia = {
      url = "github:noctalia-dev/noctalia/legacy-v4";
      inputs.nixpkgs.follows = "nixpkgs-prev";
    };

    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";

    nixcare = {
      url = "github:mteyra/nixcare";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    blip = {
      url = "github:blip-net/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs@{ nixpkgs, nix-cachyos-kernel, nixcare, blip, ... }:
    let
      # One laptop = its host folder (hardware + `my.*` values) + everything shared.
      mkHost = hostModule: nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          hostModule
          ./modules/shared
          nixcare.nixosModules.default
          blip.nixosModules.default
          {
            nixpkgs.overlays = [
              nix-cachyos-kernel.overlays.pinned
              (final: prev: {
                codex = inputs.nixpkgs-prev.legacyPackages.${prev.stdenv.hostPlatform.system}.codex;
                pixi = inputs.nixpkgs-prev.legacyPackages.${prev.stdenv.hostPlatform.system}.pixi;
              })
            ];
          }
        ];
      };
    in
    {
      nixosConfigurations = {
        X1 = mkHost ./hosts/X1;           # haunted's ThinkPad X1 Yoga
        brother = mkHost ./hosts/brother; # template for a second laptop (README.md)
      };
    };
}
