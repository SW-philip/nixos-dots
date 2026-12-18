# horizn-template on legacy BIOS: the ISO carries this closure too, so a BIOS install
# (GRUB, no lanzaboote) also copies from the stick instead of building.
{ lib, ... }:
{
  imports = [ ../horizn-template/config.nix ];
  networking.hostName = lib.mkForce "horizn-template-bios";
  horizn.biosDisk = "/dev/sda";
}
