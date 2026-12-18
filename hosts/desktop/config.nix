{ inputs, config, pkgs, lib, inventory, ports, ... }:
let
  pegasusPc = import ./pegasus-pc.nix { inherit pkgs; };
  pegasusCloud = import ./pegasus-cloud.nix { inherit pkgs; };
in
{
  ############################################################
  # Imports
  ############################################################
  imports = [
    ../../roles/base.nix
    ./desktop.nix
    ../../modules/virt.nix
    ../../modules/tether.nix

    ./hardware.nix
    ./boot.nix
    ./gpu-nvidia.nix

    ./services.nix
    ./iptv.nix
    ../../modules/jellyfin.nix
    ../../modules/jellyfin-whisper.nix
    ../../modules/ersatztv.nix
    ../../modules/iphone.nix
    ../../modules/immich.nix
    ../../modules/usenet.nix
    ../../modules/sunshine.nix
    ../../modules/retro-tiles.nix
    ../../modules/retro-roms/server.nix
    ../../modules/btrbk.nix
    ../../modules/guest.nix
    ../../modules/ghost.nix
    ../../modules/ghost-vpn.nix
    ./myln.nix
    ./impermanence.nix
  ];

  ############################################################
  # Host identity
  ############################################################
  networking.hostName = "SWphil";
  greetd.greeting = "Welcome back, Phil.";

  # The Samsung TV, when it's the greeter's screen.
  greetd.tvOutput = "HDMI-A-1";

  # Auto-login into pinnacle so sunshine.service (graphical-session.target,
  # modules/sunshine.nix) is up for remote streaming after a cold boot. The
  # session starts locked: the flag file makes the autologin-lock
  # user unit (home/session/default.nix) run the lock screen, so unlocking needs the password, locally or over Moonlight. greetd falls back to the greeter
  # (default_session) if the session exits. Surface keeps this off (Kid).
  services.greetd.settings.initial_session = {
    command = "${pkgs.writeShellScript "autologin" ''
      touch "$XDG_RUNTIME_DIR/autologin-lock"
      exec pinnacle-session
    ''}";
    user    = config.myConfig.user;
  };
  # Auto-login skips the password, so the lock screen is what opens the login
  # keyring. Its password has to match the account's.
  security.pam.services.hyprlock.enableGnomeKeyring = true;

  # Local password login on tty2 (Ctrl+Alt+F2), independent of the Sunshine
  # session: log in at the getty, then run `niri-tty`.
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "niri-tty" ''
      [ "$(tty)" = /dev/tty2 ] || { echo "niri-tty: run from the tty2 login (Ctrl+Alt+F2)" >&2; exit 1; }
      exec niri-session
    '')
  ];

  ############################################################
  # Secrets (SOPS)
  ############################################################
  # The password hash is unset until `secrets passwd ghost_password_hash`: don't deploy before.
  ghost.passwordFromSops = true;
  ghost.vpn.secretsFile = ../../secrets/desktop.yaml;
  ghost.vpn.regions = [ "au" "ca" "ny" "sr" ];
  sops = {
    # sops basics, the login password and protonvpn: roles/base.nix, modules/protonvpn.nix
    defaultSopsFile = ../../secrets/shared.yaml;
    # scrape (scripts/skyscraper-scrape.sh) appends this to a throwaway copy
    # of ~/.skyscraper/config.ini for the igdb pass, so the creds never sit
    # in that plain file or in Skyscraper's argv (`-u` would expose them).
    secrets.igdb_client_id = {};
    secrets.igdb_client_secret = {};
    templates."skyscraper-igdb.ini" = {
      owner = config.myConfig.user;
      content = ''
        [igdb]
        userCreds="${config.sops.placeholder.igdb_client_id}:${config.sops.placeholder.igdb_client_secret}"
      '';
    };
    # RetroArch #includes this (home/emulation). The password is its own
    # single-line secret so `secrets add` asks twice: hidden two-line pastes of
    # the whole cfg kept landing with typo'd keys. Gated on the registry entry
    # so the tree evaluates before the secret exists.
    templates."retroarch-cheevos.cfg" = lib.mkIf (config.sops.secrets ? retroachievements_password) {
      owner = config.myConfig.user;
      content = ''
        cheevos_username = "SWphilip"
        cheevos_password = "${config.sops.placeholder.retroachievements_password}"
      '';
    };
  };

  ############################################################
  # Audio — BT headset priority (MAC specific to this machine)
  ############################################################
  services.pipewire.wireplumber.extraConfig."99-bt-headset" = { # grade:host-specific
    "monitor.bluez.rules" = [
      {
        matches = [{ "api.bluez5.address" = "00:00:00:00:00:02"; }];
        actions.update-props = {
          "priority.session" = 3000;
          "priority.driver"  = 3000;
        };
      }
    ];
  };

  # Nothing is plugged into the onboard optical S/PDIF out, but its stock
  # session priority (~736) outranks the NVIDIA HDMI sink (~696), so any time
  # WirePlumber has to auto-pick a sink — TV off at login, or Sunshine
  # exiting a stream with `sink-sunshine-stereo` left as a dangling default —
  # it lands on a port that never drains at 48kHz. RetroArch's synchronous
  # audio driver (and the sync-to-audio path in most standalone emulators)
  # then paces emulation off that dead sink and everything runs at ~half
  # speed with crackling audio. Dolphin is the lone exception; its cubeb
  # backend doesn't gate speed on the audio buffer. Drop the S/PDIF sink
  # below HDMI so the automatic fallback order is BT > HDMI > optical.
  # If a real optical device is ever connected, select it by hand — it
  # won't auto-switch anymore.
  services.pipewire.wireplumber.extraConfig."99-spdif-deprioritise" = { # grade:host-specific
    "monitor.alsa.rules" = [
      {
        matches = [{ "node.name" = "alsa_output.pci-0000_00_1f.3.iec958-stereo"; }];
        actions.update-props = {
          "priority.session" = 100;
          "priority.driver"  = 100;
        };
      }
    ];
  };

  # A wired DualShock 4 is also a sound card (speaker, headphone jack, mic) and
  # outranks the S/PDIF sink above. Off entirely, not deprioritised: WirePlumber
  # keeps past defaults and returns to one whatever its priority. Input is HID,
  # so the pad itself is unaffected.
  services.pipewire.wireplumber.extraConfig."99-ds4-no-audio" = { # grade:host-specific
    "monitor.alsa.rules" = [
      {
        matches = [{ "device.name" = "~alsa_card.usb-Sony_Interactive_Entertainment_Wireless_Controller.*"; }];
        actions.update-props."device.disabled" = true;
      }
    ];
  };


  # Torrents land on the 2.8 TB /srv disk, not the root SSD. /srv is nofail,
  # so wait for it rather than writing into the bare mountpoint.
  services.qbittorrent.serverConfig.BitTorrent.Session = {
    DefaultSavePath = "/srv/torrents";
    TempPath        = "/srv/torrents/.incomplete";
  };
  systemd.services.qbittorrent.unitConfig.RequiresMountsFor = [ "/srv/torrents" ];
  # Headless Chromium that gets Jackett past Cloudflare checks (1337x and
  # friends). Desktop only: too heavy for surface. Runs only alongside Jackett.
  services.flaresolverr = { enable = true; port = ports.flaresolverr; };
  systemd.services.flaresolverr.wantedBy = lib.mkForce [ ];
  systemd.services.jackett.wants = [ "flaresolverr.service" ];
  systemd.services.flaresolverr.partOf = [ "jackett.service" ];
  systemd.tmpfiles.settings.torrents = {
    "/srv/torrents".d             = { mode = "0775"; user = "qbittorrent"; group = "users"; };
    "/srv/torrents/.incomplete".d = { mode = "0775"; user = "qbittorrent"; group = "users"; };
  };

  # Pegasus's PC and cloud collections; emulated systems come from modules/retro-roms/server.nix.
  systemd.tmpfiles.rules =
    # pc isn't a retroSystems entry, so it needs its own `d`: a root-owned
    # /srv/roms/pc (left by a sudo copy) makes tmpfiles refuse the L+ below
    # as an unsafe path transition, and the PC collection silently vanishes.
    [ "d /srv/roms/pc 0755 prepko users -"
         "L+ /srv/roms/pc/metadata.pegasus.txt - - - - ${pegasusPc}"
         "d /srv/roms/cloud 0755 prepko users -" ]
    ++ pegasusCloud;

  # Stalls shutdown like nfs-server does (modules/retro-roms/server.nix).
  systemd.services.nvidia-persistenced.serviceConfig.TimeoutStopSec = 10;

  # Nothing was monitored here, so a runaway under user.slice thrashed 25 GB of
  # swap for 13 minutes until a hard reset. Kills at 80% pressure held 30 s.
  systemd.oomd.enableUserSlices = true;

  networking.nftables.enable = true;

  # ConnectBot 1.9.1 on the G1 (Android 2.2) predates the -etm MACs; mkOptionDefault
  # appends to the NixOS defaults instead of replacing them.
  services.openssh.settings.Macs = lib.mkOptionDefault [ "hmac-sha2-256" ];
  users.users.${config.myConfig.user} = {
    openssh.authorizedKeys.keys = [
      # surface's lock-sync key: can only run `lock-sync recv lock|unlock|gw` (home/lock-sync.nix), no shell/forwarding.
      ''restrict,from="${inventory.surface.ip}",command="/etc/profiles/per-user/prepko/bin/lock-sync recv-ssh" ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY
      ''from="10.0.0.0/24" ssh-ed25519 AAAA-REPLACE-WITH-YOUR-PUBLIC-KEY
    ];
  };

  # Builds the pi host (aarch64): its image and --build-host deploys run
  # aarch64 derivations through qemu-user.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # goodnight runs these instead of their timers (modules/goodnight-jobs.nix); user-side ones in the profile
  goodnight.jobs = {
    btrbk-daily = { every = "day"; stage = "data"; };
    jellyfin-whisper.every = "day";
    myln-diagnose.every = "day";
    "btrfs-scrub@-" = { every = "month"; stage = "long"; timer = "btrfs-scrub@"; };
    "btrfs-scrub@mnt-backup" = { every = "month"; stage = "long"; timer = "btrfs-scrub@"; };
  };

}
