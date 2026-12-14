{ config, pkgs, ... }:
{
  ############################################################
  # Niri compositor (system-level)
  ############################################################
  programs.niri = {
    enable = true;
  };

  environment.systemPackages = [ pkgs.xwayland-satellite ];
  security.pam.services.niri.enableGnomeKeyring = true;

  ############################################################
  # Session restore
  ############################################################
  services.nirinit = {
    enable = true;
    settings = {
      # Apps that restore their own windows/tabs on relaunch.
      # ghostty: its windows all attach to the tmux "main" session (continuum restores it).
      skip.apps = [ "firefox" "thunderbird" "spotify" "com.mitchellh.ghostty" ];
      # app-id -> launch command, for apps whose app-id isn't their binary.
      launch = {
        "com.mitchellh.ghostty"          = "ghostty";
        "dev.zed.Zed"                    = "zeditor";
        "com.github.xournalpp.xournalpp" = "xournalpp";
        "element"                        = "element-desktop";
        "org.kde.kdenlive"               = "kdenlive";
        "org.kde.easyeffects"            = "easyeffects";
        "libreoffice-writer"             = "libreoffice --writer";
      };
    };
  };
  # Upstream module ships no ConditionEnvironment guard, so it starts under
  # graphical-session.target with no niri IPC socket (e.g. an SSH-only login)
  # and loops on Restart=always. Same guard as kanshi.service.
  systemd.user.services.nirinit.unitConfig.ConditionEnvironment =
    [ "WAYLAND_DISPLAY" "XDG_CURRENT_DESKTOP=niri" ];
  # Where ghostty runs as a D-Bus service (surface), restore only once it is up, so a
  # restored `ghostty` hands its window to the service instead of starting a second
  # instance. No-op where it isn't enabled.
  systemd.user.services.nirinit.after = [ "app-com.mitchellh.ghostty.service" ];

}
