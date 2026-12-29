# Pegasus collection for the Windows games in /srv/roms/pc, run in the sandbox
# (pkgs/wine-box) on the default ~/.wine prefix. Not a
# retro-systems.nix entry: every game dir holds several .exe files (steam-emu
# loaders, crash handlers, _Redist installers), so an `extensions` scan would
# list junk. Each game names its real entry point here instead, which means a
# rebuild per added game. `scrape -r pc` searches by these filenames, so each
# entry exe is renamed after its game (a Unity exe's <name>_Data dir and a
# SmartSteamLoader's <name>.cfg get renamed with it). FitGirl repacks only
# show up once installed.
# workdir matters: the SmartSteamLoader/ColdClientLoader launchers resolve
# their .cfg/.ini and the game exe relative to the current directory.
# Header only, like the retro collections: a `game:` block here would own the file
# and make Pegasus reject the entry skyscraper.metadata.pegasus.txt has for it,
# taking the art with it.
{ pkgs }:
let
  games = [
    "BeamNG.drive/BeamNG.drive.exe"
    "Bluey: The Videogame/Bluey.The.Videogame/Biscuits/Bluey The Videogame.exe"
    "Bluey's Happy Snaps/Bluey's Happy Snaps.exe"
    "Bluey's Quest For The Gold Pen/Bluey's Quest For The Gold Pen.exe"
    "Hole/Hook.exe"
    "Hole2/Hook 2.exe"
    "The Grinch 2 Saving Christmas/The Grinch 2 Saving Christmas.exe"
    "The Jackbox Naughty Pack/The Jackbox Naughty Pack.exe"
    "The Jackbox Party Pack 10/The Jackbox Party Pack 10.exe"
    "The Jackbox Party Pack 11/The Jackbox Party Pack 11.exe"
  ];
  # Games that need internet (Jackbox: phones join through its servers). The rest run without.
  online = [ "The Jackbox" ];
  launch = pkgs.writeShellScript "pegasus-pc-launch" ''
    case $1 in
      ${pkgs.lib.concatMapStringsSep "|" (g: "/srv/roms/pc/${pkgs.lib.escapeShellArg g}*") online}) set -- --net "$1" ;;
    esac
    exec ${pkgs.wine-box}/bin/wine --pad "$@"
  '';
in
pkgs.writeText "pegasus-metadata-pc" (''
  collection: PC
  shortname: pc
  files:
'' + pkgs.lib.concatMapStrings (file: "    ${file}\n") games + ''
  launch: ${launch} "{file.path}"
  workdir: {file.dir}
'')
