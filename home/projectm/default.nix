# projectM with the cream-of-the-crop pack, plus one launcher per phase of
# an EDM set. Each phase is a curated slice of the pack and its own pacing.
#
# CLI flags outrank the UI-written ~/.config/projectM/projectMSDL.properties,
# so a phase's pacing always holds; tweaks made in the UI apply only to the
# plain "projectM" launcher.
#
# hardCutSensitivity is a volume-jump threshold (libprojectM ProjectM.cpp):
# LOWER means more hard cuts. hardCutDuration is the minimum seconds between
# them.
{ pkgs, lib, ... }:

let
  presets = pkgs.fetchFromGitHub {
    owner = "projectM-visualizer"; repo = "presets-cream-of-the-crop";
    rev  = "0180df21f5e0bd39b9060cc5de420ed2f1f9e509";
    hash = "sha256-4ZyrXmiLR8hyzad9qPjOiDaVEEpPDR+nBr2uTrbRxLw=";
  };
  textures = pkgs.fetchFromGitHub {
    owner = "projectM-visualizer"; repo = "presets-milkdrop-texture-pack";
    rev  = "6368812f27bc747b517218fbf89d21d59afce4d9";
    hash = "sha256-wanqBRiJd/I1niuryj5WjQjSmRymZNs8r4TMBsym3BM=";
  };

  phases = {
    chill = {
      label = "Chill";
      dirs  = [ "Hypnotic" "Reaction/Liquid*" "Reaction/Cloudy" "Reaction/Dunes"
                "Reaction/Windy" "Fractal/Nested Spiral" "Fractal/Horizon Mirror"
                "Dancer/Aurora" ];
      flags = { presetDuration = 60; transitionDuration = 10; beatSensitivity = 0.6;
                hardCutsEnabled = 0; };
    };
    build = {
      label = "Build";
      dirs  = [ "Waveform" "Geometric/Tunnel*" "Geometric/Wire*" "Fractal/Core Tunnel"
                "Fractal/Mandelbox" "Particles/Orbit" "Particles/Points Trails" ];
      flags = { presetDuration = 30; transitionDuration = 5; beatSensitivity = 1.0;
                hardCutsEnabled = 0; };
    };
    peak = {
      label = "Peak";
      dirs  = [ "Dancer/Glowsticks*" "Dancer/Lasers" "Dancer/Streamers" "Dancer/Swarm"
                "Dancer/Spinner*" "Dancer/Whirl*" "Dancer/Comet*" "Particles/Swarm"
                "Particles/Spaz" "Particles/Points Fast" "Geometric/Cube Fly"
                "Geometric/Sphere Wild" "Geometric/Stripes Dance" "Supernova/Lasers" ];
      flags = { presetDuration = 20; transitionDuration = 2; beatSensitivity = 1.4;
                hardCutsEnabled = 1; hardCutDuration = 12; hardCutSensitivity = 1.5; };
    };
    drop = {
      label = "Drop";
      dirs  = [ "Supernova" "Sparkle/Explosions" "Sparkle/Mass*" "Drawing/Explosions*"
                "Drawing/Lasers" "Dancer/Lasers" ];
      flags = { presetDuration = 10; transitionDuration = 1; beatSensitivity = 2.0;
                hardCutsEnabled = 1; hardCutDuration = 4; hardCutSensitivity = 0.6; };
    };
  };

  # File symlinks under real dirs: libprojectM's recursive_directory_iterator
  # doesn't descend into symlinked directories. An unmatched glob stays
  # literal, so cp fails the build instead of shipping an empty phase.
  phasePresets = name: phase: pkgs.runCommand "projectm-presets-${name}" { } ''
    mkdir -p $out
    ${lib.concatMapStrings (dir: ''
      for d in ${presets}/${lib.replaceStrings [ " " ] [ "\\ " ] dir}; do
        rel=''${d#${presets}/}
        mkdir -p "$out/$(dirname "$rel")"
        cp -rs "$d" "$out/$rel"
      done
    '') phase.dirs}
  '';

  flagArgs = flags: lib.concatStringsSep " "
    (lib.mapAttrsToList (k: v: "--${k}=${toString v}") flags);

  projectm = pkgs.symlinkJoin {
    name = "projectm";
    paths = [ pkgs.projectm-sdl-cpp ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/projectMSDL \
        --add-flags "--texturePath=${textures}/textures"
      makeWrapper $out/bin/projectMSDL $out/bin/projectm \
        --add-flags "--presetPath=${presets}"
      ${lib.concatStrings (lib.mapAttrsToList (name: phase: ''
        makeWrapper $out/bin/projectMSDL $out/bin/projectm-${name} \
          --add-flags "--presetPath=${phasePresets name phase} ${flagArgs phase.flags}"
      '') phases)}
    '';
  };

  entry = name: exec: {
    inherit name exec;
    genericName = "Music Visualizer";
    categories = [ "AudioVideo" "Audio" ];
  };
in
{
  home.packages = [ projectm ];

  # upstream's .desktop is disabled in nixpkgs (missing from its source)
  xdg.desktopEntries = {
    projectm = entry "projectM" "projectm";
  } // lib.mapAttrs' (name: phase:
    lib.nameValuePair "projectm-${name}" (entry "projectM — ${phase.label}" "projectm-${name}")
  ) phases;
}
