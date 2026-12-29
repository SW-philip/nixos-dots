{ lib, pkgs, ... }:

{
  imports = [ ../../modules/plymouth.nix ];
  boot.consoleLogLevel = 0;

  # The monitors stay black for about 2 s when Plymouth takes over from Pinnacle,
  # which hid the sunset. Power goes about 9 s after the splash starts.
  boot.plymouth.themePackages = lib.mkForce [ (pkgs.horizn-plymouth.override { hold = 2.5; }) ];

  boot.loader.timeout = 0;
  boot.kernelParams = lib.mkAfter [
    "8250.nr_uarts=0"
    "quiet" "loglevel=0"
    "rd.systemd.show_status=false"
    "systemd.show_status=false"
    "vt.handoff=7"
    "delayacct"
    # Swap is zram only. gpt-auto activated the SU630's swap partition despite
    # swapDevices = [ ]; every mount here is declared in hardware.nix anyway.
    "systemd.gpt_auto=0" "rd.systemd.gpt_auto=0"
  ];
}
