{ pkgs, lib, allThemes, inventory, ... }:
let
  p = allThemes.slate-lavender.palette;
  # Moonlight hard-codes the page background its "starting stream" screen and
  # error dialogs sit on; --replace-fail makes a version bump that moves it break the build.
  moonlight = pkgs.moonlight-qt.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace app/gui/main.qml \
        --replace-fail 'Material.background = "#303030"' 'Material.background = "${p.NIGHT}"'
    '';
  });

  # The desktop host is its Tailscale IP (Sunshine is closed on the LAN); the pairing
  # lives in Moonlight's own config under /home/retro.
  moonlightApp = app: pkgs.writeShellScript "retro-${lib.toLower app}" ''
    export QT_SCALE_FACTOR=2
    export QT_QUICK_CONTROLS_MATERIAL_THEME=Dark
    export QT_QUICK_CONTROLS_MATERIAL_PRIMARY='${p.FADE}'
    export QT_QUICK_CONTROLS_MATERIAL_ACCENT='${p.SUN}'
    export QT_QUICK_CONTROLS_MATERIAL_FOREGROUND='${p.LIGHT}'
    export QT_QUICK_CONTROLS_MATERIAL_BACKGROUND='${p.NIGHT}'
    # Nix's constant file mtimes make Qt's QML disk cache serve stale compiled
    # units after a Moonlight patch or update.
    export QML_DISABLE_DISK_CACHE=1
    exec ${lib.getExe moonlight} stream --quit-after ${inventory.desktop.ip} ${app}
  '';
  pegasus = moonlightApp "Pegasus";
  desktop = moonlightApp "Desktop";
  streamQuit = pkgs.writeShellScript "retro-stream-quit" ''
    exec ${lib.getExe moonlight} quit ${inventory.desktop.ip}
  '';
  # Its own SDL input maps the DualShock 4 (Cross enter, Circle back, PS home,
  # PS held quits), so the menu leaves the pad alone while it runs.
  jellyfin = pkgs.writeShellScript "retro-jellyfin" ''
    # Opened right after boot, its one server check fired before Tailscale was up
    # and never timed out. Wait up to 30 s for the HTTPS port (tailscale serve).
    for _ in $(seq 30); do
      ${pkgs.coreutils}/bin/timeout 1 ${pkgs.bash}/bin/bash -c '</dev/tcp/${inventory.desktop.ip}/443' 2>/dev/null && break
      sleep 1
    done
    # Drawn 1:1 at 1080p its TV layout is sized for a monitor. Its own
    # --scale-factor renders sharp; QT_SCALE_FACTOR=2 left the window blank.
    # 1.5: TV mode already sizes everything for the couch, and 2 on top of it was
    # too big; keep it under 1.92, as item pages show backdrops only at >=1000 CSS px.
    # Its default debug level logs every stick twitch (~12 MB / 10 min).
    exec ${lib.getExe pkgs.jellyfin-desktop} --tv --fullscreen --scale-factor 1.5 --log-level warn
  '';

  # "christmas" dresses the menu like Jellyfin's custom CSS (assets/jellyfin/christmas.css):
  # night sky, a red bar hung with lights, ribboned tiles. null after the holidays.
  season = "christmas";

  # The woff2 Jellyfin's CSS inlines, as a TTF fontconfig can hand to GTK.
  christmasFont = pkgs.runCommand "mountains-of-christmas" {
    nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.fonttools ps.brotli ])) ];
  } ''
    mkdir -p $out/share/fonts/truetype
    python3 -c 'import sys; from fontTools.ttLib import TTFont; f = TTFont(sys.argv[1]); f.flavor = None; f.save(sys.argv[2])' \
      ${../../assets/jellyfin/mountains-of-christmas-700.woff2} $out/share/fonts/truetype/MountainsOfChristmas-Bold.ttf
  '';

  # The string of bulbs hanging off Jellyfin's top bar, at 1.5x.
  lights = pkgs.writeText "retro-lights.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" width="270" height="60">
      <path d="M0 9 Q67.5 39 135 9 T270 9" fill="none" stroke="#224a2c" stroke-width="3"/>
      <g stroke="#111" stroke-width="1.5">
        <ellipse cx="33" cy="33" rx="7.5" ry="12" fill="#ff4646"/>
        <ellipse cx="87" cy="33" rx="7.5" ry="12" fill="#ffd640"/>
        <ellipse cx="168" cy="33" rx="7.5" ry="12" fill="#50c8ff"/>
        <ellipse cx="222" cy="33" rx="7.5" ry="12" fill="#6edc6e"/>
      </g>
    </svg>
  '';

  # A fixed scatter of stars over the night sky.
  stars = pkgs.runCommand "retro-stars.svg" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 - > $out <<'PY'
  import random
  r = random.Random(25)
  dots = "".join(
      f'<circle cx="{r.uniform(0, 1920):.0f}" cy="{r.uniform(0, 1080):.0f}" r="{r.choice((1.5, 2, 2, 2.5, 3))}" opacity="{r.uniform(.45, 1):.2f}"/>'
      for _ in range(160))
  print(f'<svg xmlns="http://www.w3.org/2000/svg" width="1920" height="1080" fill="#fff">{dots}</svg>')
  PY
  '';

  christmasCss = ''
    window {
      background-color: #0a1630;
      background-image:
        url("file://${stars}"),
        linear-gradient(180deg, #0a1630 0%, #10284a 55%, #163a3a 100%);
      background-size: 100% 100%;
    }
    .bar {
      min-height: 56px;
      background-image: linear-gradient(180deg, #5c0a14 0%, #8e1424 100%);
      border-bottom: 8px solid #eef4fc;
    }
    .lights {
      min-height: 60px;
      margin-top: -4px;
      background-image: url("file://${lights}");
      background-repeat: repeat-x;
      background-size: 270px 60px;
    }
    button.tile {
      min-width: 520px;
      min-height: 320px;
      border-radius: 18px;
      border: none;
      outline: none;
      background-image: linear-gradient(180deg, rgba(10, 22, 48, .88), rgba(16, 40, 74, .78));
      /* GTK paints later shadows over earlier ones, the reverse of a browser,
         so the frame lists Jellyfin's rings outermost first. */
      box-shadow:
        0 10px 24px 12px rgba(0, 0, 0, .55),
        0 0 0 12px #c41e2d,
        0 0 0 7px #ffd640,
        0 0 0 5px #1d5a3a;
      transition: box-shadow 150ms;
    }
    button.tile:focus, button.tile:focus-visible {
      box-shadow:
        0 0 34px 16px rgba(255, 214, 64, .55),
        0 0 0 12px #c41e2d,
        0 0 0 9px #fff6e6,
        0 0 0 6px #c41e2d,
        0 0 0 3px #fff6e6;
    }
    .name {
      font-family: "Mountains of Christmas";
      font-size: 110px;
      font-weight: 700;
      color: #fff6e6;
      text-shadow: 3px 3px 0 #7a0c18, 0 0 18px rgba(255, 210, 90, .5);
    }
    .blurb { font-size: 26px; color: #cfe3d4; }
    .status { font-size: 28px; color: #ffd640; min-height: 36px; }
    .hint { font-size: 22px; color: #cfe3d4; }
  '';

  plainCss = ''
    window { background: ${p.NIGHT}; }
    button.tile {
      min-width: 520px;
      min-height: 320px;
      border-radius: 28px;
      border: 4px solid transparent;
      background: ${p.DUSK};
      background-image: none;
      box-shadow: none;
      outline: none;
      transition: background 120ms, border-color 120ms;
    }
    button.tile:focus, button.tile:focus-visible {
      background: ${p.FADE};
      border-color: ${p.SUN};
    }
    .name { font-size: 64px; font-weight: 600; color: ${p.LIGHT}; }
    .blurb { font-size: 26px; color: ${p.HAZE}; }
    .status { font-size: 28px; color: ${p.STAR}; min-height: 36px; }
    .hint { font-size: 22px; color: ${p.HAZE}; }
  '';

  menuCss = pkgs.writeText "retro-menu.css" (if season == "christmas" then christmasCss else plainCss);

  menu = pkgs.stdenvNoCC.mkDerivation {
    pname = "retro-menu";
    version = "1";
    dontUnpack = true;
    nativeBuildInputs = [ pkgs.wrapGAppsHook4 pkgs.gobject-introspection ];
    buildInputs = [ pkgs.gtk4 (pkgs.python3.withPackages (ps: [ ps.pygobject3 ps.evdev ])) ];
    installPhase = ''
      install -Dm755 ${../../scripts/retro-menu.py} $out/bin/retro-menu
      patchShebangs $out/bin
    '';
    preFixup = ''
      gappsWrapperArgs+=(
        --set RETRO_MENU_CSS ${menuCss}
        --set RETRO_PEGASUS ${pegasus}
        --set RETRO_DESKTOP ${desktop}
        --set RETRO_JELLYFIN ${jellyfin}
        --set RETRO_STREAM_QUIT ${streamQuit}
        ${lib.optionalString (season != null) "--set RETRO_MENU_FESTIVE 1"}
      )
    '';
  };

  # A crashed menu just restarts. The loop ends with its sway ($PPID): logind keeps
  # a closed session's processes, and an orphaned loop put a stale menu (old
  # launchers, reading the same pads) on the next session's socket.
  menuLoop = pkgs.writeShellScript "retro-menu-loop" ''
    while kill -0 "$PPID" 2>/dev/null; do ${menu}/bin/retro-menu; sleep 1; done
  '';

  # No bindings at all: nothing on a pad or a stray keyboard can open, move or
  # close a window. Every window is fullscreen, so whichever app is running
  # covers the menu and closing it uncovers the menu.
  swayConfig = pkgs.writeText "retro-sway.conf" ''
    xwayland disable
    swaynag_command -
    default_border none
    default_floating_border none
    focus_follows_mouse no
    seat * hide_cursor 1000
    # The HDMI 1.4 port can't do 4K60 and the TV's preferred mode is 4K30.
    output * mode 1920x1080@60Hz
    for_window [app_id=".*"] fullscreen enable
    exec ${menuLoop}
  '';

  # greetd's PAM session has a minimal PATH, so everything here is by store path.
  session = pkgs.writeShellScript "retro-session" ''
    export LIBVA_DRIVER_NAME=iHD
    export QT_QPA_PLATFORM=wayland
    export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
    export XDG_CURRENT_DESKTOP=sway
    exec ${pkgs.systemd}/bin/systemd-cat -t retro-session ${lib.getExe pkgs.sway} --config ${swayConfig}
  '';
in
{
  # The greeter session is the kiosk itself: greetd runs it as retro with no login
  # and starts it again whenever it exits.
  services.greetd = {
    enable = true;
    settings.default_session = {
      user = "retro";
      command = "${session}";
    };
  };

  # scripts/retro-recover.sh runs it over ssh.
  environment.etc."retro/stream-quit".source = streamQuit;

  fonts.packages = [ (pkgs.callPackage ../../pkgs/josefin-sans.nix { }) ]
    ++ lib.optional (season == "christmas") christmasFont;
  fonts.fontconfig.defaultFonts.sansSerif = [ "Josefin Sans" ];

  hardware.graphics = {
    enable = true;
    extraPackages = [ pkgs.intel-media-driver ];
  };

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    # The Inspiron's card comes up on its analog profile, so Moonlight played
    # through the laptop's own speakers while the TV sat on volume 0. Select the
    # HDMI output (kept the analog input) so the default sink is the TV.
    wireplumber.extraConfig."99-hdmi-profile" = {
      "monitor.alsa.rules" = [{
        matches = [{ "device.name" = "alsa_card.pci-0000_00_1f.3"; }];
        actions.update-props."device.profile" = "output:hdmi-stereo+input:analog-stereo";
      }];
    };
  };
  security.rtkit.enable = true;

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };
}
