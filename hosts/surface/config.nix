{ inputs, config, options, pkgs, lib, inventory, ... }:
{
  ############################################################
  # Imports
  ############################################################
  imports = [
    ../../roles/base.nix
    ../../identities/kid.nix
    ./surface.nix
    inputs.nixos-hardware.nixosModules.microsoft-surface-pro-intel
    ../../roles/wifi-home.nix
    ../../modules/retro-session.nix
    ../../modules/retro-roms/client.nix
    ../../modules/bluetooth-idle-off.nix
    ../../modules/ghost.nix
    ../../modules/ghost-vpn.nix
    ./hardware.nix
    ./boot.nix
    ./features.nix
    ./power.nix
    ./als.nix
    ./gpu-intel.nix
    ./impermanence.nix
    ./services.nix
  ];

  ############################################################
  # Host identity
  ############################################################
  networking.hostName = "SWsurface";
  myConfig = { hiDpi = true; onBattery = true; hasTouch = true; hasBacklight = true; lowMemory = true; };

  ############################################################
  # Secrets (SOPS)
  ############################################################
  # sops basics, prepko's password and protonvpn: roles/base.nix, modules/protonvpn.nix.
  # neededForUsers: decrypted before user creation, since mutableUsers = false.
  # The password hash is unset until `secrets passwd ghost_password_hash`: don't deploy before.
  ghost.passwordFromSops = true;
  ghost.vpn.secretsFile = ../../secrets/surface.yaml;
  ghost.vpn.regions = [ "au" "ca" "ny" "sr" ];
  sops.secrets.kid_password_hash = { sopsFile = ../../secrets/passwords.yaml; neededForUsers = true; };
  users.users.kid.hashedPasswordFile = config.sops.secrets.kid_password_hash.path;

  # Their account is reachable only at the device; prepko's sudo covers remote help.
  services.openssh.settings.DenyUsers = [ "kid" ];
  # Pinnacle only, with the ways out switched off (home/kid).
  greetd.pinnedSessions.kid = "pinnacle";

  # Lets PipeWire's audio thread run realtime; without it, playing a MIDI
  # keyboard live (home/daw.nix) crackles as soon as the CPU is busy.
  security.rtkit.enable = true;

  # Black Diamond advertises both A2DP Source and Sink. With WirePlumber's local
  # A2DP *sink* endpoints registered, the headset opens its own source stream
  # into them and bluez answers our playback connect with EBUSY, leaving the
  # card stuck on `audio-gateway` (a mic, no output sink). Role names are local:
  # keep a2dp_source (play out to headphones), drop a2dp_sink (receive from
  # phones). A per-device rule doesn't work; the endpoints are monitor-wide.
  services.pipewire.wireplumber.extraConfig."99-bt-roles" = {
    "monitor.bluez.properties"."bluez5.roles" = [ "a2dp_source" "hsp_hs" "hfp_hf" ];
  };

  # Built-in analog sinks sit near priority.session 1000; any connected
  # Bluetooth output outranks them so it becomes the default on connect.
  services.pipewire.wireplumber.extraConfig."98-bt-priority" = {
    "monitor.bluez.rules" = [{
      matches = [{ "node.name" = "~bluez_output.*"; }];
      actions.update-props."priority.session" = 3000;
    }];
  };

  ############################################################
  # sixpair — one-time USB pairing tool for PS3 (Sixaxis/DualShock 3)
  # controllers. Run once per controller PER HOST: plug in via USB, run
  # `sixpair`, then the controller pairs over Bluetooth from then on
  # (kernel hid-sony handles it, no extra package needed for that part).
  # A pad already paired to desktop needs this step repeated here.
  #
  # pegasus-frontend — system-wide, not tied to any one user's home-manager
  # profile. The Retro kiosk session (modules/retro-session.nix) execs
  # pegasus-fe by full store path already, so this just makes it available
  # to launch manually from any account's regular session too.
  ############################################################
  environment.systemPackages = [ pkgs.sixpair pkgs.pegasus-frontend ];

  # lock-touch (home/gtklock); without its own PAM file gtklock can't check a password.
  security.pam.services.gtklock = { };

  ############################################################
  # Safe-DNS (Cloudflare for Families) for kid only. System DNS stays
  # Tailscale MagicDNS and its upstreams, none of which filter. Their port-53
  # traffic (v4 and v6) is DNATed by uid; 1.1.1.3 also forces Google
  # SafeSearch via CNAME. DoT (853) is rejected for their, and their Firefox uses
  # locked family DoH. ProtonVPN overrides DNS while connected; the real lock
  # is the Firefox allowlist in home/kid.
  ############################################################
  # nscd resolves hosts under its own uid, so the skuid rule below never saw
  # their lookups. With the hosts cache off glibc resolves in their process.
  # passwd/group stay cached (roles/base.nix explains why nscd stays on).
  services.nscd.config =
    let
      on  = "enable-cache            hosts           yes";
      off = "enable-cache            hosts           no";
      def = options.services.nscd.config.default;
    in
    assert lib.hasInfix on def;
    builtins.replaceStrings [ on ] [ off ] def;
  networking.nftables.enable = true;
  # uniremote finds the TV/Roku by SSDP: multicast M-SEARCH out, unicast replies
  # from udp/1900 back to a random port. conntrack never matches those to the
  # multicast request, so the default input chain drops them.
  networking.firewall.extraInputRules = ''
    iifname "wlp0s20f3" udp sport 1900 accept
  '';
  networking.nftables.tables.clem-safedns = {
    family = "inet";
    content = ''
      chain output {
        type nat hook output priority dstnat; policy accept;
        meta skuid kid meta nfproto ipv4 meta l4proto { tcp, udp } th dport 53 dnat ip to 1.1.1.3:53
        meta skuid kid meta nfproto ipv6 meta l4proto { tcp, udp } th dport 53 dnat ip6 to [2606:4700:4700::1113]:53
      }
      # The system resolver is MagicDNS, so their query was routed via tailscale0 with
      # the tailnet source address; after the dnat it leaves on wifi still carrying
      # it and no reply ever comes back. Rewrite the source to the egress interface.
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        meta skuid kid ip daddr 1.1.1.3 meta l4proto { tcp, udp } th dport 53 masquerade
        meta skuid kid ip6 daddr 2606:4700:4700::1113 meta l4proto { tcp, udp } th dport 53 masquerade
      }
      # DNS-over-TLS can't be redirected like port 53, so refuse it outright.
      chain filter_output {
        type filter hook output priority filter; policy accept;
        meta skuid kid meta l4proto { tcp, udp } th dport 853 reject
      }
    '';
  };
  # Cloudflare can't answer for the tailnet's names, so their apps (FluffyChat ->
  # modules/matrix.nix) find desktop's serve name here, ahead of DNS.
  networking.hosts.${inventory.desktop.ip} = [ "${inventory.desktop.ts}.example.ts.net" ];
  # The build-time `nft -c` runs in a sandbox with no kid account.
  networking.nftables.preCheckRuleset = ''
    sed -i 's/skuid kid/skuid nobody/g' ruleset.conf
  '';

  nix.settings.max-jobs = "auto"; # grade:host-specific
  # distributedBuilds/buildMachines was tried here and abandoned: Lix's
  # machines-file SSH client is libssh2-in-process (confirmed via strace —
  # never spawns a real ssh, never reads known_hosts), so it fails host-key
  # verification and silently falls back to building locally regardless of
  # sshKey/publicHostKey being correct. `nrs` now uses `nixos-rebuild
  # --build-host` instead (profiles/prepko/surface.nix), which uses a real
  # ssh subprocess and just works.

  ############################################################
  # Swap / zram
  ############################################################
  zramSwap.memoryPercent = 100;
  # Kill sooner on sustained pressure: with only zram behind 8 GB, waiting the
  # default 30 s lets the machine thrash first.
  systemd.oomd.settings.OOM.DefaultMemoryPressureDurationSec = "20s";
}
