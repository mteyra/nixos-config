# t3code.nix - T3 Code CLI and server, pinned to the release fau-dev runs.
#
# nixpkgs (all branches, Dec 2026) still ships t3code 0.1.8. This file reuses
# nixpkgs' own t3code expression (pkgs/by-name/t3/t3code) and only bumps the
# version and its fixed-output hashes (source, pnpm deps, resource-monitor
# crates), the same change a nixpkgs version bump would make. 0.1.16 also needs
# pnpm 12.26, pinned below the same way. Drop this file once nixpkgs catches up.
#
# Only the `t3` CLI/server is exposed. The Electron desktop wrapper
# (`t3code-desktop`) and its "T3 Code (Beta)" desktop entry are removed: the
# T3 Code window is a Chrome app window (see t3-launcher.nix), so Electron no
# longer ends up in the system closure.
#
# Updates come from Nix, never from `t3 update`: the package lives in the
# read-only Nix store. To bump: change `version`, set the T3 hashes (and pnpm's,
# if upstream's packageManager moved) to lib.fakeHash, run
#   nix build .#nixosConfigurations.X1.config.station.t3codePackage
# and copy each "got:" hash back in, one build at a time.
# `codex` goes first on the PATH of T3's own wrapper (T3 0.1.16 needs
# >= 0.159.0). T3 still prefers your login shell's PATH, so t3-station.nix also
# sets it as Codex's binary path. Your shell's `codex` is not changed.
{ pkgs, lib, codex ? pkgs.codex }:

let
  version = "0.1.16";

  # T3 0.1.16's lockfile needs pnpm >= 12.26 (package.json pins pnpm@12.26.0);
  # nixpkgs has 12.9.0. Same nixpkgs builder, newer tag. nixpkgs' webpki
  # Cargo.lock patch is already upstream in 12.26.0, so it is dropped.
  # pnpm 12.26 also links libzstd (zstd-sys via pkg-config).
  pnpm = (pkgs.pnpm_12.override {
    version = "12.26.0";
    srcHash = "sha256-2tfLwn9otsByuIEozksOVV9f7jcPhIkVveMd6CfkQdc=";
    cargoHash = "sha256-VIwECY9es+86zTHN6nI+E8AakBn+1aB1+U0jbcV2H88=";
    cargoPatches = [ ];
  }).overrideAttrs (old: {
    buildInputs = old.buildInputs ++ [ pkgs.zstd ];
  });

  unwrapped = (pkgs.t3code.unwrapped.override { pnpm_12 = pnpm; }).overrideAttrs (finalAttrs: old: {
    inherit version;

    src = pkgs.fetchFromGitHub {
      owner = "pingdotgg";
      repo = "t3code";
      tag = "v${finalAttrs.version}";
      hash = "sha256-g7iwYrCBnxcIZ/oOC7JmHyY3Z32dVq6R5j0+1MJtw8M=";
    };

    pnpmDeps = pkgs.fetchPnpmDeps {
      inherit (finalAttrs) pname version src pnpmWorkspaces;
      inherit pnpm;
      fetcherVersion = 5;
      hash = "sha256-knQiHSpNtu9qI3Ac52SGrejLsU7AXlQuZpyKH/a18Yg=";
    };

    # nixpkgs' postPatch also rewrites the web dev host default to 127.0.0.1;
    # 0.1.16 already defaults to it upstream, so only the SPDX step remains.
    postPatch = ''
      mkdir -p .generated/third-party-licenses/spdx/v3.28.0
      cp ${pkgs.spdx-license-list-data.json}/json/details/*.json \
        .generated/third-party-licenses/spdx/v3.28.0
    '';

    # CLI/server only: drop the Electron launcher and its desktop entry.
    postFixup = (old.postFixup or "") + ''
      rm -f "$out/bin/t3code-desktop"
      rm -rf "$out/share/applications"
    '';
  });

  resourceMonitor = pkgs.t3code.resourceMonitor.overrideAttrs {
    inherit (unwrapped) version src;
    cargoHash = "sha256-QartZALjE2BxgfKcV3CJjtG6oSNE/Vcbz2ESx1UrRbk=";
  };

  t3code = pkgs.t3code.override {
    t3code-unwrapped = unwrapped;
    t3code-resource-monitor = resourceMonitor;
    inherit codex;
  };
in
t3code.overrideAttrs (old: {
  meta = old.meta // { mainProgram = "t3"; };
})
