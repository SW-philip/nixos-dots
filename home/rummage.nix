# Rummage (pkgs/rummage) in the apps menu, opened in Firefox.
{ config, lib, pkgs, osConfig, ... }:
let
  page = pkgs.callPackage ../pkgs/rummage { };
  installed = lib.unique (map lib.getName
    (osConfig.environment.systemPackages ++ config.home.packages));
in
{
  # Linked into the home, not opened from the store: Firefox keys the saved list to the
  # page's path. palette.css comes from ../startpage, where the theme engine writes it.
  xdg.dataFile = {
    "rummage/index.html".source = "${page}/index.html";
    "rummage/apps.js".source = "${page}/apps.js";
    "rummage/tools.js".source = "${page}/tools.js";
    "rummage/have.js".text = "window.HERE=${builtins.toJSON installed};\n";
    "applications/rummage.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=Rummage
      Comment=Look around for new apps
      Exec=firefox --new-window file://${config.xdg.dataHome}/rummage/index.html
      Icon=system-software-install
      Categories=System;
      Keywords=apps;software;install;store;
    '';
  };
}
