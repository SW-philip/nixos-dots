{ config, lib, pkgs, ... }:
let
  scriptsDir = "${config.home.homeDirectory}/.config/waybar/scripts";

  bar = config.waybar.secondaryBar;

  # pillow + fontconfig: the Pinnacle rail's sunny glow PNGs (weather.py, glow_png) and the map
  python = pkgs.python3.withPackages (ps: with ps; [ requests pillow ]);

  weatherScript = pkgs.writeShellScriptBin "waybar-weather" ''
    export PATH="${lib.makeBinPath [ python (import ../rofi/menu.nix { inherit pkgs; }) pkgs.coreutils pkgs.fontconfig pkgs.systemd ]}:$PATH"
    if [ -f /run/secrets/openweathermap_api_key ]; then
      export OPENWEATHERMAP_API_KEY="$(cat /run/secrets/openweathermap_api_key)"
    elif [ -f "$HOME/.config/waybar/.weather_api_key" ]; then
      export OPENWEATHERMAP_API_KEY="$(cat "$HOME/.config/waybar/.weather_api_key")"
    fi
    exec ${python}/bin/python3 ${scriptsDir}/weather.py "$@"
  '';

  location = "env BUTTON=3 ${weatherScript}/bin/waybar-weather";
  # Surface's 3-finger tap = middle-click compositor-wide (see
  # home/niri/config.kdl.nix), so location-choice moves to double-click in waybar.
  feed = {
    exec     = "${weatherScript}/bin/waybar-weather";
    interval = 300;
    click    = "bash ${scriptsDir}/weather_toggle.sh";
    right    = "${radarScript}/bin/waybar-weather-radar";
  } // lib.optionalAttrs (!config.myConfig.hasTouch) { middle = location; };

  radarScript = pkgs.writeShellScriptBin "waybar-weather-radar" ''
    export PATH="${lib.makeBinPath [ pkgs.mpv pkgs.procps pkgs.coreutils pkgs.fontconfig ]}:$PATH"
    exec ${python}/bin/python3 ${scriptsDir}/weather_radar_mpv.py
  '';

  radarCacheScript = pkgs.writeShellScriptBin "waybar-weather-radar-cache" ''
    export PATH="${lib.makeBinPath [ pkgs.coreutils pkgs.fontconfig ]}:$PATH"
    exec ${python}/bin/python3 ${scriptsDir}/weather_radar_mpv.py "''${@:---cache}"
  '';
in
{
  options.waybar.weather.enable = lib.mkEnableOption "Weather module";

  config = lib.mkIf config.waybar.weather.enable {
    home.packages = [ weatherScript radarScript radarCacheScript ];

    statusFeeds.weather = feed;

    programs.waybar.settings.${bar}."custom/weather" = {
      exec = "${pkgs.python3}/bin/python3 ${config.home.homeDirectory}/.config/waybar/scripts/waybar-sparkle ${feed.exec}";
      on-click = feed.click;
      on-click-right = feed.right;
      return-type = "json";
      inherit (feed) interval;
      signal = 8;
      markup = true;
    }
    // (if config.myConfig.hasTouch
        then { on-double-click-middle = location; }
        else { on-click-middle = location; });

    systemd.user.services.radar-cache = {
      Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
        Description = "Pre-cache weather radar frames";
        After = [ "network-online.target" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${radarCacheScript}/bin/waybar-weather-radar-cache";
      };
    };

    systemd.user.timers.radar-cache = {
      # Started with the session, not at boot: a run before the compositor exports
      # WAYLAND_DISPLAY is skipped, and OnUnitActiveSec then never arms.
      Unit = {
        Description = "Weather radar cache timer";
        # No After= on the session: timers sort before basic.target, which the
        # session needs, so it closes an ordering cycle. The service has its own.
        PartOf = [ "graphical-session.target" ];
      };
      Timer = {
        OnActiveSec = "1min";
        OnUnitActiveSec = "30min";
        AccuracySec = "1min";
        Persistent = true;
      };
      Install = {
        WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
