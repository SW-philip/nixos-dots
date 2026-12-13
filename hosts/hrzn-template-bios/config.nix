# hrzn-template on legacy BIOS: the ISO carries this closure too, so a BIOS install
# (GRUB, no lanzaboote) also copies from the stick instead of building.
{ lib, ... }:
{
  imports = [ ../hrzn-template/config.nix ];
  networking.hostName = lib.mkForce "hrzn-template-bios";
  hrzn.biosDisk = "/dev/sda";
}
