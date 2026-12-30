# prepko's personal layer, shared by both of his hosts: everything that knows
# his machines, accounts or ~/nixos. profiles/base.nix is the look and the
# apps, and is what the guest account gets, so anything personal lands here.
{ config, lib, pkgs, inputs, inventory, ports, ... }:
let
  pythonEnv = import ../python-env.nix pkgs;

  sqlchYtdlp = pkgs.writeShellScript "yt-dlp-wait" ''
    YT_DLP=${pkgs.yt-dlp}/bin/yt-dlp POPUP_MPV=${pkgs.mpv}/bin/mpv exec ${pkgs.python3}/bin/python3 ${../../scripts/yt-dlp-wait.py} "$@"
  '';
in
{
  imports = [
    ../../home/sqlch-sync.nix
    ../../home/niri-bridge
    ../../home/claude-tidy.nix
    ../../home/tree-sync.nix
    ../../home/theme-sync.nix
    ../../home/fleet-status.nix
    ../../home/lock-sync.nix
    ../../home/whats-new.nix
    ../../home/nixfetch.nix
    ../../home/sync-status.nix
    ../../home/pass-through.nix
    ../../home/quivr.nix
    ../../home/go-librespot.nix
    ../../home/on.nix
    ../../home/tunnel.nix
    ../../home/dnslog.nix
    ../../home/agent-pick.nix
    ../../home/floorp
    ../../home/cardputer
    ../../home/calendar-links.nix
    inputs.sqlch.homeManagerModules.default
  ];

  sqlch.gui.enable = true;
  sqlch.gui.bridgeUrl = "http://127.0.0.1:${toString ports.sqlch-http-bridge}";

  # Real towns lettered onto the weather radar (home/waybar/scripts/weather_radar_mpv.py).
  # Here, not in home/waybar: other accounts get the plain map.
  xdg.configFile."waybar/radar-places.json".text = builtins.toJSON [
    { name = "Intercourse"; lat = 40.0376; lon = -76.1058; dx = -34; dy = 5; }
    { name = "Blue Ball"; lat = 40.1187; lon = -76.0455; dx = -22; dy = -17; }
    { name = "Bald Friar"; lat = 39.7057; lon = -76.2127; dx = -24; dy = 6; }
    { name = "Little Heaven"; lat = 39.0418; lon = -75.4566; dx = 6; dy = -7; }
    { name = "Loveladies"; lat = 39.725; lon = -74.1261; dx = -70; dy = -7; }
    { name = "Cheesequake"; lat = 40.4248; lon = -74.2876; dx = -46; dy = 3; }
  ];

  # Firefox homepage (home/firefox). palette.css beside it is written by the theme engine.
  # Immich lives on desktop; the Surface reaches it over the tailnet.
  xdg.dataFile."startpage/index.html" = {
    text = builtins.replaceStrings [ "@immichUrl@" ]
      [ "http://${if config.myConfig.isDesktop then "localhost" else inventory.desktop.ip}:${toString ports.immich}" ]
      (builtins.readFile ../../home/startpage/index.html);
    force = true;
  };
  home.sessionVariables.CLAUDE_ENV_FILE = "$HOME/.claude/.env";

  systemd.user.services = {
    sqlch-daemon = {
      Unit = {
        Description = "sqlch mpris daemon";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.sqlch}/bin/sqlch daemon";
        EnvironmentFile = "/run/secrets/spotify_env";
        Restart = "on-failure";
        # mpv children (video + ytdl cache) live in this cgroup; 300M OOM-killed
        # the whole unit, window and all, as soon as a video source started.
        MemoryMax = "2G";
        MemorySwapMax = "0";
        Environment = [ "MALLOC_ARENA_MAX=2" "SQLCH_YTDLP=${sqlchYtdlp}" ];
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    sqlch-http-bridge = {
      Unit = {
        Description = "sqlch HTTP bridge for the startpage and fleet peers";
        After = [ "sqlch-daemon.service" "graphical-session.target" ];
        BindsTo = [ "sqlch-daemon.service" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.python3}/bin/python3 ${../../scripts/sqlch-http-bridge.py} ${toString ports.sqlch-http-bridge} ${config.myConfig.self} ${config.myConfig.peer}=${inventory.${config.myConfig.peer}.ip}";
        Restart = "on-failure";
        RestartSec = "3s";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };

  waybar.sqlch.bridgePort = ports.sqlch-http-bridge;

  programs.zsh.shellAliases = {
      lb = "sudo rm -f /boot/EFI/systemd/systemd-bootx64.efi /boot/EFI/BOOT/BOOTX64.EFI && sudo rm -f /boot/EFI/Linux/nixos-*.efi";
      # -e: nh's own lookup can pick the non-setuid sudo in /run/current-system/sw/bin, and
      # activation fails.
      nrs = "{ nh os switch -e /run/wrappers/bin/sudo ${config.home.homeDirectory}/nixos && whats-new; } || sfx error";
      nrb = "nh os boot -e /run/wrappers/bin/sudo ${config.home.homeDirectory}/nixos";
      nrt = "nh os test -e /run/wrappers/bin/sudo ${config.home.homeDirectory}/nixos";
      ship = "~/nixos/scripts/ship.sh";
      secrets = "~/nixos/scripts/secrets.py";
  };

  programs.zsh.initContent =
    # Plain `sops` uses the passphrase-encrypted editor key (scripts/sops-editor-key.sh), so no
    # host key sits in ~. Not SOPS_AGE_KEY_CMD: sops reruns that once per recipient it tries,
    # i.e. a passphrase prompt per recipient. The key reaches only this one sops process.
    (lib.mkAfter ''
      sops() {
        local key
        key=$(${pkgs.age}/bin/age -d "$HOME/.config/sops/age/editor.age") || return
        SOPS_AGE_KEY=$key command sops "$@"
      }
    '');

  programs.ssh = {
    enable = true;
    # Deprecated upstream; the block it adds only restates OpenSSH's own defaults.
    enableDefaultConfig = false;
    # Fleet hosts get the passphrase-free id_fleet (authorized from= our tailnet
    # IPs only, identities/prepko.nix) so overnight jobs run unattended;
    # id_ed25519 carries a passphrase and goes only to GitHub. Both must precede
    # `*`: ssh keeps the first value it sees per option.
    settings = let
      patterns = lib.concatLists (lib.mapAttrsToList
        (name: h: [ name h.ts "${name}.*.ts.net" "${h.ts}.*.ts.net" ] ++ lib.optional (h.ip != null) h.ip) inventory);
    in {
      fleet = lib.hm.dag.entryBefore [ "*" ] {
        header = "Host ${lib.concatStringsSep " " patterns}";
        IdentityFile = "~/.ssh/id_fleet";
        IdentitiesOnly = "yes";
      };
      # Phil's dad's laptop: reachable, but not in inventory.json (fleet jobs would try it).
      # The full name, as bare tailnet names don't resolve reliably (roles/ssh-known-hosts.nix).
      "boone swboone" = lib.hm.dag.entryBefore [ "*" ] {
        HostName = "swboone.example.ts.net";
        IdentityFile = "~/.ssh/id_fleet";
        IdentitiesOnly = "yes";
      };
      "github.com" = lib.hm.dag.entryBefore [ "*" ] {
        IdentityFile = "~/.ssh/id_ed25519";
        IdentitiesOnly = "yes";
      };
      # A lifetime, not "yes": a borrowed session can't reuse a key unlocked hours ago.
      "*".AddKeysToAgent = "1h";
    };
  };

  home.packages = with pkgs; [
    claude-code
    helix            # modal; the scratch editor
    micro            # ctrl-s/ctrl-c notepad feel
    telegram-desktop
    sqlch           # prepko only: it has a YouTube source, so never system-wide
    vespr            # writing page; a star comes out every ten minutes
    snowhush         # weather snow/rain over Pinnacle (home/pinnacle/config/snowhush.lua); noncommercial licence
    (writeShellScriptBin "get-theme" ''
      exec ${pythonEnv}/bin/python3 ~/nixos/scripts/auto-theme.py "$@"
    '')
  ] ++ lib.mapAttrsToList
    (name: script: writeShellScriptBin name ''exec ~/nixos/scripts/${script} "$@"'')
    {
      scrape = "skyscraper-scrape.sh";
      openb64 = "openb64.sh";
      extract-to-backup = "extract-to-backup.sh";
      snowhush-try = "snowhush-try.sh";
    };
}
