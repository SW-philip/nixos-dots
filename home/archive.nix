{ pkgs, lib, config, osConfig, ... }:
let
  # sops, not literals: make-public.sh's leak gate rejects any gmail address in the tree.
  secret = name: osConfig.sops.secrets.${name}.path;


  icloudpd = pkgs.icloudpd.overridePythonAttrs (old: {
    # HAS_IPV6: protonvpn-* takes the v6 default route but has no v6 address, so every
    # AAAA hangs until it times out.
    postPatch = (old.postPatch or "") + ''
      cat >> src/pyicloud_ipd/session.py <<'EOF'

      import urllib3.util.connection
      urllib3.util.connection.HAS_IPV6 = False
      EOF
    '';
  });

  # Re-runnable: icloudpd skips anything already on disk.
  icloud-pull = pkgs.writeShellApplication {
    name = "icloud-pull";
    runtimeInputs = [ icloudpd ];
    text = ''
      exec icloudpd --username "$(cat ${secret "icloud_apple_id"})" --directory /srv/prepko/Pictures/icloud "$@"
    '';
  };

  # The OAuth token rclone rewrites on refresh stays in rclone.conf, encrypted with a
  # sops-held password; the client id/secret come from sops through env so they never
  # land in that file.
  rcloneEnv = ''
    RCLONE_DRIVE_CLIENT_ID=$(cat ${secret "gdrive_client_id"})
    RCLONE_DRIVE_CLIENT_SECRET=$(cat ${secret "gdrive_client_secret"})
    export RCLONE_DRIVE_CLIENT_ID RCLONE_DRIVE_CLIENT_SECRET
    export RCLONE_PASSWORD_COMMAND="cat ${secret "rclone_config_pass"}"
  '';

  # Google accounts drive-pull archives, by alias: never the address (make-public.sh's leak
  # gate). "main" keeps the remote it was first set up as; the rest are gdrive-<alias>.
  driveAccounts = [ "main" "old" "alt" ];

  # `copy`, never `sync`: deleting from Drive must not touch the local copy, so Drive can
  # be freed after the pull. Each account lands in /srv/prepko/Drive/<alias>/{mine,shared}.
  drive-pull = pkgs.writeShellApplication {
    name = "drive-pull";
    runtimeInputs = with pkgs; [ rclone jq coreutils gnugrep ];
    text = rcloneEnv + ''
      export DRIVE_ACCOUNTS=${lib.escapeShellArg (toString driveAccounts)}
    '' + builtins.readFile ../scripts/drive-pull.sh;
  };

  drive-prune = pkgs.writeShellApplication {
    name = "drive-prune";
    runtimeInputs = with pkgs; [ python3 fzf poppler-utils chafa rclone ];
    text = rcloneEnv + ''exec python3 ${../scripts/drive-prune.py} "$@"'';
  };

  photo-merge = pkgs.writeShellApplication {
    name = "photo-merge";
    runtimeInputs = [
      (pkgs.python3.withPackages (p: with p; [ pillow pillow-heif imagehash ]))
      pkgs.exiftool
      pkgs.fzf
      pkgs.chafa
    ];
    text = ''exec python3 ${../scripts/photo-merge.py} "$@"'';
  };

  takeout-photos = pkgs.writeShellApplication {
    name = "takeout-photos";
    runtimeInputs = with pkgs; [ python3 exiftool gnutar gzip ];
    text = ''exec python3 ${../scripts/takeout-photos.py} "$@"'';
  };

  # Runs nightly and can be started by hand (`systemctl --user start <name>`) so a long
  # pull outlives the terminal; on a dropped connection it resumes, skipping what's
  # already on disk. The start limit stops a restart loop once the login needs a human
  # (fresh 2FA code, revoked token); the unit then fails and goodnight's report quotes the
  # run's last journal lines, so failMsg is logged last.
  nightlyPull = { name, desc, exec, at, failMsg }: {
    services.${name} = {
      Unit = {
        Description = desc;
        StartLimitIntervalSec = 3600;
        StartLimitBurst = 6;
      };
      Service = {
        ExecStart = exec;
        ExecStopPost = "${pkgs.writeShellScript "${name}-hint" ''
          [ "$SERVICE_RESULT" = success ] || echo ${lib.escapeShellArg failMsg}
        ''}";
        Restart = "on-failure";
        RestartSec = 120;
        RestartMode = "direct";
      };
    };
    timers.${name} = {
      Unit.Description = "Nightly: ${desc}";
      Timer = {
        OnCalendar = "*-*-* ${at}";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
in
{
  home.packages = with pkgs; [
    rclone
    icloud-pull drive-pull drive-prune photo-merge takeout-photos digikam darktable czkawka exiftool
  ];

  systemd.user = lib.mkMerge [
    (nightlyPull {
      name = "icloud-pull";
      desc = "Pull the iCloud Photos library to /srv/prepko/Pictures/icloud";
      exec = "${icloud-pull}/bin/icloud-pull --no-progress-bar --log-level info";
      at = "04:00:00";
      failMsg = "Photo pull failed — likely needs a fresh 2FA code: run icloud-pull";
    })
    (nightlyPull {
      name = "drive-pull";
      desc = "Pull Google Drive to /srv/prepko/Drive";
      exec = "${drive-pull}/bin/drive-pull --stats-one-line --stats 10m --stats-log-level NOTICE";
      at = "04:30:00";
      failMsg = "Drive pull failed — journalctl --user -u drive-pull names the account; it may need drive-pull setup <alias>";
    })
  ];
}
