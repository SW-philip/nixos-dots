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
  # Creates pam.d/hyprlock; without it hyprlock falls back to su's stack.
  security.pam.services.hyprlock = { };
}
