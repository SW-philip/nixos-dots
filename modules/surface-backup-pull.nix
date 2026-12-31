# The desktop's half of the surface's backup (modules/surface-backup-source.nix): fetch its
# snapshots onto the backup disk. Hourly check instead of a goodnight job because the surface is
# asleep most nights at 02:30; it fetches once the newest copy is 20 h old and the surface answers.
# goodnight's backups phase reports copies that get too old.
{ lib, pkgs, inventory, ... }:
let
  sources = { surface-home = "/home"; surface-persist = "/persist"; };
  targetRoot = "/mnt/backup/btrbk";
  host = inventory.surface.ip;
  unit = "btrbk-surface";
  key = "/run/credentials/${unit}.service/host-key";

  # Exit 1 skips the run without failing the unit.
  due = pkgs.writeShellApplication {
    name = "surface-backup-due";
    runtimeInputs = [ pkgs.coreutils pkgs.openssh ];
    text = ''
      stale=0
      for name in ${lib.concatStringsSep " " (lib.attrNames sources)}; do
        newest=""
        for d in "${targetRoot}/$name/$name".*; do [[ -d $d ]] && newest=''${d##*.}; done
        if [[ ! $newest =~ ^([0-9]{8})T([0-9]{2})([0-9]{2})$ ]]; then stale=1; continue; fi
        taken=$(date -d "''${BASH_REMATCH[1]} ''${BASH_REMATCH[2]}:''${BASH_REMATCH[3]}" +%s)
        (( $(date +%s) - taken < 72000 )) || stale=1
      done
      (( stale )) || { echo "copies are fresh"; exit 1; }
      ssh -i ${key} -o BatchMode=yes -o ConnectTimeout=10 btrbk@${host} 'cat /proc/self/mountinfo' >/dev/null \
        || { echo "surface is not answering"; exit 1; }
    '';
  };
in
{
  services.btrbk.instances.surface = {
    onCalendar = "*-*-* *:20:00";
    settings = {
      timestamp_format = "long";
      ssh_identity = key;
      ssh_user = "btrbk";
      snapshot_dir = ".snapshots";
      # the surface prunes its own; this key can't
      snapshot_preserve_min = "all";
      # "latest" and not days: a minimum in days would fetch every hourly snapshot
      target_preserve_min = "latest";
      target_preserve = "14d 8w 6m";
      lockfile = "/var/lib/btrbk/surface.lock";
      volume = lib.mapAttrs' (name: path: lib.nameValuePair "ssh://${host}${path}" {
        subvolume.".".snapshot_name = name;
        target."${targetRoot}/${name}" = { };
      }) sources;
    };
  };

  systemd.services.${unit} = {
    # nofail mount: without it btrbk would fill the root disk
    unitConfig.RequiresMountsFor = "/mnt/backup";
    serviceConfig = {
      # root-only file, handed to the btrbk user for this unit alone
      LoadCredential = "host-key:/persist/etc/ssh/ssh_host_ed25519_key";
      ExecCondition = "${due}/bin/surface-backup-due";
      ExecStartPre = let dirs = lib.concatMapStringsSep " " (n: "${targetRoot}/${n}") (lib.attrNames sources); in [
        "+${pkgs.coreutils}/bin/mkdir -p ${dirs}"
        "+${pkgs.coreutils}/bin/chown btrbk:btrbk ${targetRoot} ${dirs}"
      ];
      # resume = fetch what's missing, take no snapshot
      ExecStart = lib.mkForce "${pkgs.btrbk}/bin/btrbk -c /etc/btrbk/surface.conf --preserve-snapshots resume";
      # Page cache from the send is charged to this cgroup (modules/btrbk.nix).
      MemoryHigh = "4G";
      CPUWeight = 20;
    };
  };

  # The surface can fall asleep mid-copy; without this ssh waits on it for hours.
  programs.ssh.extraConfig = ''
    Match localuser btrbk
      ServerAliveInterval 15
      ServerAliveCountMax 8
  '';
}
