# ghost's network: its own table and a kill switch, so the ghost uid reaches the internet only
# through a Proton Secure Core WireGuard tunnel (region units: Task 3 additions below).
# Spec: docs/superpowers/specs/2026-12-02-ghost-vpn-design.md
{ config, lib, pkgs, options, ... }:
let
  cfg   = config.ghost.vpn;
  uid   = toString config.users.users.ghost.uid;
  table = uid;  # routing table number = uid, nothing else uses 1101
  ip    = "${pkgs.iproute2}/bin/ip";
  nft   = "${pkgs.nftables}/bin/nft";
  userUnit = "user@${uid}.service";
  # wg-quick adds its two full-tunnel rules with no priority, so the kernel places them just below
  # the lowest existing rule: a rule at 5090 would push them to ~5089/5088, ahead of prepko's
  # 5100/5101 tailnet bypass. 5260 sits after tailscale's mark-only rules (5210/5230/5250) and
  # ahead of its table-52 rule (5270) and main, leaving wg-quick's placement unchanged.
  prio = "5260";
  rmark = "0x1102";  # routing mark: the DNAT reroute carries the mark but not the uid (see ghost-killswitch)
  mark = "0x1101";  # tunnel fwmark; only root can set it, so ghost cannot forge a match

  secretOf = r: "protonvpn_ghost_${config.myConfig.host}_${r}_conf";
  ifaceOf  = r: "ghost-${r}";
  unitOf   = r: "wg-quick-${ifaceOf r}";

  prep = pkgs.writeShellApplication {
    name = "ghost-vpn-prep";
    runtimeInputs = [ pkgs.gawk pkgs.coreutils ];
    text = builtins.readFile ../scripts/ghost-vpn-prep.sh;
  };
  # wg-quick runs on this rewritten copy, never on the secret itself.
  confOf = r: "/run/ghost-vpn/${ifaceOf r}.conf";

  polkitUnits = [ "ghost-killswitch.service" ] ++ map (r: "${unitOf r}.service") cfg.regions;

  # Loaded by its own unit, not networking.nftables.tables: stopping that unit is "all clear",
  # and nftables.service takes the whole firewall with it. `delete table` first makes one
  # `nft -f` an atomic replace, so a reload never opens a gap.
  ruleset = pkgs.writeTextFile {
    name = "ghost-killswitch.nft";
    # Same offline check as networking.nftables.checkRuleset (nftables.nix): nft against lkl.
    checkPhase = ''
      LD_PRELOAD="${pkgs.buildPackages.lklWithFirewall.lib}/lib/liblkl-hijack.so" \
        ${pkgs.buildPackages.nftables}/bin/nft --check --file "$target"
    '';
    text = ''
    table inet ghost-killswitch
    delete table inet ghost-killswitch
    table ip ghost-nat
    delete table ip ghost-nat

    table inet ghost-killswitch {
      chain output {
        type filter hook output priority filter; policy accept;
        meta skuid ${uid} jump ghost
      }
      # Matched positively on the uid: kernel-sent packets (RSTs, ICMP replies, NDP) carry no
      # socket and must not fall into the reject (see guest.nix).
      chain ghost {
        # WireGuard's encrypted outer packets inherit ghost's socket, so the uid match sees them
        # leaving on the real uplink; the tunnel's fwmark (ghost-vpn-prep, root-only to set) passes them.
        meta mark ${mark} accept
        oifname "ghost-*" accept
        ${lib.optionalString (cfg.loopbackPorts != [ ]) ''
        oifname "lo" meta l4proto { tcp, udp } th dport { ${lib.concatMapStringsSep ", " toString cfg.loopbackPorts} } accept
        ''}
        reject
      }
    }

    table ip ghost-nat {
      # The reroute after a DNAT (and after this mark change) forgets the socket's uid, so the
      # uidrange rule can't route those packets; this mark, matched by an ip rule, does.
      chain routemark {
        type route hook output priority mangle; policy accept;
        # Only unmarked packets: the tunnel's outer packets already carry `mark` and must keep it.
        meta skuid ${uid} meta mark 0x0 meta mark set ${rmark}
      }
      chain output {
        type nat hook output priority dstnat; policy accept;
        meta skuid ${uid} meta l4proto { tcp, udp } th dport 53 dnat to ${cfg.dns}
      }
      # The resolver address was picked before the DNAT (source 127.0.0.1 or the LAN address);
      # without this the reply path through the tunnel drops it as a martian.
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        meta skuid ${uid} oifname "ghost-*" masquerade
      }
    }
  '';
  };

  armScript = pkgs.writeShellScript "ghost-killswitch-arm" ''
    ${ip} route replace blackhole default metric 4096 table ${table}
    exec ${nft} -f ${ruleset}
  '';
  disarmScript = pkgs.writeShellScript "ghost-killswitch-disarm" ''
    # ghost-nat stays: "all clear" lifts the block, but ghost's DNS must still reach Proton's resolver.
    ${nft} delete table inet ghost-killswitch || true
    ${ip} route del blackhole default metric 4096 table ${table} || true
  '';
