{ config, lib, pkgs, ... }:
let
  bar = config.waybar.primaryBar;

  port = config.waybar.sqlch.bridgePort;
  # Single files, not the whole scripts dir: interpolating ./scripts would make
  # every unrelated script edit change this module's config and restart waybar.
  sqlchBin = if port == null then ./scripts/waybar-sqlch
    else pkgs.writeShellScript "waybar-sqlch" ''
      SQLCH_BRIDGE_PORT=${toString port} exec ${pkgs.python3}/bin/python3 ${./scripts/waybar-sqlch} "$@"
    '';

  feed = {
    exec        = "${sqlchBin} --stream";
    click       = "sqlch-gui-toggle";
    scroll_up   = "${sqlchBin} --next";
    scroll_down = "${sqlchBin} --prev";
    art         = "${sqlchBin} --art";
    stop        = "${sqlchBin} --stop";
  };
in {
  options.waybar.sqlch = {
    enable = lib.mkEnableOption "sqlch radio status and controls";
    bridgePort = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = ''
        Loopback port of sqlch-http-bridge. Set, the module shows and drives a
        peer's playback while this host is idle; null keeps it to this host
        (accounts that shouldn't see the fleet).
      '';
    };
  };

  config = lib.mkIf config.waybar.sqlch.enable {
    statusFeeds.sqlch = feed;

    programs.waybar.settings.${bar}."custom/sqlch" = {
      exec = "${pkgs.python3}/bin/python3 ${config.home.homeDirectory}/.config/waybar/scripts/waybar-sparkle ${feed.exec}";
      # Self-ticking feed: clicks/scrolls must not respawn it, and
      # restart-interval brings it back after a palette-change exit.
      exec-on-event = false;
      restart-interval = 3;
      on-click        = feed.click;
      on-scroll-up    = feed.scroll_up;
      on-scroll-down  = feed.scroll_down;
      smooth-scrolling-threshold = 3;
      return-type = "json";
      max-length = 28;
      menu = "on-click-right";
      menu-file = "${./scripts/sqlch-menu.xml}";
      menu-actions = {
        sqlch-art         = feed.art;
        sqlch-stop        = feed.stop;
        sqlch-clear-cache = "${sqlchBin} --clear-cache";
      };
    };
  };
}
