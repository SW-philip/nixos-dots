{ pkgs, ... }:
# horizn's boot + poweroff splash (pkgs/horizn-plymouth). It also draws the LUKS
# prompt when TPM2 unlock fails.
{
  boot.plymouth = {
    enable = true;
    theme = "horizn";
    themePackages = [ pkgs.horizn-plymouth ];
  };

  # Keep the last frame up until the greeter draws, so no console text flashes.
  systemd.services.plymouth-quit = {
    overrideStrategy = "asDropin";
    serviceConfig.ExecStart = [ "" "-${pkgs.plymouth}/bin/plymouth quit --retain-splash" ];
  };
}
