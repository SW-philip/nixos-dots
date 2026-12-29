# FluffyChat's rainbow scheme leaves every surface neutral grey and takes one
# seed (Adwaita blue, via dynamic_color). The patch reads the drmis palette
# from ~/.config/fluffychat/drmis.json (home/fluffychat/palette.nix) for
# surfaces, text, outlines and accents, and reloads it when drmis rewrites it.
# Without the file it is stock FluffyChat.
{ ... }:
_final: prev: {
  fluffychat = prev.fluffychat.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./fluffychat-drmis.patch ];
  });
}
