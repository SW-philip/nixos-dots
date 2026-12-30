{ lib, pkgs, ... }:

# Ardour plus instruments to play from a MIDI keyboard (or Ardour's own Window →
# Virtual Keyboard). Samples: ~/.local/share/sfz for sfizz, soundfonts for a-fluidsynth.
let
  instruments = with pkgs; [ surge-xt dexed sfizz-ui x42-avldrums ];

  # Ardour only looks for plugins in /usr and the home dir. pw-jack makes its
  # JACK backend talk to PipeWire, which is what lets it share the sound card
  # and see every MIDI port, vmpk's included.
  ardour = pkgs.symlinkJoin {
    name = "ardour-with-instruments";
    paths = [ pkgs.ardour ];
    postBuild = ''
      rm $out/bin/ardour9
      cat > $out/bin/ardour9 <<'EOF'
      #!${pkgs.runtimeShell}
      export LV2_PATH="$HOME/.lv2:${lib.makeSearchPath "lib/lv2" instruments}"
      export VST3_PATH="$HOME/.vst3:${lib.makeSearchPath "lib/vst3" instruments}"
      exec ${pkgs.pipewire.jack}/bin/pw-jack ${pkgs.ardour}/bin/ardour9 "$@"
      EOF
      chmod +x $out/bin/ardour9
      ln -s ardour9 $out/bin/ardour
    '';
  };

  voiceSample = pkgs.writeShellApplication {
    name = "voice-sample";
    runtimeInputs = [ pkgs.pipewire pkgs.sox ];
    text = builtins.readFile ../scripts/voice-sample.sh;
  };

  # Yamaha C5, 16 velocity layers, CC-BY 3.0 Alexander Holm
  salamander = pkgs.fetchzip {
    name = "salamander-grand-piano";
    url = "https://freepats.zenvoid.org/Piano/SalamanderGrandPiano/SalamanderGrandPiano-SFZ+FLAC-V3+20200602.tar.gz";
    hash = "sha256-he9LsLg+6oHL68xH8x0e3E1K/L7sUhK87s7jPPw/2Rk=";
  };
in
{
  # surge-xt and dexed also run on their own, without a session open
  home.packages = [ ardour pkgs.surge-xt pkgs.dexed voiceSample ];

  # nixpkgs ships neither with a launcher entry
  xdg.desktopEntries = {
    surge-xt = {
      name = "Surge XT";
      comment = "Hybrid synthesizer";
      exec = ''"Surge XT"'';
      icon = "audio-midi";
      categories = [ "AudioVideo" "Audio" "Midi" ];
    };
    dexed = {
      name = "Dexed";
      comment = "FM synthesizer (DX7)";
      exec = "Dexed";
      icon = "audio-midi";
      categories = [ "AudioVideo" "Audio" "Midi" ];
    };
  };

  xdg.dataFile = {
    "sfz/Salamander Grand Piano".source = salamander;
    "soundfonts/GeneralUser-GS.sf2".source =
      "${pkgs.soundfont-generaluser-gs}/share/soundfonts/GeneralUser-GS.sf2";
  };
}
