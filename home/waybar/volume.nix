{ config, pkgs, lib, ... }:
let
  bar = config.waybar.primaryBar;

  mixer = "${pkgs.pwvucontrol}/bin/pwvucontrol";
  # Surface's 3-finger tap = middle-click compositor-wide (see
  # home/niri/config.kdl.nix), so the mixer moves to double-click in waybar.
  feed = {
    exec  = "${volScript}/bin/volume stream";
    click = "${volScript}/bin/volume toggle";
    right = "${config.home.homeDirectory}/.config/waybar/scripts/volume-popup.sh";
  } // lib.optionalAttrs (!config.myConfig.hasTouch) { middle = mixer; };

  volScript = pkgs.writeShellScriptBin "volume" ''
    export PATH="${lib.makeBinPath [ pkgs.pipewire pkgs.wireplumber pkgs.systemd ]}:$PATH"
    exec ${pkgs.python3}/bin/python3 ${config.home.homeDirectory}/.config/waybar/scripts/volume.py "$@"
  '';
in {
  options.waybar.volume.enable = lib.mkEnableOption "volume module";

  config = lib.mkIf config.waybar.volume.enable {
    home.packages = [ volScript ];

    statusFeeds.volume = feed;

    programs.waybar.settings.${bar}."custom/volume" = {
      inherit (feed) exec;
      return-type = "json";
      # The feed follows PipeWire itself (media keys, the mixer, BT remotes),
      # so there is no signal and a click must not respawn it.
      exec-on-event = false;
      restart-interval = 3;
      on-click = feed.click;
      on-click-right = feed.right;
    }
    // (if config.myConfig.hasTouch
        then { on-double-click-middle = mixer; }
        else { on-click-middle = mixer; });
  };
}
