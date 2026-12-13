# Their music: their own go-librespot (a Spotify Connect device signed into their managed
# account), played from the rail. No Spotify app, so no search: only the playlists
# below. First sign-in: the rail's music popover shows the code for spotify.com/pair.
{ pkgs, lib, config, ports, ... }:
let
  url = "http://localhost:${toString config.goLibrespot.port}";
  kidMusic = pkgs.writeShellScript "kid-music" ''
    KID_MUSIC_URL=${url} exec ${pkgs.python3}/bin/python3 ${./kid-music.py} "$@"
  '';
  playlists = [
    # { label = "Dance party"; uri = "spotify:playlist:…"; }
  ];
in
{
  imports = [ ../go-librespot.nix ];

  goLibrespot = {
    port = ports.go-librespot-kid;
    deviceName = "Kid's Surface";
    description = "go-librespot Spotify Connect device for Kid's rail";
  };

  pinnacle.feeds.music = {
    exec = "${kidMusic} status";
    interval = 5;
    toggle = "${kidMusic} toggle";
    next = "${kidMusic} next";
    playlists = map (p: { inherit (p) label; cmd = "${kidMusic} play ${lib.escapeShellArg p.uri}"; }) playlists;
  };
}
