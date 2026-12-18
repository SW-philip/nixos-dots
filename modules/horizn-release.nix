{ config, lib, pkgs, inputs, ... }:
let
  nixos = config.system.nixos;
  # The date of the commit this was built from, in release-tag form. Tags themselves
  # don't reach the flake, and a tagged build lands on its own date anyway.
  d       = inputs.self.lastModifiedDate;
  version = "${lib.substring 0 4 d}.${lib.substring 4 2 d}.${lib.substring 6 2 d}";
  url     = "https://github.com/SW-philip/nixos-dots";

  logo = pkgs.runCommand "horizn-logo" { } ''
    install -Dm644 ${../assets/horizn/horizn-mark-light.svg} $out/share/icons/hicolor/scalable/apps/horizn.svg
    install -Dm644 ${../assets/horizn/horizn-mark-light.svg} $out/share/pixmaps/horizn.svg
  '';
in
{
  # ID stays "nixos" (system.nixos.distroId): tools key on it. Everything shown is
  # horizn's, and VERSION keeps the NixOS release underneath for anyone debugging.
  system.nixos.distroName = "horizn";
  system.nixos.vendorName = "SW-philip";

  system.nixos.extraOSReleaseArgs = {
    ID_LIKE           = "nixos";
    PRETTY_NAME       = "horizn ${version}";
    VERSION           = "${version} (NixOS ${nixos.release} ${nixos.codeName})";
    VERSION_ID        = version;
    VERSION_CODENAME  = "";
    CPE_NAME          = "";
    LOGO              = "horizn";
    HOME_URL          = url;
    VENDOR_URL        = url;
    SUPPORT_URL       = "";
    BUG_REPORT_URL    = "";
    DEFAULT_HOSTNAME  = "horizn";
    ANSI_COLOR        = "1;38;2;247;162;27"; # palette-lint: ok, the logo sun #f7a21b (brand)
  };

  environment.systemPackages = [ logo ];
}
