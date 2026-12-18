{ config, pkgs, lib, ports, sandbox, ... }:
let
  https = toString ports.tailscale-serve-https;
  ts = "${config.services.tailscale.package}/bin/tailscale";
  transcodes = "${config.services.jellyfin.cacheDir}/transcodes";
in
{
  services.jellyfin = {
    enable = true;
    openFirewall = false;
    dataDir = "/srv/jellyfin/data";

    # GTX 1660 (Turing TU116): NVDEC has no AV1, NVENC has no AV1.
    hardwareAcceleration = {
      enable = true;
      type = "nvenc";
      device = "/dev/nvidia0";
    };
    transcoding = {
      enableHardwareEncoding = true;
      hardwareEncodingCodecs.hevc = true;
      hardwareDecodingCodecs = {
        h264 = true;
        hevc = true;
        hevc10bit = true;
        mpeg2 = true;
        vc1 = true;
        vp8 = true;
        vp9 = true;
      };
    };
    # encoding.xml already exists from the UI; without this the settings above
    # are never written. The old file is kept as encoding.xml.backup-<time>.
    forceEncodingConfig = true;
  };

  users.users.jellyfin.extraGroups = [ "video" "render" "users" ];

  systemd.tmpfiles.rules = [
    "d /srv/jellyfin       0750 jellyfin jellyfin -"
    "d /srv/jellyfin/data  0750 jellyfin jellyfin -"
    # "Save artwork into media folders" + the Nfo saver: ErsatzTV only sees
    # artwork and metadata sitting next to the media, so the guide's
    # thumbnails depend on Jellyfin writing poster.jpg/tvshow.nfo there.
    # The default ACL covers folders added later. The masks are explicit:
    # tmpfiles keeps an existing mask, and the hand-set r-x ones clamp the grant.
    "A+ /srv/Videos - - - - group:jellyfin:rwX,mask::rwX,default:group:jellyfin:rwX,default:mask::rwX"
  ];

  # Transcode segments are ~100G/day of write-once churn; on disk they wore the
  # QLC root SSD and Live TV's shared-stream buffers (8 Mbps, unbounded while a
  # stream stays open) filled it. In RAM a runaway hits the cap and dies alone.
  # Needs "Allow stream sharing" off on the M3U tuner, or every Live TV session
  # buffers here and gets cut off around 2h.
  fileSystems.${transcodes} = {
    device  = "tmpfs";
    fsType  = "tmpfs";
    # tmpfs uid= needs a number and jellyfin's is dynamic. A tmpfiles rule
    # can't own it either: the mount can land after tmpfiles-setup and comes
    # up root:root. mount(8) resolves X-mount.owner names after mounting.
    options = [ "size=8G" "mode=0750" "X-mount.owner=jellyfin" "X-mount.group=jellyfin"
                "nosuid" "nodev" "noexec" ];
  };

  systemd.services.jellyfin = {
    after = lib.mkForce [ "network.target" "srv.mount" ];
    wants = lib.mkForce [ "network.target" ];
    unitConfig.RequiresMountsFor = [ transcodes ];
    # keep retrying indefinitely — /srv may be slow on cold boot (TPM2 unlock)
    startLimitIntervalSec = 0;

    environment = {
      DOTNET_GCHeapHardLimitPercent = "10";
    };

    serviceConfig = {
      ProtectHome = false;
      ReadWritePaths = [ "/srv/Videos" "/srv/jellyfin" ];
      RestartSec = "15s";
      # hardwareAcceleration.device turns on a DeviceAllow allowlist; NVENC also
      # needs the control and UVM nodes, not just the GPU node.
      DeviceAllow = [ "/dev/nvidiactl rw" "/dev/nvidia-uvm rw" "/dev/nvidia-uvm-tools rw" "/dev/nvidia-modeset rw" ];
      # Throttle writes to the spinning /srv disk (by-id: sdX letters aren't stable).
      IOWriteBandwidthMax = "/dev/disk/by-id/ata-ST3000DM008-2DM166_Z505GAGT 20000000";
    };
  };

  # HTTPS for clients (sqlch sends the API key in every request): tailscale
  # terminates TLS with a Let's Encrypt cert for swphil.<tailnet>.ts.net and
  # proxies to jellyfin on loopback. Needs "HTTPS Certificates" enabled in the
  # tailnet admin console (DNS page). Config persists in /var/lib/tailscale.
  # tailscale0 isn't trusted, so without this only desktop itself could connect.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ ports.tailscale-serve-https ];
  systemd.services.jellyfin-tailscale-serve = {
    description = "Serve Jellyfin over HTTPS on the tailnet";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" "jellyfin.service" ];
    wants = [ "tailscaled.service" ];
    serviceConfig = sandbox // {
      # tailscaled is "started" before its backend leaves NoState, which serve rejects at boot.
      # The wait lives in ExecStart, not ExecStartPre, and Type=exec rather than oneshot,
      # so it doesn't hold multi-user.target (and graphical) for ~5s every boot.
      Type = "exec";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/sh -c '${pkgs.coreutils}/bin/timeout 2m ${ts} wait && exec ${ts} serve --bg --https=${https} http://127.0.0.1:${toString ports.jellyfin}'";
      ExecStop = "${ts} serve --https=${https} off";
      Restart = "on-failure";
      RestartSec = "30s";

      # Talks to tailscaled's LocalAPI socket; `tailscale wait` also reads the
      # interface's IPs over netlink and hangs forever without AF_NETLINK. Stays root
      # (no capabilities): the LocalAPI grants serve config by peer uid.
      RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
      IPAddressDeny = "any";
      MemoryDenyWriteExecute = true;
      SystemCallFilter = [ "@system-service" "~@privileged @resources" ];
      UMask = "0077";
    };
  };
}
