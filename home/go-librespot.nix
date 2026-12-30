# go-librespot: a Spotify Connect device ("sqlch") that sqlch's spotify source
# drives over the local HTTP API. Premium account required.
#
# First run only: the service logs a short code (device_auth login). Read it
# with `journalctl --user -u go-librespot -n 20` or `curl localhost:3678/auth/code`,
# enter it at spotify.com/pair; the credentials are then kept in
# ~/.config/go-librespot/state.json.
#
# The package pin (nixpkgs-unstable, v0.10.5) is overlays/go-librespot.nix.
{ config, lib, pkgs, ports, ... }:
let
  cfg = config.goLibrespot;
  configFile = (pkgs.formats.yaml { }).generate "go-librespot-config.yml" {
    device_name = cfg.deviceName;
    device_type = "computer";
    audio_backend = "pulseaudio"; # PipeWire's pulse socket
    zeroconf_enabled = false;
    metadata.enabled = cfg.metadata; # /context/tracks, the song list
    credentials.type = "device_auth";
    # sqlch (core/handoff.py) expects this address
    server = {
      enabled = true;
      address = "localhost";
      port = cfg.port;
    };
  };
in
{
  # Kid runs their own (home/kid/music.nix): their account, their port.
  options.goLibrespot = {
    port = lib.mkOption { type = lib.types.port; default = ports.go-librespot; };
    deviceName = lib.mkOption { type = lib.types.str; default = "sqlch"; };
    metadata = lib.mkOption { type = lib.types.bool; default = false; };
    description = lib.mkOption { type = lib.types.str; default = "go-librespot Spotify Connect device for sqlch"; };
  };

  config.xdg.configFile."go-librespot/config.yml".source = configFile;

  config.systemd.user.services.go-librespot = {
    Unit = {
      Description = cfg.description;
      After = [ "graphical-session.target" "pipewire-pulse.service" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.go-librespot}/bin/go-librespot --config_dir ${config.xdg.configHome}/go-librespot";
      # it exits 0 when the dealer connect fails (network not up yet at login)
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
