# The scanner behind malware-scan (home/malware-scan.nix). clamd holds about 1.3 GB once loaded, so
# it starts on the first scan, through its socket, instead of at boot.
{ config, lib, sandbox, ... }:
{
  services.clamav = {
    updater.enable = true;
    daemon.enable = true;
    daemon.settings = {
      # The default limits skip anything over 100 MB; 2 GB is the engine's own ceiling. Larger
      # archives go unscanned until they are unpacked.
      MaxFileSize = "2000M";
      MaxScanSize = "2000M";
      # Milliseconds per file. Past the default 2 minutes clamd gives up on a file and calls it
      # clean, and a 276 MB dll takes nearly that long on a busy machine.
      MaxScanTime = 600000;
      MaxThreads = 4;
    };
  };
  systemd.services.clamav-daemon = {
    wantedBy = lib.mkForce [ ];
    # clamdscan passes open files over the socket, so clamd needs no path to what it scans.
    # No MemoryDenyWriteExecute: signature regexes and bytecode can be JIT-compiled.
    serviceConfig = removeAttrs sandbox [ "PrivateTmp" "PrivateDevices" ] // {  # upstream sets those two
      Nice = 10;
      IOSchedulingClass = "idle";
      PrivateUsers = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      IPAddressDeny = "any";
      UMask = "0077";
    };
  };

  goodnight.jobs.clamav-freshclam = { every = "day"; stage = "data"; };

  environment.persistence."/persist".directories = [
    { directory = config.services.clamav.daemon.settings.DatabaseDirectory; user = "clamav"; group = "clamav"; mode = "0755"; }
  ];
}
