# What a graphical login needs whichever compositor runs it. Some of this is
# also implied by programs.niri.enable; it is stated here so it does not leave
# with niri.
{ pkgs, ... }:
{
  programs.xwayland.enable = true;
  programs.dconf.enable = true;
  security.polkit.enable = true;
  services.graphical-desktop.enable = true;
  # Window-manager sessions don't run XDG autostart entries themselves.
  services.xserver.desktopManager.runXdgAutostartIfNone = true;

  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  programs.gpu-screen-recorder.enable = true;

  # graphical-desktop.nix mkDefaults speechd on for any graphical session;
  # nothing here speaks, and it drags a 1.2 GB closure into the system path.
  services.speechd.enable = false;

  services.gnome.gnome-keyring.enable = true;
  security.pam.services.greetd.enableGnomeKeyring = true;
  # No pam.d/hyprlock without this — hyprlock falls back to /etc/pam.d/su's
  # stack (confirmed live: "Pam module /etc/pam.d/hyprlock does not exist!
  # Falling back to /etc/pam.d/su" in the hypridle journal).
  security.pam.services.hyprlock = {};
}
