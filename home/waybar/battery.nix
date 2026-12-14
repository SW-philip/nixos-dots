{ config, pkgs, lib, ... }:

let
  # Desktop has no battery; its charge readout is an eww COMMON widget. Surface's
  # battery sits on the horizontal top bar, left of the workspace pill — a
  # single-line label.
  # Its own tools: an account without base.nix's (kid) has no jq on PATH, and a
  # greetd session's PATH can lack even coreutils.
  batteryScript = pkgs.writeShellScriptBin "battery" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.jq pkgs.gnused ]}:$PATH
    exec ${pkgs.bash}/bin/bash ${config.home.homeDirectory}/.config/waybar/scripts/battery.sh "$@"
  '';

  feed = {
    exec     = "${batteryScript}/bin/battery";
    interval = 30;
    click    = "";
  };
in
{
  options.waybar.battery.enable = lib.mkEnableOption "battery module";

  config = lib.mkIf (config.waybar.battery.enable && config.myConfig.onBattery) {
    home.packages = [ batteryScript ];

    statusFeeds.battery = feed;

    programs.waybar.settings.surfaceTopBar."custom/battery" = {
      inherit (feed) exec interval;
      return-type = "json";
      tooltip = true;
      on-click = feed.click;
      format = "{}";
    };
  };
}
