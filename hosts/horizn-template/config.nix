# The host the ISO prebuilds so an install copies instead of compiling. A real one,
# hosts/<name>/config.nix, is this file as horizn-install writes it (scripts/horizn-install.sh).
{ ... }:
{
  imports = [
    ../../roles/horizn-host.nix
    ./hardware.nix
  ];

  networking.hostName = "horizn-template";
  myConfig = { onBattery = true; hasBacklight = true; hasTouch = false; hiDpi = false; };

  environment.etc."machine-id" = {
    text = "00000000000000000000000000000001\n";
    mode = "0444";
  };
}
