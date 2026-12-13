{ pkgs, ... }:
let
  # cage has no output power management, so "display sleep" is wlr-randr
  # disabling the output: the TV drops to no signal, cage keeps running.
  idleBlank = pkgs.writeShellApplication {
    name = "idle-blank";
    runtimeInputs = [ pkgs.systemd pkgs.wlr-randr pkgs.util-linux pkgs.iproute2 ];
    text = ''exec ${pkgs.python3}/bin/python3 ${../../scripts/idle-blank.py}'';
  };
in
{
  systemd.services.idle-blank = {
    description = "Blank the display after 11 minutes without input or a Moonlight stream, suspend 20 minutes after that; never while HDMI is disconnected";
    wantedBy = [ "multi-user.target" ];
    # The Inspiron's HDMI 1.4 tops out at 4K30, which halves Moonlight's 60 fps. cage
    # always picks the TV's preferred 4K30, so idle-blank holds the output at 1080p60.
    environment.RETRO_MODE = "1920x1080@60.000000";
    serviceConfig = {
      ExecStart = "${idleBlank}/bin/idle-blank";
      Restart = "on-failure";
      # A stopped service must not leave the TV on no signal.
      ExecStopPost = "-${pkgs.writeShellScript "idle-blank-restore" ''
        uid=$(${pkgs.coreutils}/bin/id -u retro)
        for o in $(${pkgs.util-linux}/bin/runuser -u retro -- env XDG_RUNTIME_DIR=/run/user/$uid WAYLAND_DISPLAY=wayland-0 ${pkgs.wlr-randr}/bin/wlr-randr | ${pkgs.gawk}/bin/awk '/^[A-Za-z]/{print $1}'); do
          ${pkgs.util-linux}/bin/runuser -u retro -- env XDG_RUNTIME_DIR=/run/user/$uid WAYLAND_DISPLAY=wayland-0 ${pkgs.wlr-randr}/bin/wlr-randr --output "$o" --on --mode 1920x1080@60.000000
        done
      ''}";
    };
  };
}
