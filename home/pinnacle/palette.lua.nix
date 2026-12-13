# Palette as a Lua module for home/pinnacle/config/init.lua; drmis deploys one per theme.
{ p, lib }:
let
  hex = lib.filterAttrs (_: v: builtins.isString v && builtins.match "#[0-9a-fA-F]{6}" v != null) p;
in
"return {\n"
+ lib.concatStrings (lib.mapAttrsToList (k: v: "  ${k} = \"${v}\",\n") hex)
+ "}\n"
