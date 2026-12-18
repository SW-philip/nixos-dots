{ pkgs, lib, config, ... }:
let
  # Guards the 18-min idle session-quit: media playback (or any other
  # process on the blacklist below) alone doesn't reset hypridle's idle
  # timer (only input activity does), so without this the quit would fire
  # once and kill music/video/a claude session/a rebuild along with the
  # session. Polls while still locked + busy; bails without quitting if the
  # user unlocks first, and quits once nothing on the list is still running.
  # Blacklist patterns are `pgrep -f` regexes, checked across all users'
  # processes (a `nrs`/nixos-rebuild runs as root under sudo) — add a
  # pattern here for anything else that shouldn't be interrupted by a
  # logout while the screen happens to be locked.
  hypridleQuitBlacklist = [
    "nixos-rebuild"    # nrs / nh os switch / manual nixos-rebuild
    "/bin/nh os"        # nh itself, before it shells out to nixos-rebuild
    "claude"           # claude code CLI session (also matches its own child shells)
  ];
  hypridleQuitGuard = pkgs.writeShellScript "hypridle-quit-guard" ''
    export PATH="${lib.makeBinPath [ pkgs.playerctl pkgs.procps ]}:$PATH"

    is_busy() {
      playerctl -a status 2>/dev/null | grep -q Playing && return 0
      ${lib.concatMapStringsSep "\n      " (pat: ''pgrep -f ${lib.escapeShellArg pat} >/dev/null 2>&1 && return 0'') hypridleQuitBlacklist}
      return 1
    }

    while pidof hyprlock gtklock >/dev/null 2>&1 && is_busy; do
      sleep 60
    done
    # Same path as lix-logout: clients exit before niri, instead of all of them
    # (and hyprlock) dying on a lost display and dumping core.
    pidof hyprlock gtklock >/dev/null 2>&1 && ${pkgs.systemd}/bin/systemctl --user --no-block stop graphical-session.target
  '';

  # Desktop's DP monitors have no /sys/class/backlight node, so brightnessctl
  # can't dim them; DDC/CI (VCP 0x10) can. Bus numbers shift between boots,
  # and NVIDIA exposes no sysfs ddc node, so resolve them via ddcutil detect.
  ddcDim = pkgs.writeShellScript "ddc-dim" ''
    state="''${XDG_RUNTIME_DIR:-/run/user/$UID}/ddc-brightness"
    mkdir -p "$state"
    for bus in $(${pkgs.ddcutil}/bin/ddcutil detect --brief 2>/dev/null \
        | awk '/I2C bus:/{b=$3; sub(".*i2c-","",b)} /DRM connector:.*-DP-[12]$/{print b}'); do
      case "$1" in
        dim)
          ${pkgs.ddcutil}/bin/ddcutil --bus "$bus" getvcp 10 --brief 2>/dev/null \
            | awk '{print $4}' > "$state/$bus"
          ${pkgs.ddcutil}/bin/ddcutil --bus "$bus" setvcp 10 10 ;;
        restore)
          [ -s "$state/$bus" ] && ${pkgs.ddcutil}/bin/ddcutil --bus "$bus" setvcp 10 "$(cat "$state/$bus")" ;;
      esac
    done
    true
  '';
  # sqlch audio: the screen may lock, but idle must do nothing else.
  # (Video holds its own idle inhibitor, sqlch/core/awake.py, so no listener fires.)
  audioPlaying = ''[ "$(${pkgs.playerctl}/bin/playerctl -p sqlch status 2>/dev/null)" = Playing ]'';

  # The marker keeps a skipped dim from "restoring" a stale saved brightness.
  # desktop-prefs.py finds these two listeners by script name.
  idleDim = pkgs.writeShellScript "idle-dim" ''
    mark="''${XDG_RUNTIME_DIR:-/run/user/$UID}/idle-dimmed"
    case "$1" in
      dim)
        ${audioPlaying} && exit 0
        touch "$mark"
        ${if config.myConfig.hasBacklight then "${pkgs.brightnessctl}/bin/brightnessctl -s s 10%" else "${ddcDim} dim"} ;;
      restore)
        [ -e "$mark" ] || exit 0
        rm -f "$mark"
        ${if config.myConfig.hasBacklight then "${pkgs.brightnessctl}/bin/brightnessctl -r" else "${ddcDim} restore"} ;;
    esac
  '';
  idleScreenOff = pkgs.writeShellScript "idle-screen-off" ''
    ${audioPlaying} && exit 0
    ${wlopm} --off '*'
  '';
  # wlr-output-power-management, which both compositors speak.
  wlopm = "${pkgs.wlopm}/bin/wlopm";
  lockSync = "${config.home.profileDirectory}/bin/lock-sync";
  surface = !config.myConfig.isDesktop;
  # desktop-prefs.py rewrites these, the listener's and the one inside its hold alike
  dimAfter = 240;
  offAfter = 600;
  quitAfter = 1080;
  # Surface: once the desktop's pointer has crossed over on niri-bridge, a step waits until
  # desktop has been idle as long (and, with "locked", has locked). Accounts without lock-sync
  # (guest, kid) run it straight away.
  held = name: secs: cmd:
    if surface
    then "if [ -x ${lockSync} ]; then exec ${lockSync} hold ${name} ${toString secs} -- ${cmd}; else ${cmd}; fi"
    else cmd;
  heldUntilLocked = name: secs: cmd:
    "if [ -x ${lockSync} ]; then exec ${lockSync} hold ${name} ${toString secs} locked -- ${cmd}; else ${cmd}; fi";
  release = name: lib.optionalString surface "${lockSync} cancel ${name} 2>/dev/null; ";
