# Couch session on its own VT (Ctrl+Alt+F3): retro's start screen with Pegasus and
# Jellyfin running locally, and a Desktop tile that switches back to tty1. Starts
# the first time you switch there and then stays up; `systemctl stop autovt@tty3`
# ends it. No login: whoever is at the keyboard gets Pegasus and Jellyfin as you.
{ config, lib, pkgs, allThemes, ... }:
let
  user = config.myConfig.user;
  tty = config.couch.tty;
  mon = import ../lib/monitors.nix { inherit pkgs; };
  retroMenu = import ../lib/retro-menu.nix { inherit pkgs; p = allThemes.slate-lavender.palette; };

  menu = retroMenu.mkMenu {
    apps = [
      { name = "Play"; blurb = "Your games"; command = "${pkgs.pegasus-frontend}/bin/pegasus-fe"; }
      { name = "Watch"; blurb = "Movies, shows and live TV"; command = "${jellyfin}"; }
      { name = "Desktop"; blurb = "Back to your PC"; command = "${toDesktop}"; }
    ];
    env.RETRO_MENU_TTY = tty;
  };

  jellyfin = pkgs.writeShellScript "couch-jellyfin" ''
    exec ${lib.getExe pkgs.jellyfin-desktop} --tv --fullscreen --log-level warn
  '';

  toDesktop = pkgs.writeShellScript "couch-to-desktop" ''
    exec ${pkgs.systemd}/bin/busctl call org.freedesktop.login1 /org/freedesktop/login1/seat/seat0 \
      org.freedesktop.login1.Seat SwitchTo u 1
  '';

  # Super+Q is the keyboard's PS button. xwayland is for the emulators.
  # The TV wins when it's connected; otherwise the left monitor.
  swayConfig = pkgs.writeText "couch-sway.conf" ''
    swaynag_command -
    default_border none
    default_floating_border none
    focus_follows_mouse no
    seat * hide_cursor 1000
    output "${mon.right.id}" disable
    output "${mon.tv.id}" mode 1920x1080@60Hz
    workspace 1 output "${mon.tv.id}" "${mon.left.id}"
    for_window [app_id=".*"] fullscreen enable
    for_window [class=".*"] fullscreen enable
    bindsym Mod4+q kill
    exec ${pkgs.sway}/bin/swaymsg workspace number 1
    exec ${retroMenu.mkLoop menu}
  '';

  # Never import this environment into the user manager: WAYLAND_DISPLAY and friends
  # there belong to the tty1 session's services.
  session = pkgs.writeShellScript "couch-session" ''
    . /etc/profile
    export XDG_CURRENT_DESKTOP=sway
    export QT_QPA_PLATFORM="wayland;xcb"
    export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
    # Atomic modesets time out on this card with two monitors (modules/greetd.nix).
    export WLR_DRM_NO_ATOMIC=1
    exec ${lib.getExe pkgs.sway} --unsupported-gpu --config ${swayConfig}
  '';
in
{
  options.couch.tty = lib.mkOption {
    type = lib.types.str;
    default = "tty3";
    readOnly = true;
    description = "VT the couch session runs on; tty1 is greetd's, tty2 the niri-tty login.";
  };

  config = {
    # logind starts autovt@ttyN on the first switch to an empty VT, so this unit
    # takes the place of the getty there.
    systemd.services."autovt@${tty}" = {
      description = "Couch session on ${tty}";
      after = [ "systemd-user-sessions.service" "systemd-logind.service" ];
      # A rebuild mustn't end the film.
      restartIfChanged = false;
      serviceConfig = {
        ExecStart = session;
        User = user;
        PAMName = "couch";
        TTYPath = "/dev/${tty}";
        TTYReset = true;
        TTYVHangup = true;
        TTYVTDisallocate = true;
        StandardInput = "tty-fail";
        StandardOutput = "journal";
        StandardError = "journal";
        UtmpIdentifier = tty;
        UtmpMode = "user";
      };
      environment.XDG_SESSION_TYPE = "wayland";
    };
    security.pam.services.couch.startSession = true;
  };
}
