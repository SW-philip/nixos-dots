# Their music: their own go-librespot (a Spotify Connect device signed into Phil's account), played
# from the rail. No Spotify app, so no search: only the playlists in the Spotify folder named
# below, or the built-in ones while it has none. First sign-in: the rail's music popover shows the
# code for spotify.com/pair.
{ config, lib, pkgs, ports, ... }:
let
  url = "http://localhost:${toString config.goLibrespot.port}";
  kidMusic = pkgs.writeShellScript "kid-music" ''
    export PATH=${lib.makeBinPath [ pkgs.bluez pkgs.wireplumber ]}:$PATH
    export KID_MUSIC_HEADPHONES=WH-XB900N KID_MUSIC_VOLUME_CAP=0.6
    export KID_MUSIC_PLAYLISTS=${lib.escapeShellArg (builtins.toJSON playlists)}
    KID_MUSIC_URL=${url} KID_MUSIC_FOLDER=Kid exec ${pkgs.python3}/bin/python3 ${./kid-music.py} "$@"
  '';
  playlists = [
    { label = "Trolls"; uri = "spotify:playlist:6tmlp8i3jyKIvCo5FO1aaQ"; }
    { label = "Kid 🍊"; uri = "spotify:playlist:5sezQcFybsAYfqDE0rDR9l"; }
    { label = "Preschool"; uri = "spotify:playlist:6yXNOgQnar9stQe1CTaw4O"; }
  ];
in
{
  imports = [ ../go-librespot.nix ];

  goLibrespot = {
    metadata = true;
    port = ports.go-librespot-kid;
    deviceName = "Kid's Surface";
    description = "go-librespot Spotify Connect device for Kid's rail";
  };

  pinnacle.feeds.music = {
    exec = "${kidMusic} status";
    interval = 5;
    toggle = "${kidMusic} toggle";
    next = "${kidMusic} next";
    headphones = "${kidMusic} headphones";
    play = "${kidMusic} play";
    playlists = map (p: { inherit (p) label; cmd = "${kidMusic} play ${lib.escapeShellArg p.uri}"; }) playlists;
  };
}
