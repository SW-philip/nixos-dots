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
    ../../home/pinnacle
    inputs.parsly.homeManagerModules.default
  ];

  parsly.enable = true;

  home.pointerCursor.size = lib.mkForce 24;

  # Settings → Sound → Equalizer drives it. Not on surface: a resident DSP
  # process is too much for 8 GB.
  services.easyeffects = {
    enable = true;
    extraPresets.Flat.output = { blocklist = [ ]; plugins_order = [ ]; };
  };

  # Double-clicked .exes go through this entry, so they get the same caps as the
  # Pegasus PC collection (hosts/desktop/pegasus-pc.nix). A self-launching loader
  # opened from Nemo got past those caps on 2026-11-05.
  xdg.desktopEntries.wine = {
    name = "Wine Windows Program Loader";
    exec = "${pkgs.systemd}/bin/systemd-run --user --scope --collect --quiet -p TasksMax=256 -p MemoryMax=12G -p MemorySwapMax=4G wine start /unix %f";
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

  ########################################
  # Keyring auto-unlock
  ########################################
  # greetd's initial_session (hosts/desktop/config.nix) auto-logs prepko into
  # the session without ever going through PAM's password step, so there's no
  # password left for pam_gnome_keyring to hand gnome-keyring-daemon at
  # session-open — the login keyring just sits locked until something
  # prompts for it. Requires the login keyring's password to be blank (set
  # once via Seahorse: Passwords and Keys -> Login -> right-click -> Change
  # Password -> leave the new password fields empty) — this mirrors exactly
  # what pam_gnome_keyring does on a normal password login, just with an
  # empty token instead of a real one.
  systemd.user.services.protonmail-bridge = {
    Unit = {
      Description = "Proton Mail Bridge";
      After = [ "network-online.target" "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.protonmail-bridge}/bin/protonmail-bridge --noninteractive";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  systemd.user.services.gnome-keyring-unlock = {
    Unit = config.lib.session.unit { wayland = false; pinnacle = true; } {
      Description = "Unlock the (blank-password) login keyring for greetd's autologin session";
    };
    Service = {
      Type = "oneshot";
      # systemd feeds this an immediate EOF (empty stdin) instead of a shell
      # redirect — gnome-keyring-daemon --unlock reads the unlock password
      # from stdin, and an empty read is exactly the blank password.
      StandardInput = "null";
      ExecStart = "${pkgs.gnome-keyring}/bin/gnome-keyring-daemon --unlock";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # pasted YouTube URLs carry ? and &, which zsh would glob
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

  home.packages = with pkgs; [
    thunderbird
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
    wineWow64Packages.stable   # 64-bit wine with 32-bit (WoW64) support
    winetricks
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
