# surface's tablet services are niri units, so ghost (Pinnacle only) skips surface-tablet.nix.
{ ... }:
{
  imports = [ ./common.nix ];
}
