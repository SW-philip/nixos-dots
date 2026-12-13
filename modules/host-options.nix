# Hardware facts, set once per host in hosts/<name>/config.nix. home-manager's
# copies default from these via osConfig (modules/home-options.nix), so system
# and user modules can't disagree.
{ lib, ... }:
{
  options.myConfig = {
    hiDpi = lib.mkEnableOption "a fractional-scale high-DPI internal panel";
    onBattery = lib.mkEnableOption "a portable, battery-bound host";
    hasTouch = lib.mkEnableOption "a touchscreen or tablet host";
    hasBacklight = lib.mkEnableOption "an internal panel with a backlight";
    lowMemory = lib.mkEnableOption "resident-set savers for an 8 GB host";
  };
}
