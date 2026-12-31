{ config, lib, pkgs, osConfig, ... }:
let
  cairn = "${pkgs.callPackage ./cairn/package.nix { }}/bin/cairn";
  # false: ~/.config/pinnacle links into the repo, so edits apply on Mod+Shift+R with no nrs.
  # true: the config is copied into the store with the generation.
  pinned = config.pinnacle.pinned;

  source = name: config.statusFeeds.${name} or { };
  # --rail adds a structured card to the script's output
  railSource = name: let s = source name; in
    s // lib.optionalAttrs (s ? exec) { exec = "${s.exec} --rail"; };
  # A drmis theme change reloads the config, which re-reads palette.lua and the wallpaper.
  # Only when Pinnacle is the running session: under niri there's nothing to recolour.
  themeReload = import ../theme/theme-consumer.nix { inherit lib; } {
    name = "pinnacle-theme";
    description = "Reload Pinnacle's config after a drmis theme change";
    exec = toString (pkgs.writeShellScript "pinnacle-theme-reload" ''
      ${pkgs.systemd}/bin/systemctl --user is-active -q pinnacle.service || exit 0
      exec ${pkgs.systemd}/bin/systemctl --user reload pinnacle.service
    '');
  };

  # A line per change of the listener's cache, which it renames into place. The timeout notices
  # a cache gone stale.
  mugRail = pkgs.writeShellScript "mug-rail" ''
    export PATH="${lib.makeBinPath [ pkgs.jq pkgs.gawk pkgs.coreutils pkgs.inotify-tools ]}:$PATH"
    dir="''${XDG_CACHE_HOME:-$HOME/.cache}/waybar/ember-mug"
    mkdir -p "$dir"
    while :; do
      ${pkgs.bash}/bin/bash ${../eww/scripts/mug.sh} --rail || exit
      inotifywait -qq -t 160 -e moved_to "$dir"
      [ $? -ne 1 ] || exit
    done
  '';
  # fleet only for an account that runs the probe (prepko): ghost has the source from
  # base.nix but no snapshot, and shouldn't learn the fleet exists
  feeds = lib.optionalAttrs (config.statusFeeds ? fleet && config.systemd.user.services ? fleet-status) {
    fleet        = railSource "fleet";
  } // lib.optionalAttrs (config.systemd.user.services ? ember-mug-listen) {
    mug          = { exec = toString mugRail; };
  } // {
    volume       = source "volume";
    network      = source "network";
    bluetooth    = source "bluetooth";
    battery      = source "battery";
    weather      = railSource "weather";
    # cairn: the bell, center and toasts. The center's clicks run as
    # `cli <args>` (rail/cairn.lua); open/closed run as the popover opens and closes.
    notification = {
      exec   = "${cairn} watch";
      cli    = cairn;
      open   = "${cairn} center on";
      closed = "${cairn} center off";
    };
    sqlch        = railSource "sqlch";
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
        bridge_edge = "${(import ../session/scripts.nix { inherit pkgs lib; }).setBridgeEdge}";
      } + "\n";
  };

  # Rust later: build a crate with pkg.buildRustConfig and point pinnacle.toml's run at
  # its binary; nothing compiles at login.

  systemd.user.services.drmis-pinnacle-theme = themeReload.service;
  systemd.user.paths.drmis-pinnacle-theme = themeReload.path;
}
