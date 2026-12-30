{ config, lib, pkgs, ... }:
let
  scriptsDir = "${config.home.homeDirectory}/.config/waybar/scripts";
  mugMac = "00:00:00:00:00:01";

  # Reads the mug over BLE into ~/.cache/waybar/ember-mug/status.json; the bar only ever reads
  # that cache.
  # flock, because bt-device-probe.sh also runs this on every connect, and polling is itself a
  # connect: two BLE sessions at once bounce the mug's connection and race on the cache file.
  pollScript = pkgs.writeShellScriptBin "ember-mug-poll" ''
    export PATH="${lib.makeBinPath [ pkgs.python-ember-mug ]}:$PATH"
    lockdir="''${XDG_CACHE_HOME:-$HOME/.cache}/waybar/ember-mug"
    mkdir -p "$lockdir"
    exec ${pkgs.util-linux}/bin/flock -w 25 "$lockdir/poll.lock" \
      ${pkgs.python3}/bin/python3 ${scriptsDir}/ember-mug-poll.py "${mugMac}"
  '';
in
{
  options.waybar.emberMug.enable = lib.mkEnableOption "Ember mug poll service/timer";

  config = lib.mkIf config.waybar.emberMug.enable {
    home.packages = [ pollScript ];

    # A oneshot on a timer, like the radar cache in weather.nix.
    systemd.user.services.ember-mug-poll = {
      Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
        Description = "Poll Ember mug status into cache";
        After = [ "bluetooth.service" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${pollScript}/bin/ember-mug-poll";
      };
    };

    systemd.user.timers.ember-mug-poll = {
      Unit.Description = "Ember mug status poll timer";
      Timer = {
        # Not OnUnitActiveSec: it counts from the service's last start, so a
        # timer started mid-session, or a first run skipped by the session
        # condition, never fires again.
        OnCalendar = "minutely";
        # A fixed offset per host, so two hosts rarely reach for the mug at once.
        RandomizedDelaySec = "50s";
        FixedRandomDelay = true;
        AccuracySec = "1s";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
