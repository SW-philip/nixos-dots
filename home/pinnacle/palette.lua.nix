# Palette as a Lua module for home/pinnacle/config/init.lua; drmis deploys one per theme.
# LOGO is a store path, new for each theme: Snowcap caches a picture by its path.
# `desk` is the theme's own palette, for what belongs to the windows and wallpaper; the
# rest is the shell's, a light theme's dark partner (home/theme/default.nix). It comes
# first because weather.py reads this file line by line and keeps the last value.
{ p, desk ? p, lib, logo }:
let
  hexOf = p: lib.filterAttrs (_: v: builtins.isString v && builtins.match "#[0-9a-fA-F]{6}" v != null) p;
  keys = lib.mapAttrsToList (k: v: "  ${k} = \"${v}\",\n");
in
"return {\n"
+ "  desk = {\n" + lib.concatStrings (keys (hexOf desk)) + "  },\n"
+ lib.concatStrings (keys (hexOf p // { LOGO = logo; }))
+ "}\n"
