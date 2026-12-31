{ pkgs, ... }:
let
  # "Display sleep" is wlr-randr disabling the output: the TV drops to no
  # signal, the kiosk keeps running.
  idleBlank = pkgs.writeShellApplication {
    name = "idle-blank";
    runtimeInputs = [ pkgs.systemd pkgs.wlr-randr pkgs.util-linux pkgs.iproute2 ];
    text = ''exec ${pkgs.python3}/bin/python3 ${../../scripts/idle-blank.py} "$@"'';
  };
in
{
  # Suspended with an app open, retro resumes mid-song. Not a system-sleep hook:
  # systemd freezes user.slice, and the menu in it, before those run.
  systemd.services.retro-home-before-sleep = {
    description = "Close the running TV app before suspend";
    wantedBy = [ "sleep.target" ];
    before = [ "sleep.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${idleBlank}/bin/idle-blank home";
      TimeoutStartSec = 20;
    };
  };

  systemd.services.idle-blank = {
    description = "Blank the display after 11 minutes without input or a Moonlight stream, suspend 20 minutes after that; close the running app when HDMI disconnects";
    wantedBy = [ "multi-user.target" ];
    # The Inspiron's HDMI 1.4 tops out at 4K30, which halves Moonlight's 60 fps. sway's
    # output rule sets 1080p60, but wlr-randr --on picks the TV's preferred 4K30.
    environment.RETRO_MODE = "1920x1080@60.000000";
    serviceConfig = {
      ExecStart = "${idleBlank}/bin/idle-blank";
      Restart = "on-failure";
      # A stopped service must not leave the TV on no signal.
      ExecStopPost = "-${pkgs.writeShellScript "idle-blank-restore" ''
        uid=$(${pkgs.coreutils}/bin/id -u retro)
        for s in /run/user/$uid/wayland-[0-9]; do
          [ -S "$s" ] || continue
          randr() { ${pkgs.util-linux}/bin/runuser -u retro -- env XDG_RUNTIME_DIR=/run/user/$uid WAYLAND_DISPLAY="''${s##*/}" ${pkgs.wlr-randr}/bin/wlr-randr "$@"; }
          for o in $(randr | ${pkgs.gawk}/bin/awk '/^[A-Za-z]/{print $1}'); do
            randr --output "$o" --on --mode 1920x1080@60.000000
          done
        done
      ''}";
    };
  };
}
