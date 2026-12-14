{ config, lib, pkgs, allThemes, ... }:
let
  p = allThemes.slate-lavender.palette;
  tileSystems = builtins.filter (s: s.tile or false)
    (import ../lib/retro-systems.nix { inherit pkgs; });
  # gameOS ships no combined GameCube/Wii logo, so that tile shows both.
  logosOf = s: if s.dir == "gamecube-wii" then [ "gc" "wii" ] else [ s.shortname ];
  # ImageMagick can't pick a variable font's weight axis (it draws the Thin
  # default), so pin Bold (700, as waybar sets) into a static instance.
  font = pkgs.runCommand "JosefinSans-Bold.ttf" { nativeBuildInputs = [ pkgs.python3Packages.fonttools ]; } ''
    fonttools varLib.instancer \
      ${pkgs.callPackage ../pkgs/josefin-sans.nix { }}/share/fonts/truetype/JosefinSans-Variable.ttf \
      wght=700 -o $out
  '';

  # White-on-transparent wordmark for the Desktop tile, trimmed to its ink.
  desktopLogo = pkgs.runCommand "surfwax-logo.png" { nativeBuildInputs = [ pkgs.resvg pkgs.imagemagick ]; } ''
    resvg --height 600 ${../assets/surfwax.svg} raw.png
    magick raw.png -trim +repage $out
  '';

  # Pegasus has no collection CLI option, so each console gets a private
  # config dir whose game_dirs.txt lists only that console's rom dir. Its
  # metadata.pegasus.txt (collection header + launch command) lives in that dir.
  retroPegasus = pkgs.writeShellApplication {
    name = "retro-pegasus";
    runtimeInputs = [ pkgs.coreutils pkgs.pegasus-frontend ];
    text = builtins.readFile ../scripts/retro-pegasus.sh;
  };
  # Sunshine serves these as 16:9 art; Moonlight only draws its own name
  # overlay when art is missing, so every card carries its label.
  retroTileArt = pkgs.writeShellApplication {
    name = "retro-tile-art";
    runtimeInputs = [ pkgs.imagemagick pkgs.coreutils pkgs.findutils ];
    text = ''
      export TILE_FADE=${lib.escapeShellArg p.FADE}
      export TILE_LIGHT=${lib.escapeShellArg p.LIGHT}
      export TILE_NIGHT=${lib.escapeShellArg p.NIGHT}
      export TILE_FONT=${font}
      export TILE_DESKTOP_LOGO=${desktopLogo}
      export TILE_SYSTEMS=${lib.escapeShellArg (lib.concatMapStringsSep "\n"
        (s: "${s.dir}\t${s.collection}\t${toString (logosOf s)}") tileSystems)}
    '' + builtins.readFile ../scripts/retro-tile-art.sh;
  };
in
{
  # modules/sunshine.nix reads this to build its per-console tile commands.
  options.retroTiles.launcher = lib.mkOption {
    type = lib.types.package;
    internal = true;
    default = retroPegasus;
    description = "The retro-pegasus per-console launcher.";
  };

  config.environment.systemPackages = [ config.retroTiles.launcher retroTileArt ];

  # NixOS-level user units: this module is desktop-only system config, and
  # sunshine's own service is system-declared too.
  config.systemd.user.services.retro-tile-art = {
    description = "Regenerate retro tile art for Sunshine";
    after = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    unitConfig = {
      ConditionEnvironment = [ "|XDG_CURRENT_DESKTOP=niri" "|XDG_CURRENT_DESKTOP=pinnacle" ];
      StartLimitIntervalSec = 60;
      StartLimitBurst = 30;
    };
    serviceConfig = {
      Type = "oneshot";
      # Lets /srv/roms mounts settle at login; also coalesces wallpaper-write bursts.
      ExecStartPre = "${pkgs.coreutils}/bin/sleep 20";
      ExecStart = "${retroTileArt}/bin/retro-tile-art";
    };
  };

  # Default deps put a path unit Before=paths.target, which with After=graphical-session.target
  # is an ordering cycle; the After= is still needed so the desktop condition sees the env.
  config.systemd.user.paths.retro-tile-art = {
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    unitConfig = {
      ConditionEnvironment = [ "|XDG_CURRENT_DESKTOP=niri" "|XDG_CURRENT_DESKTOP=pinnacle" ];
      DefaultDependencies = false;
    };
    pathConfig = {
      PathChanged = "%h/.local/state/wallpaper";
      TriggerLimitIntervalSec = 0;
    };
  };
}
