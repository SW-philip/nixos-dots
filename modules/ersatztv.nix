# ErsatzTV (legacy, with the Next streaming engine) as a podman container:
# not packaged in nixpkgs. Web UI is published on localhost only — podman's
# port publishing can bypass the NixOS firewall, so a LAN bind would be open.
# Reach it with `ssh -L 8409:127.0.0.1:8409 desktop` from a tailnet host
# (roles/base.nix lets sshd forward only to this port).
#
# Channels play Sequential playouts generated from ersatztv-lineup.json (edit it
# with `tv schedule`), mounted at /schedules. ErsatzTV's API can't create
# channels or playouts, so each new number needs a one-time UI pass: Channels →
# Add (number, name, nvenc profile), then Playouts → Add → Sequential →
# /schedules/<number>.yaml.
# Who sees a channel is its Jellyfin tag, which each new channel needs by hand:
# kids_place is allowed `Kids` and blocked from `Parents`.
# By time of day (`blocks`): Little Kids (2, `Kids`) is
# Kid's, calm mornings and nights with livelier shows by day; Big Kids
# (23, `Parents`, never `Kids`) is the grown-ups' despite the name.
# Westeros (22) and Drag Race (33), both `Parents`, run in order round the clock.
# Resetting a playout may lose its place, so leave those two alone.
{ config, lib, pkgs, ports, sandbox, ... }:
let

  show = t: ''show_title:"${t}"'';
  shows = lib.concatMapStringsSep " OR " show;
  # ErsatzTV tags Other Videos with every folder in their path
  # (bumpers/kids/crafts/x.mkv → bumpers, kids, crafts). A pool folder is
  # kids/crafts: both tags, on a clip, since films carry Jellyfin's Kids tag too. Loose files only
  # index in an Other Videos library; under a TV library they're skipped.
  folder = t: "(type:other_video AND ${lib.concatMapStringsSep " AND " (p: "tag:${p}") (lib.splitString "/" t)})";
  anyFolder = lib.concatMapStringsSep " OR " folder;

  # The whole schedule: channels, the clip folders in each break pool, and each
  # show's episode count and average minutes. JSON so `tv schedule`, `tv air` and
  # `tv off` (scripts/tv.py) can edit it; a pool takes a folder as kids/crafts or
  # adults/christmas.
  # A channel has `blocks` (see daypartSchedule), or `shows` or a raw search
  # `query` played round the clock. A block with `movie` (a search) opens with one
  # film, then its shows run until the next block; `movieMins` is the usual film,
  # for tv_model.py's preview. `fill` names shows for the end of a block whose own
  # episodes are too long to fit there. `grownups` only stops tv.py putting a
  # mom_and_dad show on a kids' channel. Library 1 is kid_and_henry/movies.
  # A round-the-clock channel's `christmas` names its bumper pools (see christmasDays).
  # Concerts are tagged `concerts` under a library rooted above them, untagged
  # in a library of their own (tags are folders below the root).
  lineup = builtins.fromJSON (builtins.readFile ./ersatztv-lineup.json);
  inherit (lineup) runtime;
  # adults/ clips must never reach a kids' channel, however the lineup was edited
  channels = lib.mapAttrs (n: c:
    let
      used = c.pattern or [ ] ++ lib.optional (c ? padTo) c.padTo.content ++ lib.attrValues (c.christmas or { })
        ++ lib.concatMap (b: b.pattern ++ [ b.pad ]) (c.blocks or [ ]);
      bad = lib.filter (p: lib.any (lib.hasPrefix "adults/") (lineup.clips.${p}.folders or [ ])) used;
    in
    if !(c.grownups or false) && bad != [ ]
    then throw "ersatztv: channel ${n} (${c.name}) is for kids but plays adults/ clips: ${toString bad}"
    else c) lineup.channels;

  # break pools, one item per step. spanish is full episodes (~26 min), so a
  # long break.
  pools = lib.mapAttrs (_: p: anyFolder p.folders) lineup.clips;

  # Average minutes per item (`mins`) and episode counts don't count extras/:
  # ErsatzTV never airs those, and Gravity Falls' 79 shorts made it look
  # 8 minutes long, so Big Kids ran hours late. They only size each
  # block's rounds; a stale number changes how long the top-off clip run
  # before the next block is, nothing else.
  poolMins = lib.mapAttrs (_: p: p.mins) lineup.clips;

  search = key: query: order: { search = ""; inherit key query order; };
  poolsIn = steps: lib.unique (lib.filter (s: s != "main") steps);
  # "main" plays from `main`; a pool step is a postroll, folded into the
  # episode's guide slot
  step = main: s:
    if s == "main" then { count = 1; content = main; }
    else { count = 1; content = s; filler_kind = "postroll"; };
  clock = h: let h' = lib.mod h 24; in
    "${toString (if lib.mod h' 12 == 0 then 12 else lib.mod h' 12)}:00 ${if h' < 12 then "AM" else "PM"}";

  avgMins = names:
    let rs = map (n: runtime.${n}) names;
    in lib.foldl' (a: r: a + r.eps * r.mins) 0.0 rs / lib.foldl' (a: r: a + r.eps) 0 rs;
  # Whole rounds of the pattern that fit the block, then as many of its
  # leading steps as fit the rest, so the pad that tops off to the clock
  # stays short. Slack: a block that overruns starts the next one late.
  fit = b:
    let
      cost = s: if s == "main" then avgMins b.shows else poolMins.${s};
      perRound = lib.foldl' (a: s: a + cost s) 0.0 b.pattern;
      budget = 0.95 * (b.until - b.from) * 60;
      n = builtins.floor (budget / perRound);
      tail = (lib.foldl' (acc: s:
        if acc.full || acc.used + cost s > budget - n * perRound then acc // { full = true; }
        else { used = acc.used + cost s; steps = acc.steps ++ [ s ]; full = false; })
        { used = 0.0; steps = [ ]; full = false; } b.pattern).steps;
    in { inherit n tail; };

  # A block plays `pattern` (episodes are "main", anything else a pool) as many
  # whole rounds as fit, then tops off to `until` with `pad`. Blocks run 6 AM
  # to 6 AM (6 to 30); the last one pads into tomorrow.
  daypartSchedule = blocks: {
    content =
      map (b: search "${b.name}-film" b.movie "shuffle") (lib.filter (b: b ? movie) blocks) ++
      map (b: search "${b.name}-fill" (shows b.fill) "shuffle") (lib.filter (b: b ? fill) blocks) ++
      map (b: search b.name (shows b.shows) (b.order or "shuffle")) blocks
      ++ map (p: search p pools.${p} "shuffle")
        (lib.unique (lib.concatMap (b: poolsIn b.pattern ++ [ b.pad ]) blocks));
    sequence = map (b: { key = "${b.name}-round"; items = map (step b.name) b.pattern; }) blocks;
    # built as if it started at 6 AM today, so a reset lands mid-day in the right block
    reset = [ { wait_until = "6:00 AM"; tomorrow = false; rewind_on_reset = true; } ];
    # `tomorrow` is an NCalc expression, read only once the clock is past the
    # target. A block ending after midnight pads into tomorrow only while it's
    # still evening: one that overran past 6 AM stops instead of padding a
    # whole day (Big Kids aired 24 h of stories on 2026-11-11).
    playout = lib.concatMap (b:
      let
        f = fit b;
        until = { pad_until = clock b.until; tomorrow = if b.until >= 24 then "now > 12" else false; };
        # whole episodes only, skipping up to ten that are too long for the gap
        whole = content: until // { inherit content; stop_before_end = true; discard_attempts = 10; };
      in
      (if b ? movie then [ (step "${b.name}-film" "main") (whole b.name) ]
       else lib.optional (f.n > 0) { sequence = "${b.name}-round"; repeat = f.n; } ++ map (step b.name) f.tail)
      ++ lib.optional (b ? fill) (whole "${b.name}-fill")
      ++ [ (until // { content = b.pad; trim = true; filler_kind = "postroll"; }) ]
    ) blocks ++ [ { repeat = true; } ];
  };

  # Bumpers after everything from 6 PM on Christmas Eve and all Christmas Day. ErsatzTV
  # switches `schedules` only at midnight, so Eve first fills up to 6 PM; past that both
  # pads are no-ops and the repeat loops just the bumper round.
  christmasDays = c: rest:
    let
      round = pool: [ (step "main" "main") (step "main" pool) ] ++ rest ++ [ { repeat = true; } ];
      until6 = { pad_until = "6:00 PM"; tomorrow = false; };
    in [
      { name = "christmas-eve"; start_date = "12-24"; end_date = "12-24";
        playout = [
          (until6 // { content = "main"; stop_before_end = true; discard_attempts = 10; })
          (until6 // { content = "previews"; trim = true; filler_kind = "postroll"; })
        ] ++ round c.christmas.eve; }
      { name = "christmas-day"; start_date = "12-25"; end_date = "12-25"; playout = round c.christmas.day; }
    ];

  plainSchedule = c:
    let
      steps = if c ? pattern then c.pattern else if c ? padTo then [ "main" ] else [ ];
      padStep = lib.optional (c ? padTo) { pad_to_next = c.padTo.mins; content = c.padTo.content; trim = true; filler_kind = "postroll"; };
      used = poolsIn steps ++ lib.optional (c ? padTo) c.padTo.content
        ++ lib.optionals (c ? christmas) [ "previews" c.christmas.eve c.christmas.day ];
    in {
      content = [ (search "main" (c.query or (shows c.shows)) (c.order or "shuffle")) ]
        ++ map (p: search p pools.${p} "shuffle") (lib.unique used);
      playout =
        (if steps != [ ] then map (step "main") steps else [ { all = ""; content = "main"; } ])
        ++ padStep ++ [ { repeat = true; } ];
    } // lib.optionalAttrs (c ? christmas) {
      schedules = christmasDays c (map (step "main") (poolsIn steps) ++ padStep);
    };

  # JSON is YAML. Marker keys (search, all) are "", not null: ErsatzTV maps
  # an empty scalar to null but reads a literal `null` as the string "null".
  # Real files, not linkFarm symlinks: the container can't
  # follow links into /nix/store.
  # ErsatzTV picks an instruction's type from its first key it recognises, and
  # both `repeat` and `sequence` are such keys. toJSON sorts keys, so
  # {repeat = 4; sequence = ...;} would load as a `repeat: <bool>` instruction
  # and fail; the sed moves `sequence` first.
  schedules = pkgs.runCommand "ersatztv-schedules" { } (
    "mkdir $out\n"
    + lib.concatStrings (
      lib.mapAttrsToList (n: c: ''
        sed -E 's/\{"repeat":([0-9]+),"sequence":("[^"]*")\}/{"sequence":\2,"repeat":\1}/g' \
          ${pkgs.writeText "ersatztv-${n}.yaml" (builtins.toJSON (
            if c ? blocks then daypartSchedule c.blocks else plainSchedule c
          ))} > $out/${n}.yaml
      '') channels
    )
  );

  # logos plus wm/<number>.png: each logo in greyscale lifted toward white,
  # for the on-screen bug
  # "christmas" swaps in ersatztv-logos/christmas/ (src/christmas.py) and dresses the
  # guide posters (ersatztv-guide); null after the holidays.
  season = null;
  logos = pkgs.runCommand "ersatztv-logos" { nativeBuildInputs = [ pkgs.imagemagick ]; } (''
    mkdir -p $out/wm
    cp ${./ersatztv-logos}/*.png $out/
    chmod u+w $out/*.png
  '' + lib.optionalString (season != null) ''
    cp ${./ersatztv-logos + "/${season}"}/*.png $out/
  '' + ''
    for f in $out/*.png; do
      magick "$f" -channel RGB -colorspace Gray +level 55%,100% +channel "$out/wm/$(basename "$f")"
    done
  '');

  # Store files are all dated 1970, so http.server's Last-Modified let
  # browsers cache a logo for years and never see a redrawn one. Serve
  # uncacheable, without Last-Modified, ignoring If-Modified-Since.
  logoServer = pkgs.writeText "ersatztv-logo-server.py" ''
    import functools, http.server, sys

    class NoCache(http.server.SimpleHTTPRequestHandler):
        def send_head(self):
            del self.headers["If-Modified-Since"]
            return super().send_head()

        def send_header(self, k, v):
            if k != "Last-Modified":
                super().send_header(k, v)

        def end_headers(self):
            self.send_header("Cache-Control", "no-store")
            super().end_headers()

    port, root = int(sys.argv[1]), sys.argv[2]
    handler = functools.partial(NoCache, directory=root)
    http.server.ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever()
  '';
in
{
  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";
  # CDI spec for the GTX 1660 so the container can use NVENC/NVDEC
  hardware.nvidia-container-toolkit.enable = true;

  virtualisation.oci-containers.containers.ersatztv = {
    image = "ghcr.io/ersatztv/legacy:v26.11.3";
    ports = [ "127.0.0.1:${toString ports.ersatztv}:8409" ];
    environment.TZ = config.time.timeZone;
    volumes = [
      "/var/lib/ersatztv:/config"
      "/srv/Videos/kid_and_henry:/media/kid_and_henry:ro"
      "/srv/Videos/mom_and_dad:/media/mom_and_dad:ro"
      "/srv/Videos/bumpers:/media/bumpers:ro"
      "${schedules}:/schedules:ro"
    ];
    extraOptions = [
      "--tmpfs=/transcode"
      "--device=nvidia.com/gpu=all"
    ];
  };

  # /srv is a nofail mount, so nothing orders the container after it; started
  # first, podman binds the empty mountpoint and ErsatzTV scans an empty library
  systemd.services.podman-ersatztv.unitConfig.RequiresMountsFor = [ "/srv/Videos" ];

  # Off the boot transaction: WantedBy=multi-user.target made graphical.target
  # wait on the HDD mount plus container init, and nothing needs it at login.
  virtualisation.oci-containers.containers.ersatztv.autoStart = false;
  # Its CDI spec is only for this container, but upstream hangs it on
  # multi-user.target and it spends ~5s in `udevadm settle`. Generate it on the
  # container's start instead (also orders the two, which nothing did before).
  systemd.services.nvidia-container-toolkit-cdi-generator.wantedBy = lib.mkForce [ ];
  systemd.services.podman-ersatztv = {
    wants = [ "nvidia-container-toolkit-cdi-generator.service" ];
    after = [ "nvidia-container-toolkit-cdi-generator.service" ];
  };
  systemd.timers.podman-ersatztv = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnBootSec = "30s";
  };

  # Channel logos, served for each channel's External Logo URL:
  # http://localhost:<ersatztv-logos>/<number>.png (1–10 and 21–24 are drawn:
  # src/gen*.py writes src/*.svg, rendered with rsvg-convert). Uploaded logos live in
  # ErsatzTV's artwork cache, and its hourly orphaned-artwork cleanup deleted
  # them twice; an external URL never enters the cache.
  # Watermarks are the exception: ffmpeg runs inside the container, which
  # can't reach this host-local server, so each wm/<number>.png is uploaded
  # as that channel's Custom watermark. Cleanup spares any image a watermark
  # references.
  systemd.services.ersatztv-logos = {
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = sandbox // {
      ExecStart = "${pkgs.python3}/bin/python3 ${logoServer} ${toString ports.ersatztv-logos} ${logos}";
      DynamicUser = true;
      Restart = "on-failure";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
      SystemCallFilter = [ "@system-service" "~@privileged @resources" ];
      IPAddressAllow = "localhost";
      IPAddressDeny = "any";
      UMask = "0077";
    };
  };

  # Jellyfin's XMLTV source: ErsatzTV's guide, with each programme poster
  # redrawn for the season (src/christmas_guide.py); --plain passes it
  # through. Posters are cached by URL, which carries ErsatzTV's artwork version.
  systemd.services.ersatztv-guide = {
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = sandbox // {
      ExecStart = lib.concatStringsSep " " ([
        "${pkgs.python3.withPackages (ps: [ ps.pillow ps.numpy ])}/bin/python3"
        "${./ersatztv-logos/src}/christmas_guide.py"
        (toString ports.ersatztv-guide)
        "http://127.0.0.1:${toString ports.ersatztv}"
        "/var/cache/ersatztv-guide"
      ] ++ lib.optional (season != "christmas") "--plain");
      DynamicUser = true;
      CacheDirectory = "ersatztv-guide";
      Restart = "on-failure";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
      # numpy's OpenBLAS calls mbind (@resources) on import: SIGSYS without it
      SystemCallFilter = [ "@system-service" "~@privileged" ];
      # same podman DNAT as ersatztv-guide-sync below
      IPAddressAllow = [ "localhost" "10.88.0.0/16" ];
      IPAddressDeny = "any";
    };
  };

  # Jellyfin reloads the guide once a day, so a playout reset left it showing
  # stale times until then. This starts its Refresh Guide once ErsatzTV's
  # guide changes and settles. State is lost on reboot; the first run after
  # just takes a new snapshot.
  systemd.services.ersatztv-guide-sync = {
    after = [ "podman-ersatztv.service" "jellyfin.service" ];
    serviceConfig = sandbox // {
      Type = "oneshot";
      ExecStart = "${pkgs.python3}/bin/python3 ${../scripts/ersatztv-guide-sync.py}";
      Environment = [
        "XMLTV_URL=http://127.0.0.1:${toString ports.ersatztv}/iptv/xmltv.xml"
        "JELLYFIN_URL=http://127.0.0.1:${toString ports.jellyfin}"
      ];
      LoadCredential = "jellyfin-key:${config.sops.secrets.jellyfin_api_key.path}";
      DynamicUser = true;
      StateDirectory = "ersatztv-guide-sync";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
      SystemCallFilter = [ "@system-service" "~@privileged @resources" ];
      # podman DNATs 127.0.0.1:<port> to the container before the cgroup egress
      # filter sees it, so localhost alone drops every SYN (connect timeout)
      IPAddressAllow = [ "localhost" "10.88.0.0/16" ];
      IPAddressDeny = "any";
    };
  };
  systemd.timers.ersatztv-guide-sync = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "5min"; OnUnitActiveSec = "5min"; };
  };

  systemd.tmpfiles.rules = [ "d /var/lib/ersatztv 0750 root root -" ];

  environment.persistence."/persist".directories = [
    "/var/lib/ersatztv"
    # podman image store: without it the impermanent root re-pulls every boot
    "/var/lib/containers"
  ];
}
