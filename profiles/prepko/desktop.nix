{ inputs, pkgs, lib, config, ... }:

{
  imports = [
    ../base.nix
    ./common.nix
    ../../home/openrgb/rgb-moon.nix
    ../../home/openrgb/rgb-reactive.nix
    ../../home/ps-controller-colors.nix
    ../../home/goodnight.nix
    ../../home/empty-dirs.nix
    ../../home/proton-backup.nix
    ../../home/pi-git-mirror.nix
    ../../home/flake-check.nix
    ../../home/reaper.nix
    ../../home/projectm
    ../../home/pegasus
    ../../home/bluetooth-idle-notify.nix
    ../../home/archive.nix
    ../../home/krita-ai.nix
    ../../home/torrent.nix
    ../../home/porchlight.nix
    ../../home/malware-scan.nix
    ../../home/pinnacle
  ];

  home.pointerCursor.size = lib.mkForce 24;

  # Settings → Sound → Equalizer drives it. Not on surface: a resident DSP
  # process is too much for 8 GB.
  services.easyeffects = {
    enable = true;
    extraPresets.Flat.output = { blocklist = [ ]; plugins_order = [ ]; };
  };

  # Double-clicked .exes run in the sandbox (pkgs/wine-box): no home folder, no internet.
  xdg.desktopEntries.wine = {
    name = "Wine Windows Program Loader";
    exec = "${pkgs.wine-box}/bin/wine start /unix %f";
    icon = "wine";
    noDisplay = true;
    startupNotify = true;
    mimeType = [
      "application/vnd.microsoft.portable-executable"
      "application/x-ms-dos-executable"
      "application/x-msi"
      "application/x-ms-shortcut"
      "application/x-bat"
      "application/x-mswinurl"
    ];
  };

  emulation.cheevos = true;

  goodnight.deploy.enable = true;
  goodnight.reboot.enable = true;
  goodnight.jobs = {
    icloud-pull = { every = "day"; stage = "data"; };
    drive-pull = { every = "day"; stage = "data"; };
    pi-git-mirror = { every = "day"; stage = "data"; };
    flake-check.every = "week";
  };

  ########################################
  # Fix nrs alias — hostname SWphil != flake attr desktop.
  # Keeps common.nix's -e /run/wrappers/bin/sudo elevation pin (dropping it
  # reintroduces the non-setuid /run/current-system/sw/bin/sudo activation
  # failure common.nix's comment warns about).
  ########################################
  programs.zsh.shellAliases = {
    nrs = lib.mkForce "{ nh os switch -e /run/wrappers/bin/sudo --hostname desktop ${config.home.homeDirectory}/nixos && whats-new; } || sfx error";
    nrb = lib.mkForce "nh os boot -e /run/wrappers/bin/sudo --hostname desktop ${config.home.homeDirectory}/nixos || sfx error";
    nrt = lib.mkForce "nh os test -e /run/wrappers/bin/sudo --hostname desktop ${config.home.homeDirectory}/nixos || sfx error";
  };

  myConfig.isDesktop = true;

  # Off until the AX210 card is in: connecting to the mug crashes the 33fa:0010
  # dongle off the USB bus, and every other Bluetooth device with it.
  waybar.emberMug.enable = false;

  systemd.user.services.protonmail-bridge = {
    Unit = {
      Description = "Proton Mail Bridge";
      After = [ "network-online.target" "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      # Bridge reads the keyring at startup. While that is still locked, the read
      # opens a password dialog behind hyprlock, and unlocking the screen does not
      # close it. Reading Locked never prompts. Not ExecStartPre: that would hold
      # graphical-session.target, and sunshine with it, until the unlock.
      # One connection for the whole wait: a busctl per poll aborts gnome-keyring about once
      # in a thousand (it answers a property read from a client it has already forgotten).
      ExecStart = pkgs.writeShellScript "protonmail-bridge-unlocked" ''
        ${pkgs.python3.withPackages (ps: [ ps.jeepney ])}/bin/python3 ${../../scripts/keyring-wait.py} || exit
        exec ${pkgs.protonmail-bridge}/bin/protonmail-bridge --noninteractive
      '';
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # greetd's auto-login has no password for pam_gnome_keyring, so the login
  # keyring stays locked until hyprlock's PAM stack opens it
  # (hosts/desktop/config.nix). That needs a daemon listening on
  # $XDG_RUNTIME_DIR/keyring/control before the first unlock. A greeter login
  # starts its own from PAM, hence the condition. Not PartOf the session: the
  # keyring stays open across a compositor restart.
  systemd.user.services.gnome-keyring-daemon = {
    Unit = {
      Description = "GNOME Keyring for the auto-logged-in session";
      Before = [ "graphical-session-pre.target" ];
      ConditionPathExists = "!%t/keyring/control";
    };
    Service = {
      Type = "dbus";
      BusName = "org.freedesktop.secrets";
      ExecStart = "/run/wrappers/bin/gnome-keyring-daemon --foreground --components=secrets --control-directory=%t/keyring";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session-pre.target" ];
  };

  # pasted YouTube URLs carry ? and &, which zsh would glob
  programs.zsh.shellAliases.tv = "noglob tv";
  programs.zsh.shellAliases.tv-add = "noglob tv-add";
  programs.zsh.shellAliases.tv-ads = "noglob tv-ads";
  programs.zsh.shellAliases.tv-show = "noglob tv-show";

  xdg.desktopEntries.karmaviz = {
    name = "KarmaViz";
    genericName = "Music Visualizer";
    exec = "karmaviz";
    icon = "${pkgs.karmaviz}/share/karmaviz/karmaviz_icon.png";
    categories = [ "AudioVideo" "Audio" ];
    actions.mic = { name = "Visualize Microphone"; exec = "karmaviz --mic"; };
  };

  xdg.desktopEntries.tv-gui = {
    name = "TV Blocks";
    genericName = "Set up the TV channels' schedule and breaks";
    exec = "tv-gui";
    icon = "video-television";
    categories = [ "AudioVideo" "TV" ];
  };

  home.packages = with pkgs; [
    thunderbird
    fluffychat       # family chat (modules/matrix.nix)
    karmaviz
    uniremote        # TV/Roku remote; launcher entry from its desktopItem
    protonmail-bridge  # same pkg the user service runs; for --cli / `info`
    geforce-now
    wayland-utils
    ydotool
    vulkan-tools
    mesa-demos
    drm_info
    dig              # bind's dnsutils output; the system bind has no dig
    tor-browser
    inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
    # Standalone Wine for running Windows installers (e.g. FitGirl setup.exe)
    # outside Steam's process reaper, which kills Inno Setup's setup.tmp worker
    # when the bootstrapper exits mid-extraction.
    wine-box         # every wine command and winetricks, sandboxed; `wine --net x.exe` for internet
    (writeShellScriptBin "tv" ''
      exec python3 -I ~/nixos/scripts/tv.py "$@"
    '')
    tv-gui           # `tv gui`: the block editor
    (writeShellScriptBin "tv-add" ''
      exec ~/nixos/scripts/tv-add.sh "$@"
    '')
    (writeShellScriptBin "tv-ads" ''
      exec ~/nixos/scripts/tv-ads.sh "$@"
    '')
    (writeShellScriptBin "tv-show" ''
      exec python3 -I ~/nixos/scripts/tv-show.py "$@"
    '')
    (writeShellScriptBin "proton-sweep" ''
      export PATH=${libsecret}/bin:$PATH
      exec python3 -I ~/nixos/scripts/proton-sweep.py "$@"
    '')
    (writeShellScriptBin "proton-triage" ''
      export PATH=${libsecret}/bin:$PATH
      exec python3 -I ~/nixos/scripts/proton-triage.py "$@"
    '')
  ];
}
