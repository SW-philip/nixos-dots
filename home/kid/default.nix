# Kid on Pinnacle (docs/superpowers/specs/2026-12-10-pinnacle-kid-design.md):
# the session layer without base.nix's apps, a locked Firefox, their own apps, and
# Pinnacle with the ways out switched off. Their old niri kiosk (niri.nix,
# dashboard-server.nix, controller-home.nix) is no longer imported.
{ pkgs, lib, ... }:
let
  # eggclock.py reads its rarity table from beside itself
  eggclock = lib.fileset.toSource {
    root = ../waybar/scripts;
    fileset = lib.fileset.unions [ ../waybar/scripts/eggclock.py ../waybar/scripts/eggclock-rarity.json ];
  };
in
{
  imports = [
    ../../profiles/session.nix
    ../pinnacle
    ../gtklock
    ../../profiles/surface-tablet.nix # on-screen keyboard while the cover is off
    ../battery-low-notify.nix # a toast and a chime at 20% and 10%, so they plugs in before it dies
    ../emulation-light
    ./firefox.nix
    ./pad-home.nix
    ./music.nix
  ];

  # session.nix's grown-up units, not started for their: the Bluetooth prober (asks what
  # to show), resource and USB toasts, mug and speaker batteries, Wi-Fi and network
  # polling for rail modules they doesn't have. They stay installed, so
  # `systemctl --user start` still works.
  systemd.user.services = lib.genAttrs [
    "bluetooth-device-probe" "resource-warn" "usb-notify" "waybar-network-watch"
  ] (_: { Install.WantedBy = lib.mkForce [ ]; });
  systemd.user.timers = lib.genAttrs [
    "bluetooth-battery-notify" "ember-mug-poll" "jbl-speaker-poll" "quantum-wifi-rescan"
    "waybar-network-poll"
  ] (_: { Install.WantedBy = lib.mkForce [ ]; });

  pinnacle.pinned = true;
  pinnacle.account = {
    terminal  = false;
    files     = false;
    clipboard = false;
    reload    = false;
    # Horizon's centre: silly show quotes and tips, no Stoics or headlines
    stoic     = false;
    news      = false;
  };
  # Their rail: the eggclock from their dashboard (lore by their), weather, volume, battery.
  pinnacle.feeds = {
    eggclock = {
      exec = "${pkgs.python3}/bin/python3 ${eggclock}/eggclock.py";
      interval = 60;
    };
    sqlch        = null;
    network      = null;
    bluetooth    = null;
    notification = null;
    mug          = null;
    fleet        = null;
  };
  pinnacle.maximized = [ "firefox" ];
  # Horizon lists and launches only these; Pegasus starts the emulators.
  pinnacle.apps = [
    "firefox"
    "tuxpaint"
    "org.kde.krita"
    "org.kde.gcompris"
    "org.pegasus_frontend.Pegasus"
    "org.eggclock.MyEggs"
  ];
  myConfig.clipboardHistory = false;
  # Until their ice-cream theme is restored (phase 4).
  myConfig.themes = [ "indigo-rose" ];

  home.packages = with pkgs; [
    tuxpaint             # drawing for young kids
    krita                # drawing / stylus
    gcompris             # activity suite (ages 2–10)
    (callPackage ../../pkgs/my-eggs { }) # their eggclock's animals and what they say
  ];
  # No terminal, file manager, epiphany or foliate: each was a way around the Firefox
  # allowlist. session.nix carries none of them; base.nix (left out) does.

  # Entries Horizon would list: steam:// and kdeconnect handlers from the system, and
  # session.nix's rofi (its run mode executes any typed command) and editors.
  xdg.dataFile = lib.genAttrs' [
    "rofi"
    "rofi-theme-selector"
    "losslesscut"
    "satty"
    "steam"
    "syncthing-ui"
    "org.kde.kdeconnect.app"
    "org.kde.kdeconnect.sms"
    "org.kde.kdeconnect.nonplasma"
    "org.kde.kdeconnect.handler"
  ] (id: lib.nameValuePair "applications/${id}.desktop" {
    text = "[Desktop Entry]\nType=Application\nName=${id}\nHidden=true\n";
  });

  # Appended to the shared emulation-light retroarch.cfg, hers only. No
  # downloads or netplay; the Settings tab goes too so they can't re-show them.
  xdg.configFile."retroarch/retroarch.cfg".text = lib.mkAfter ''
    menu_show_online_updater = "false"
    menu_show_core_updater = "false"
    content_show_netplay = "false"
    content_show_settings = "false"
  '';
}
