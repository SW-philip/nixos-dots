# The host the ISO prebuilds so an install copies instead of compiling. A real one,
# hosts/<name>/config.nix, is this file as hrzn-install writes it (scripts/hrzn-install.sh).
{ ... }:
{
  imports = [
    ../../roles/hrzn-host.nix
    ./hardware.nix
  ];

  networking.hostName = "hrzn-template";
  myConfig = { onBattery = true; hasBacklight = true; hasTouch = false; hiDpi = false; };

  environment.etc."machine-id" = {
    text = "00000000000000000000000000000001\n";
    mode = "0444";
  };
}
