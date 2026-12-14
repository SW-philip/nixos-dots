{ config, pkgs, lib, ... }:
let

  # Starting the oneshot blocks until the probe finishes; the signal then re-runs the module.
  # Last line on purpose: nothing after a signal to waybar is guaranteed to run.
  refreshScript = pkgs.writeShellScriptBin "waybar-fleet-refresh" ''
    ${pkgs.systemd}/bin/systemctl --user start fleet-status.service
    ${pkgs.systemd}/bin/systemctl --user kill --kill-whom=main -s RTMIN+11 waybar.service || true
  '';

  # Close the quivr window if one is open, else open it. Under Pinnacle (the rail's
  # fleet popover) there's no niri socket: ask the compositor through its Lua client.
  toggleScript = pkgs.writeShellScriptBin "waybar-fleet-toggle" ''
    if [ -z "''${NIRI_SOCKET:-}" ] && [ "''${XDG_CURRENT_DESKTOP:-}" = pinnacle ]; then
      closed=$(/run/current-system/sw/bin/pinnacle client -e 'for _, w in ipairs(require("pinnacle.window").get_all()) do
        if w:app_id() == "dev.prepko.quivr" then w:close(); print("closed"); return end end' 2>/dev/null)
      case $closed in *closed*) exit 0 ;; esac
      exec ${pkgs.ghostty}/bin/ghostty --class=dev.prepko.quivr -e quivr
    fi
    id=$(${pkgs.niri}/bin/niri msg -j windows | ${pkgs.jq}/bin/jq -r 'map(select(.app_id == "dev.prepko.quivr")) | .[0].id // empty')
    if [ -n "$id" ]; then
      exec ${pkgs.niri}/bin/niri msg action close-window --id "$id"
    fi
    exec ${pkgs.ghostty}/bin/ghostty --class=dev.prepko.quivr -e quivr
  '';

  feed = {
    exec     = "bash ${config.home.homeDirectory}/.config/waybar/scripts/fleet.sh";
    interval = 15;
    click    = "${toggleScript}/bin/waybar-fleet-toggle";
    right    = "${refreshScript}/bin/waybar-fleet-refresh";
  };
  mod = {
    inherit (feed) exec interval;
    return-type = "json";
    signal = 11;
    tooltip = true;
    on-click = feed.click;
    on-click-right = feed.right;
  };
in {
  options.waybar.fleet.enable = lib.mkEnableOption "fleet status module";
  config = lib.mkIf config.waybar.fleet.enable {
    home.packages = [ refreshScript toggleScript ];

    statusFeeds.fleet = feed;
    programs.waybar.settings.${config.waybar.primaryBar}."custom/fleet" = mod;
  };
}
