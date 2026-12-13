{ config, osConfig, lib, pkgs, ... }:
let
  cairn = "${pkgs.callPackage ./cairn/package.nix { }}/bin/cairn";
  # false: ~/.config/pinnacle links into the repo, so edits apply on Mod+Shift+R with no nrs.
  # true: the config is copied into the store with the generation.
  pinned = config.pinnacle.pinned;

  bars = config.programs.waybar.settings;
  # First bar carrying the module; desktop: leftBar, then rightBar; surface: surfaceTopBar.
  wmod = name: lib.findFirst (m: m != null) { }
    (map (b: (bars.${b} or { })."custom/${name}" or null) [ "leftBar" "rightBar" "surfaceTopBar" ]);
  # waybar-sparkle only recolours letters of the bar text; the rail strips markup anyway.
  unsparkle = lib.removePrefix
    "${pkgs.python3}/bin/python3 ${config.home.homeDirectory}/.config/waybar/scripts/waybar-sparkle ";
  feed = name: extra: let m = wmod name; in lib.filterAttrs (_: v: v != null) ({
    exec     = if m ? exec then unsparkle m.exec else null;
    interval = m.interval or null;
    click    = m."on-click" or null;
    right    = m."on-click-right" or null;
    middle   = m."on-click-middle" or null;
  } // extra);
  # A drmis theme change reloads the config, which re-reads palette.lua and the wallpaper.
  # Only when Pinnacle is the running session: under niri there's nothing to recolour.
  themeReload = import ../niri/theme-consumer.nix { inherit lib; } {
    name = "pinnacle-theme";
    description = "Reload Pinnacle's config after a drmis theme change";
    exec = toString (pkgs.writeShellScript "pinnacle-theme-reload" ''
      ${pkgs.systemd}/bin/systemctl --user is-active -q pinnacle.service || exit 0
      exec ${pkgs.systemd}/bin/systemctl --user reload pinnacle.service
    '');
  };

  mugRail = pkgs.writeShellScript "mug-rail" ''
    export PATH="${lib.makeBinPath [ pkgs.jq pkgs.gawk pkgs.coreutils ]}:$PATH"
    exec ${pkgs.bash}/bin/bash ${../eww/scripts/mug.sh} --rail
  '';
  sqlch = wmod "sqlch";
  # only for an account that runs the probe (prepko): ghost gets waybar's module from
  # base.nix but has no snapshot, and shouldn't learn the fleet exists
  fleet = wmod "fleet";
  feeds = lib.optionalAttrs (fleet ? exec && config.systemd.user.services ? fleet-status) {
    fleet        = feed "fleet" { exec = unsparkle fleet.exec + " --rail"; };
  } // lib.optionalAttrs (config.systemd.user.services ? ember-mug-poll) {
    # no waybar module behind this one; reads the poller's cache
    mug          = { exec = toString mugRail; interval = 30; };
  } // {
    volume       = feed "volume" { };
    network      = feed "network" { };
    bluetooth    = feed "bluetooth" { };
    battery      = feed "battery" { };
    weather      = feed "weather" { exec = unsparkle (wmod "weather").exec + " --rail"; };
    # cairn: the bell, center and toasts. The center's clicks run as
    # `cli <args>` (rail/cairn.lua); open/closed run as the popover opens and closes.
    notification = {
      exec   = "${cairn} watch";
      cli    = cairn;
      open   = "${cairn} center on";
      closed = "${cairn} center off";
    };
    sqlch        = feed "sqlch" {
      # --rail adds a structured card; the waybar tooltip's hints don't apply here
      exec        = if sqlch ? exec then unsparkle sqlch.exec + " --rail" else null;
      scroll_up  = sqlch."on-scroll-up" or null;
      scroll_down = sqlch."on-scroll-down" or null;
      art         = sqlch."menu-actions"."sqlch-art" or null;
      stop        = sqlch."menu-actions"."sqlch-stop" or null;
    };
  } // config.pinnacle.feeds;
  liveFeeds = lib.filterAttrs (_: v: v != null) feeds;
in
{
  imports = [ ./cairn ];

  # the control panel's monitor on/off (Pinnacle has wlr-output-management; kanshi is niri-only)
  # imagemagick: config/horizon.lua renders its sun and moon with it
  home.packages = [ pkgs.wlr-randr pkgs.imagemagick ];

  xdg.configFile."pinnacle".source =
    if pinned then ./config
    else config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/nixos/home/pinnacle/config";

  xdg.dataFile."pinnacle/account.lua" = lib.mkIf (config.pinnacle.account != { } || config.pinnacle.apps != null
                                                  || config.pinnacle.maximized != [ ]) {
    text = "return " + lib.generators.toLua { }
      (config.pinnacle.account
        // lib.optionalAttrs (config.pinnacle.apps != null) { apps = config.pinnacle.apps; }
        // lib.optionalAttrs (config.pinnacle.maximized != [ ]) { maximized = config.pinnacle.maximized; }) + "\n";
  };

  # Outside the repo symlink: store paths change every build.
  xdg.dataFile."pinnacle/feeds.lua".text = "return " + lib.generators.toLua { } liveFeeds + "\n";
  # Desktop monitors by EDID serial and the bridge-edge setter, for config/monitors.lua.
  xdg.dataFile."pinnacle/monitors.lua" = lib.mkIf config.myConfig.isDesktop {
    text = let mon = import ../../lib/monitors.nix { inherit pkgs; }; in
      "return " + lib.generators.toLua { } {
        serials = { left = mon.left.serial; right = mon.right.serial; };
        bridge_edge = "${(import ../niri/scripts.nix { inherit pkgs lib; }).setBridgeEdge}";
      } + "\n";
  };

  # Rust later: build a crate with pkg.buildRustConfig and point pinnacle.toml's run at
  # its binary; nothing compiles at login.

  systemd.user.services.drmis-pinnacle-theme = themeReload.service;
  systemd.user.paths.drmis-pinnacle-theme = themeReload.path;
}
