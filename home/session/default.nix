# What every graphical session gets besides its compositor: the launcher and
# screen-capture tools, rofi's config, and the lock after an auto-login.
{ config, pkgs, lib, ... }:
let
  menu = import ../rofi/menu.nix { inherit pkgs; };
  # surface (8 GB) keeps the still pit
  s = import ./scripts.nix { inherit pkgs lib; animatePit = config.myConfig.isDesktop; };
  mon = import ../../lib/monitors.nix { inherit pkgs; };
  lockScreenBin = config.myConfig.lockScreenScript;
in
{
  # Desktop auto-login (hosts/desktop/config.nix) drops a flag file; lock once
  # on that first session so streaming/auto-login never leaves it unlocked.
  systemd.user.services.autologin-lock = {
    Unit = config.lib.session.unit { wayland = true; pinnacle = true; } {
      Description = "Lock the auto-logged-in session";
    };
    Service = {
      ExecStart = "${pkgs.writeShellScript "autologin-lock" ''
        flag="$XDG_RUNTIME_DIR/autologin-lock"
        [ -e "$flag" ] || exit 0
        rm -f "$flag"
        exec ${lockScreenBin}
      ''}";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  home.packages = [
    pkgs.swaybg pkgs.rofi menu s.toggleDisplayMode s.surfaceMode s.mprisWatch s.toggleOsk s.launcher
    pkgs.satty pkgs.losslesscut-bin s.shootAnnotate s.screenRecordToggle
  ] ++ lib.optional config.myConfig.isDesktop mon.port;

  # Palette-independent: it imports the colours drmis regenerates per theme.
  xdg.configFile."rofi/config.rasi"   = { source = pkgs.writeText "rofi-config.rasi" (import ../rofi/config.nix); force = true; };

  xdg.configFile."autostart/blueman.desktop".text = "[Desktop Entry]\nHidden=true\n";
  xdg.configFile."autostart/nm-applet.desktop".text = "[Desktop Entry]\nHidden=true\n";
}
