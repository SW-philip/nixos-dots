{ config, pkgs, ... }:
let
  app = name: pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [ coreutils curl findutils gnugrep jq libnotify python3 util-linux wrangler ];
    runtimeEnv = {
      WRANGLER_SEND_METRICS = "false";
      WRANGLER_HIDE_BANNER = "true";
      WRANGLER_WRITE_LOGS = "false";
    };
    text = builtins.readFile (../scripts + "/${name}.sh");
  };
in
{
  home.packages = [ (app "porchlight") ];

  systemd.user.services.porchlight-notify = {
    Unit = config.lib.session.unit { pinnacleOnly = true; } {
      Description = "Toast when something takes the bait on plinthmoor.com";
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${app "porchlight-notify"}/bin/porchlight-notify";
      Nice = 19;
    };
  };

  systemd.user.timers.porchlight-notify = {
    Unit.Description = "porchlight-notify timer";
    Timer = { OnStartupSec = "3min"; OnUnitActiveSec = "15min"; AccuracySec = "1min"; };
    Install.WantedBy = [ "timers.target" ];
  };
}