in
{
  options.ghost.vpn = {
    regions = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Regions with a Secure Core wg-quick config in `secretsFile` as protonvpn_ghost_<host>_<region>_conf.
        Empty: ghost has no tunnel and, behind the kill switch, no network at all.
      '';
    };
    defaultRegion = lib.mkOption { type = lib.types.str; default = "au"; };
    secretsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Per-host sops file holding the region configs (a key can't be live on two hosts).";
    };
    dns = lib.mkOption {
      type = lib.types.str;
      default = "10.2.0.1";
      description = "Proton's in-tunnel resolver; ghost's port-53 traffic is DNAT'd here.";
    };
    loopbackPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      description = ''
        Loopback ports ghost may reach (its own Bridge). Everything else local is rejected.
        Ports are host-wide: opening Bridge's port for ghost also exposes prepko's Bridge if it
        uses the same one.
      '';
    };
  };

  config = lib.mkMerge [
    {
      assertions = [{
        assertion = cfg.regions == [ ] || (builtins.elem cfg.defaultRegion cfg.regions && cfg.secretsFile != null);
        message = "ghost.vpn: set secretsFile, and make defaultRegion one of regions (${toString cfg.regions}).";
      }];

      # nscd answers hosts lookups from its own uid, out the uplink: they would bypass both the DNAT
      # and the kill switch. Off, glibc resolves inside ghost's process. mkDefault so surface's
      # identical copy (kid's DNAT has the same problem) takes precedence without
      # concatenating, since the option is `lines`.
      services.nscd.config = lib.mkDefault (
        let
          on  = "enable-cache            hosts           yes";
          off = "enable-cache            hosts           no";
          def = options.services.nscd.config.default;
        in
        assert lib.hasInfix on def;
        builtins.replaceStrings [ on ] [ off ] def
      );

      # Login re-arms the kill switch (wantedBy above); this re-arms it at logout, after an all clear.
      systemd.services.ghost-rearm = {
        description = "Re-arm the ghost kill switch when the ghost session ends";
        wantedBy = [ userUnit ];
        partOf   = [ userUnit ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.coreutils}/bin/true";
          ExecStop  = "-${config.systemd.package}/bin/systemctl --no-block start ghost-killswitch.service";
        };
      };

      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          if (action.id === "org.freedesktop.systemd1.manage-units" &&
              subject.user === "ghost" &&
              ["start", "stop", "restart", "ref"].indexOf(action.lookup("verb")) >= 0 &&
              ${builtins.toJSON polkitUnits}.indexOf(action.lookup("unit")) >= 0) {
            return polkit.Result.YES;
          }
        });
      '';

      systemd.services.ghost-routing = {
        description = "Policy route: ghost's uid gets its own routing table";
        wantedBy    = [ "multi-user.target" userUnit ];
        before      = [ userUnit ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "ghost-routing-up" ''
            set -e
            while ${ip} rule del priority ${prio} 2>/dev/null; do :; done
            while ${ip} -6 rule del priority ${prio} 2>/dev/null; do :; done
            ${ip} rule add uidrange ${uid}-${uid} lookup ${table} priority ${prio}
            ${ip} -6 rule add uidrange ${uid}-${uid} lookup ${table} priority ${prio}
            ${ip} rule add fwmark ${rmark} lookup ${table} priority ${prio}
            ${ip} -6 rule add fwmark ${rmark} lookup ${table} priority ${prio}
            # The tunnel carries no IPv6, so with the kill switch off ("all clear") v6 would fall
            # through to the real uplink while v4 stays in the tunnel. Always dead instead.
            ${ip} -6 route replace blackhole default metric 4096 table ${table}
          '';
          # Rules and the v6 blackhole only: the v4 blackhole is the kill switch's and the tunnel default the region unit's,
          # so restarting this unit must not take a live tunnel offline.
          ExecStop = pkgs.writeShellScript "ghost-routing-down" ''
            while ${ip} rule del priority ${prio} 2>/dev/null; do :; done
            while ${ip} -6 rule del priority ${prio} 2>/dev/null; do :; done
            ${ip} -6 route del blackhole default metric 4096 table ${table} || true
          '';
        };
      };

      # Separate from the kill switch so it only gates the START of the session: a Requires= on
      # the kill switch itself would also stop the session when "all clear" stops it. The gate
      # stays active after that, and fails (blocking login) only if arming failed.
      systemd.services.ghost-killswitch-gate = {
        description = "Refuse the ghost session unless the kill switch armed";
        requiredBy  = [ userUnit ];
        before      = [ userUnit ];
        partOf      = [ userUnit ];
        after       = [ "ghost-killswitch.service" ];
        wants       = [ "ghost-killswitch.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${config.systemd.package}/bin/systemctl is-active --quiet ghost-killswitch.service";
        };
      };

      systemd.services.ghost-killswitch = {
        description = "ghost kill switch: its traffic leaves only through a ghost-* tunnel";
        # Wants, not Requires: stopping the kill switch for "all clear" must not take the session
        # down with it. Boot-time arming and ghost-rearm cover re-arming.
        wantedBy    = [ "multi-user.target" userUnit ];
        before      = [ userUnit ];
        after       = [ "ghost-routing.service" "nftables.service" ];
        wants       = [ "ghost-routing.service" ];
        # An nrs that changes the rules swaps them atomically instead of stop+start.
        reloadIfChanged = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart  = armScript;
          ExecReload = armScript;
          ExecStop   = disarmScript;
        };
      };
    }

    (lib.mkIf (cfg.regions != [ ]) {
      sops.secrets = lib.listToAttrs (map (r: lib.nameValuePair (secretOf r) { sopsFile = cfg.secretsFile; owner = lib.mkForce "root"; }) cfg.regions);

      networking.wg-quick.interfaces = lib.listToAttrs (map (r: lib.nameValuePair (ifaceOf r) {
        configFile = confOf r;
        autostart  = false;
      }) cfg.regions);

      networking.networkmanager.unmanaged = map ifaceOf cfg.regions;

      systemd.tmpfiles.rules = [ "d /run/ghost-vpn 0700 root root -" ];

      systemd.services = lib.listToAttrs (map (r: lib.nameValuePair (unitOf r) {
        # One region at a time: starting another stops this one.
        conflicts = map (o: "${unitOf o}.service") (lib.remove r cfg.regions);
        partOf    = [ userUnit ];
        # Only the default comes up with the session, and before it, so ghost never has a tunnel-less window.
        wantedBy  = lib.optional (r == cfg.defaultRegion) userUnit;
        # Before the session for every region, so a switched-to region stops after ghost's processes at logout.
        before    = [ userUnit ];
        serviceConfig.ExecStartPre = "${prep}/bin/ghost-vpn-prep ${config.sops.secrets.${secretOf r}.path} ${confOf r} ${mark}";
        # wg-quick is Table = off; the table's default route is added here and goes with the interface.
        postStart = ''
          ${ip} route replace default dev ${ifaceOf r} table ${table}
          if ${ip} -6 addr show dev ${ifaceOf r} scope global | ${pkgs.gnugrep}/bin/grep -q inet6; then
            ${ip} -6 route replace default dev ${ifaceOf r} table ${table}
          fi
        '';
        preStop = ''
          ${ip} route del default dev ${ifaceOf r} table ${table} || true
          ${ip} -6 route del default dev ${ifaceOf r} table ${table} || true
        '';
      }) cfg.regions);
    })
  ];
}
