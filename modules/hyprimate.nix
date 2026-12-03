{ config, lib, pkgs, inputs, ... }:

# Hyprimate animation plugin for Hyprland (github:JustinBacher/hyprimate)
# Built directly against `config.programs.hyprland.package` so the plugin ABI
# always matches the installed Hyprland compositor across rebuilds.
let
  host = config.programs.hyprland.package;
  hyprlandElf = "${host}/bin/.Hyprland-wrapped";

  hyprimate = host.stdenv.mkDerivation {
    pname = "hyprimate";
    version = "0.1.0-${inputs.hyprimate.shortRev or "dirty"}";
    src = inputs.hyprimate;
    strictDeps = true;

    nativeBuildInputs = [
      pkgs.cmake
      pkgs.ninja
      pkgs.pkg-config
      pkgs.binutils
      (pkgs.lib.getBin pkgs.glibc)
    ];

    buildInputs = [
      host
      pkgs.libpng
      pkgs.nlohmann_json
      pkgs.libGL
      pkgs.lua5_5
    ] ++ host.buildInputs;

    cmakeBuildType = "RelWithDebInfo";
    # Upstream fe2ca4f only adds ContinuationConsumer.cpp under HYPRIMATE_ENABLE_WASM,
    # even though SceneShader.cpp references it unconditionally.
    postPatch = ''
      substituteInPlace src/window/shader/Style.cmake \
        --replace-fail \
          '    src/shader/GlesInstanceStorage.cpp)' \
          $'    src/shader/GlesInstanceStorage.cpp\n    src/shader/ContinuationConsumer.cpp)' \
        --replace-fail \
          'target_sources(shader-gles PRIVATE src/shader/GlesWasm.cpp src/shader/ContinuationConsumer.cpp)' \
          'target_sources(shader-gles PRIVATE src/shader/GlesWasm.cpp)'
    '';
    cmakeFlags = [
      "-DBUILD_TESTING=OFF"
      "-DHYPRLAND_EXECUTABLE=${hyprlandElf}"
      "-DHYPRIMATE_SPRITE_DIR=${builtins.placeholder "out"}/share/hyprimate/sprites"
    ];
    ninjaFlags = [ "hyprimate" ];

    installPhase = ''
      runHook preInstall
      install -Dm755 hyprimate.so "$out/lib/hyprimate.so"
      mkdir -p "$out/share/hyprimate/sprites"
      install -Dm644 -t "$out/share/hyprimate/sprites" \
        ../src/window/swarm/sprites/{bird,cat,spider}.png
      install -Dm644 -t "$out/share/licenses/hyprimate" \
        ../LICENSE ../NOTICE ../THIRD_PARTY_NOTICES.md ../CREDITS.md
      runHook postInstall
    '';
  };
in
{
  # Expose a stable path for ~/.config/hypr/hyprland.lua (`hl.plugin.load`).
  environment.etc."hyprimate/hyprimate.so".source = "${hyprimate}/lib/hyprimate.so";
}
