# SWboone: a 2011 HP ProBook 6460b (legacy BIOS, 4 GB, spinning disk) given to Phil's dad.
# It lives at someone else's house, so it takes roles/common.nix but not base.nix: no sops,
# no fleet services, nothing of prepko's but an ssh login over the tailnet.
# Built on desktop: nixos-rebuild switch --flake .#boone --target-host prepko@<tailnet ip> --sudo
{ lib, pkgs, ... }:
let
  # labwc starts labwc-session.target itself (home/labwc's autostart); this stops what is
  # left when it exits, so the next login starts clean.
  labwcSession = pkgs.runCommand "labwc-session" { passthru.providedSessions = [ "labwc" ]; } ''
    install -Dm755 ${pkgs.writeShellScript "labwc-session" ''
      # labwc's own default is "labwc:wlroots", which units' ConditionEnvironment can't match.
      export XDG_CURRENT_DESKTOP=labwc XDG_SESSION_TYPE=wayland
      # At a first login home-manager is still writing ~/.config; labwc reads it once.
      [ -e "$HOME/.config/labwc/rc.xml" ] || ${pkgs.systemd}/bin/systemctl --user start home-manager.service
      ${pkgs.systemd}/bin/systemctl --user import-environment PATH XDG_SESSION_ID XDG_SEAT XDG_VTNR
      ${pkgs.systemd}/bin/systemd-cat -t labwc ${pkgs.labwc}/bin/labwc
      ${pkgs.systemd}/bin/systemctl --user stop labwc-session.target graphical-session.target
    ''} $out/bin/labwc-session
    mkdir -p $out/share/wayland-sessions
    printf '%s\n' '[Desktop Entry]' 'Name=Desktop' 'Type=Application' "Exec=$out/bin/labwc-session" \
      'DesktopNames=labwc' > $out/share/wayland-sessions/labwc.desktop
  '';
in
{
  imports = [
    ../../roles/common.nix
    ../../roles/desktop-session.nix
    ../../modules/host-options.nix
    ../../modules/greetd.nix
    ../../modules/plymouth.nix
    ../../modules/fingerprint-vfs471.nix
    ./hardware.nix
  ];

  networking.hostName = "SWboone";
  myConfig = {
    user = "sandburg"; # the greeter's default account
    onBattery = true;
    hasBacklight = true;
    lowMemory = true;
  };

  # ── Boot: no UEFI, so GRUB from the MBR instead of lanzaboote ──
  boot.loader.grub = {
    enable = true;
    device = "/dev/sda";
    configurationLimit = 10;
    # Esc in the first second shows the menu, for an older generation.
    timeoutStyle = "hidden";
    splashImage = null;
  };
  boot.loader.timeout = 1;
  boot.consoleLogLevel = 0;
  boot.kernelParams = [ "quiet" "rd.systemd.show_status=false" "systemd.show_status=false" "rd.udev.log_level=3" ];
  # Half of a 768-line panel, as the default is of a 1080p one.
  boot.plymouth.themePackages = lib.mkForce [ (pkgs.horizn-plymouth.override { size = 384; }) ];
  # Shutdown here takes 1-3 s and the sunset 3.5: systemd-poweroff/-reboot wait for these
  # units to finish starting, so the sleep holds the power until the screen has faded.
  # It runs alongside the rest of shutdown, so only the shortfall is added.
  systemd.services = lib.genAttrs [ "plymouth-poweroff" "plymouth-reboot" ] (_: {
    overrideStrategy = "asDropin";
    serviceConfig.ExecStartPost = [ "${pkgs.coreutils}/bin/sleep 4" ];
  });

  # ── Accounts ──
  # Passwords are set on the machine (mutableUsers), so no hash of his is in this repo.
  users.users.sandburg = {
    isNormalUser = true;
    description = "Sandburg";
    shell = pkgs.bash;
    extraGroups = [ "networkmanager" "video" "audio" "input" "bluetooth" "lp" ];
  };
  # prepko has no password here: key-only ssh, pinned to his tailnet addresses.
  security.sudo.extraRules = [ {
    users = [ "prepko" ];
    commands = [ { command = "ALL"; options = [ "NOPASSWD" ]; } ];
  } ];
  nix.settings.trusted-users = [ "prepko" ];
  programs.zsh.enable = true; # prepko's login shell
  services.openssh.settings.AllowUsers = [ "prepko" ];

  # ── Remote help ──
  services.tailscale.enable = true;
  networking.firewall.checkReversePath = "loose";
  # The tailnet reaches in to fix things; nothing here may open a connection back out to it.
  networking.nftables.enable = true;
  networking.nftables.tables.tailnet-fence = {
    family = "inet";
    content = ''
      chain output {
        type filter hook output priority filter; policy accept;
        oifname "tailscale0" ct state new meta l4proto { tcp, udp } reject
      }
    '';
  };

  # ── Desktop: labwc, configured by home/labwc ──
  greetd.defaultSession = "labwc";
  greetd.hiddenUsers = [ "prepko" ]; # no password, so he can't log in there
  services.displayManager.sessionPackages = [ labwcSession ];
  xdg.portal.wlr.enable = true;
  xdg.portal.config.labwc.default = [ "wlr" "gtk" ];
  security.pam.services.gtklock = { };

  # ── Hardware services ──
  hardware.bluetooth.enable = true;
  hardware.graphics.enable = true;
  services.pipewire = { # grade:host-specific
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    wireplumber.enable = true;
    extraConfig.pipewire."99-no-x11-bell"."context.properties"."module.x11.bell" = false;
  };
  services.power-profiles-daemon.enable = true;
  services.upower.enable = true;
  services.thermald.enable = true;
  services.smartd.enable = true;
  services.printing.enable = true;
  services.gvfs.enable = true;

  zramSwap.memoryPercent = 100;
  # Behind zram, for the day a dozen tabs outgrow 4 GB.
  swapDevices = [ { device = "/swapfile"; size = 4096; priority = 1; } ];

  documentation.enable = false;
  services.journald.settings.Journal.SystemMaxUse = "200M";
  nix.gc = { # grade:host-specific
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # ── Look ──
  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-color-emoji
    nerd-fonts.jetbrains-mono
    nerd-fonts.hack
    nerd-fonts.symbols-only
    eb-garamond
    (callPackage ../../pkgs/josefin-sans.nix { })
  ];
  environment.sessionVariables = {
    NIXOS_OZONE_WL     = "1";
    GDK_BACKEND        = "wayland,x11";
    QT_QPA_PLATFORM    = "wayland;xcb";
    MOZ_ENABLE_WAYLAND = "1";
    GTK_USE_PORTAL     = "1";
  };
  xdg.mime.defaultApplications =
    lib.genAttrs [ "video/mp4" "video/x-matroska" "video/webm" "audio/mpeg" "audio/flac" "audio/ogg" ] (_: "mpv.desktop")
    // lib.genAttrs [ "text/html" "x-scheme-handler/http" "x-scheme-handler/https" "application/pdf" ] (_: "firefox.desktop");

  environment.systemPackages = with pkgs; [ brightnessctl pciutils usbutils smartmontools btop foot.terminfo ];
}
