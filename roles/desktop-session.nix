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

  # greetd is Type=idle: with this wait on, the greeter opened only once it ended (8 s on boone).
  systemd.services.NetworkManager-wait-online.enable = false;

  hardware.bluetooth.enable = true;

  # Hosts add extraConfig and jack.
  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    wireplumber.enable = true;
    # x11-bell's X IO-error handler segfaults pipewire whenever xwayland-satellite's :0 drops.
    extraConfig.pipewire."99-no-x11-bell"."context.properties"."module.x11.bell" = false;
  };

  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-color-emoji
    nerd-fonts.hack
    nerd-fonts.jetbrains-mono
    nerd-fonts.symbols-only
    eb-garamond
    # Josefin Sans (waybar + hyprlock clock/date) — variable TTF (wght 100..700) from google/fonts.
    (callPackage ../pkgs/josefin-sans.nix { })
  ];

  environment.sessionVariables = {
    NIXOS_OZONE_WL     = "1";
    GDK_BACKEND        = "wayland,x11";
    QT_QPA_PLATFORM    = "wayland;xcb";
    MOZ_ENABLE_WAYLAND = "1";
    GTK_USE_PORTAL     = "1";
  };
}
