# Phil's dad on SWboone: the session and its look, a browser, sqlch and a word processor.
# Not base.nix: that is prepko's whole toolbox, too much for 4 GB and a spinning disk.
{ config, lib, pkgs, inputs, osConfig, ... }:
{
  imports = [
    ../session.nix
    ../../home/labwc
    ../../home/gtklock # hyprlock wants a newer OpenGL ES than the HD 3000 has
    ../../home/firefox
    ../../home/battery-low-notify.nix
    ../../home/rummage.nix
    inputs.sqlch.homeManagerModules.default
  ];

  # Not in inventory.json: it isn't a fleet member, just a machine Phil can reach.
  myConfig.nick = osConfig.networking.hostName;
  # His own set (themes/Boone), named after Frightened Rabbit songs: natural tones on darker
  # grounds than the shared themes. This panel shows 64% of sRGB and washes pastels out.
  # Each needs its wallpaper tracked in git (modules/home-options.nix).
  myConfig.themes = [ "old-old-fashioned" "the-woodpile" "keep-yourself-warm" "my-backwards-walk" ];

  # session.nix's 48 suits a high-DPI panel; this one is 1366x768 at scale 1. Posy's images
  # come in 18, 24, 30, 36 and 42: at any other size each app rounds its own way.
  home.pointerCursor.size = lib.mkForce 24;

  # weather.py wants a key: his own goes in ~/.config/waybar/.weather_api_key on the machine.

  # Probes for gadgets he doesn't have, and toasts about load he can't act on. Without
  # keyring-prompter, D-Bus starts gcr's own when a password is wanted: no "requested by"
  # line, and no 30 MB held all day for it.
  systemd.user.services = lib.genAttrs [ "bluetooth-device-probe" "resource-warn" "keyring-prompter" ]
    (_: { Install.WantedBy = lib.mkForce [ ]; }) // {
    sqlch-daemon = {
      Unit = {
        Description = "sqlch mpris daemon";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.sqlch}/bin/sqlch daemon";
        Restart = "on-failure";
        MemoryMax = "1G";
        Environment = [ "MALLOC_ARENA_MAX=2" "SQLCH_YTDLP=${pkgs.yt-dlp}/bin/yt-dlp" "SQLCH_SOURCES=local,youtube,podcasts" ];
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
  waybar.emberMug.enable = false;
  systemd.user.timers.jbl-speaker-poll.Install.WantedBy = lib.mkForce [ ];

  sqlch.gui.enable = true;
  # No Jellyfin: that is Phil's server. No Spotify: it needs keys and a player he hasn't got.
  sqlch.gui.sources = [ "local" "youtube" "podcasts" ];

  # Entries the apps menu would list and he has no use for.
  xdg.dataFile = lib.genAttrs' [
    "btop" "cups" "base" "draw" "math" "footclient" "foot-server" "horizn-welcome"
    "losslesscut" "com.saivert.pwvucontrol" "rofi" "rofi-theme-selector"
  ] (id: lib.nameValuePair "applications/${id}.desktop" {
    text = "[Desktop Entry]\nType=Application\nName=${id}\nHidden=true\n";
  });

  # system-config-printer's tray icon: no tray here, and Python running all day for it.
  xdg.configFile."autostart/print-applet.desktop".text = "[Desktop Entry]\nType=Application\nName=Print queue\nHidden=true\n";

  dconf.settings."org/gnome/desktop/wm/preferences".button-layout = "icon:minimize,maximize,close";

  programs.firefox = {
    # base.nix's homepage is prepko's startpage, which isn't here.
    profiles.default.settings = {
      "browser.startup.homepage" = lib.mkForce "about:home";
      "dom.ipc.processCount" = lib.mkForce 2;
      # The HD 3000 decodes H.264 and nothing newer; without these YouTube sends VP9 or AV1.
      "media.av1.enabled" = false;
      "media.mediasource.vp9.enabled" = false;
      "browser.tabs.inTitlebar" = 0; # labwc's title bar, with a minimize button
    };
    policies.ExtensionSettings."uBlock0@raymondhill.net" = {
      installation_mode = "normal_installed";
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
    };
  };

  programs.mpv = { enable = true; scripts = [ pkgs.mpvScripts.mpris ]; };

  home.packages = with pkgs; [
    sqlch
    libreoffice
    nemo
    foot
    file-roller
    snapshot # the webcam: photos and video
    xviewer
    simple-scan
    wl-clipboard cliphist grim slurp playerctl libnotify jq
  ];
}
