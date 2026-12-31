# Their games, learning apps and book reader, each run with no network: they come with add-on
# shops, online races, Wikipedia and "get new words" downloads, and one wall is surer than a
# setting in every app.
{ lib, pkgs, ... }:
let
  # Filled by prepko (hosts/surface/kid-books.nix); they can only read it.
  books = "/var/lib/kid-books";

  # Without the plugin that opens a shell.
  koreader = pkgs.koreader.overrideAttrs (o: {
    postInstall = (o.postInstall or "") + ''
      rm -r $out/lib/koreader/plugins/terminal.koplugin
    '';
  });

  # nixpkgs leaves out two modules its window needs, so it quits on launch.
  khangman = pkgs.kdePackages.khangman.overrideAttrs (o: {
    buildInputs = o.buildInputs ++ (with pkgs.kdePackages; [ qtmultimedia kirigami-addons ]);
  });

  # Each app's first settings, written once; after that the file is the app's own.
  koreaderSettings = pkgs.writeText "settings.reader.lua" ''
    return {
        ["home_dir"] = "${books}",
        ["lastdir"] = "${books}",
        ["lock_home_folder"] = true,
        ["document_metadata_folder"] = "dir",
        ["quickstart_shown_version"] = 999999999999,
    }
  '';
  # nixpkgs points its own search for a sound bank at a file name that isn't there.
  pianoSettings = pkgs.writeText "piano-booster.ini" ''
    [FluidSynth]
    SoundFont=~/.local/share/soundfonts/piano.sf2

    [Midi]
    Output=Internal Sound (FluidSynth)
  '';

  apps = {
    "org.kde.ktuberling" = { name = "Potato Guy"; exe = "ktuberling"; icon = "ktuberling"; pkg = pkgs.kdePackages.ktuberling; };
    "org.kde.blinken" = { name = "Blinken"; exe = "blinken"; icon = "blinken"; pkg = pkgs.kdePackages.blinken; };
    "org.kde.khangman" = { name = "Hangman"; exe = "khangman"; icon = "khangman"; pkg = khangman; };
    "org.kde.kanagram" = { name = "Anagrams"; exe = "kanagram"; icon = "kanagram"; pkg = pkgs.kdePackages.kanagram; };
    "supertux2" = { name = "SuperTux"; exe = "supertux2"; icon = "supertux2"; pkg = pkgs.superTux; };
    "supertuxkart" = { name = "SuperTuxKart"; exe = "supertuxkart"; icon = "supertuxkart"; pkg = pkgs.superTuxKart; };
    "pianobooster" = { name = "Piano Booster"; exe = "pianobooster"; icon = "pianobooster"; pkg = pkgs.pianobooster;
      settings = { path = "PianoBooster/Piano Booster.ini"; file = pianoSettings; }; };
    "rocks.koreader.KOReader" = { name = "Books"; exe = "koreader"; icon = "rocks.koreader.KOReader"; pkg = koreader;
      settings = { path = "koreader/settings.reader.lua"; file = koreaderSettings; }; };
  };
  # udev's hotplug events don't cross into a separate network namespace; without udev SDL
  # watches /dev/input itself, so a pad switched on mid-game is still seen.
  offline = a: pkgs.writeShellScript "offline-${a.exe}" ''
    export SDL_JOYSTICK_DISABLE_UDEV=1
    ${lib.optionalString (a ? settings) ''
      conf="''${XDG_CONFIG_HOME:-$HOME/.config}/${a.settings.path}"
      if [ ! -e "$conf" ]; then
        mkdir -p "$(dirname "$conf")"
        sed "s|~/|$HOME/|" ${a.settings.file} > "$conf"
      fi
    ''}
    exec ${pkgs.bubblewrap}/bin/bwrap --dev-bind / / --unshare-net --die-with-parent \
      -- ${lib.getExe' a.pkg a.exe} "$@"
  '';
in
{
  home.packages = map (a: a.pkg) (lib.attrValues apps)
    ++ [ pkgs.kdePackages.kdeedu-data ]; # the word lists for Hangman and Anagrams

  xdg.configFile."koreader/patches/2-kid.lua".source = ./koreader.lua;

  # Same ids as the packages' own entries, which these hide.
  xdg.dataFile = {
    "soundfonts/piano.sf2".source = "${pkgs.soundfont-generaluser-gs}/share/soundfonts/GeneralUser-GS.sf2";
  } // lib.mapAttrs' (id: a: lib.nameValuePair "applications/${id}.desktop" {
    text = ''
      [Desktop Entry]
      Type=Application
      Name=${a.name}
      Exec=${offline a}
      Icon=${a.icon}
    '';
  }) apps;
  pinnacle.apps = lib.attrNames apps;
}