in
{
  programs.hyprlock.enable = true;

  services.hypridle = {
    enable = true;
    settings = {
      general = {
        lock_cmd = "pidof hyprlock gtklock || ${config.myConfig.lockScreenScript}";
        unlock_cmd = "niri msg action do-screen-transition";
        before_sleep_cmd = if config.myConfig.idleLock then "loginctl lock-session" else "";
        after_sleep_cmd = "";
        ignore_dbus_inhibit = false;
      };
      listener = [
        {
          timeout = dimAfter;
          on-timeout = held "dim" dimAfter "${idleDim} dim";
          on-resume = "${release "dim"}${idleDim} restore";
        }
      ] ++ lib.optional config.myConfig.idleLock ({
        timeout = if config.myConfig.isDesktop then 600 else 480;
        # Surface waits while desktop is in use (lock-sync defer-lock); the
        # fallback covers accounts without lock-sync (guest).
        on-timeout = if config.myConfig.isDesktop
          then "pidof hyprlock gtklock || ${config.myConfig.lockScreenScript}"
          else "LOCK_SYNC_LOCK_CMD=${config.myConfig.lockScreenScript} ${lockSync} defer-lock || pidof hyprlock gtklock || ${config.myConfig.lockScreenScript}";
      } // lib.optionalAttrs (!config.myConfig.isDesktop) {
        on-resume = "${lockSync} cancel-defer";
      }) ++ lib.optional (config.myConfig.idleLock && config.myConfig.isDesktop) {
        # Tells surface's deferred lock that desktop is in use.
        timeout = 60;
        on-timeout = "${lockSync} mark idle 60";
        on-resume = "${lockSync} mark active";
      } ++ lib.optionals (!config.myConfig.isDesktop) [
        {
          timeout = offAfter;
          on-timeout = heldUntilLocked "screen-off" offAfter "${idleScreenOff}";
          on-resume = "${release "screen-off"}${wlopm} --on '*'";
        }
      ] ++ lib.optional (!config.myConfig.isDesktop) {
        # 10 min after the 8-min lock: end the niri session, dropping back to
        # the greeter. on-resume only calls off a hold still waiting on desktop.
        # Guarded so it won't kill a playing music/video session (see
        # hypridleQuitGuard above). Desktop is excluded: greetd auto-logs
        # prepko straight back into niri (initial_session in
        # hosts/desktop/config.nix), so dropping to the greeter there just
        # forces a re-login (and a keyring re-unlock) for no security
        # benefit — desktop locks on idle (10 min) but never logs out.
        timeout = quitAfter;
        on-timeout = heldUntilLocked "quit" quitAfter "${hypridleQuitGuard}";
        on-resume = "${release "quit"}true";
      };
    };
  };
}
