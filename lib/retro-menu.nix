# The gamepad start screen (scripts/retro-menu.py), shared by retro's kiosk and
# desktop's couch session. apps: [{ name, blurb, command, streamed ? false }].
# env: extra RETRO_* variables for the script.
# t: the theme (allThemes.<slug>).
{ pkgs, t }:
let
  p = t.palette;
  # The login and lock screens' scene, the mark high so the tiles sit on the land.
  scene = import ../home/horizn-mark/mark.nix {
    inherit t pkgs;
    height = 1080;
    pictures.menu = "0.40 0.27";
  };
in
rec {
  # Fields and text follow the lock screens' (home/gtklock/style.nix), at couch size.
  plainCss = ''
    window {
      background-color: ${p.NIGHT};
      font-family: "Josefin Sans";
      background-image: url("file://${scene}/menu.png");
      background-size: cover;
      background-position: center;
    }
    .menu { margin-top: 500px; }
    button.tile {
      min-width: 500px;
      min-height: 250px;
      border-radius: 16px;
      border: 2px solid mix(${p.LIGHT}, ${p.NIGHT}, 0.45);
      background-color: ${p.DUSK};
      background-image: none;
      box-shadow: 0 4px 16px alpha(${p.NIGHT}, 0.65);
      outline: none;
      transition: background-color 120ms, border-color 120ms, box-shadow 120ms;
    }
    button.tile:focus, button.tile:focus-visible {
      background-color: ${p.FADE};
      border-color: ${p.SUN};
      box-shadow: 0 0 0 3px ${p.SUN}, 0 0 36px alpha(${p.SUN}, 0.35);
    }
    .name { font-size: 64px; font-weight: 600; color: ${p.LIGHT}; }
    .blurb { font-size: 26px; color: ${p.DAWN}; }
    .status { font-size: 28px; color: ${p.STAR}; min-height: 36px; }
    .hint { font-size: 24px; color: ${p.LIGHT}; }
  '';

  mkMenu = { apps, css ? plainCss, env ? { } }: pkgs.stdenvNoCC.mkDerivation {
    pname = "retro-menu";
    version = "1";
    dontUnpack = true;
    nativeBuildInputs = [ pkgs.wrapGAppsHook4 pkgs.gobject-introspection ];
    buildInputs = [ pkgs.gtk4 (pkgs.python3.withPackages (ps: [ ps.pygobject3 ps.evdev ])) ];
    installPhase = ''
      install -Dm755 ${../scripts/retro-menu.py} $out/bin/retro-menu
      patchShebangs $out/bin
    '';
    preFixup = ''
      gappsWrapperArgs+=(
        --set RETRO_MENU_CSS ${pkgs.writeText "retro-menu.css" css}
        --set RETRO_MENU_APPS ${pkgs.writeText "retro-menu-apps.json" (builtins.toJSON apps)}
        ${pkgs.lib.concatStringsSep " " (pkgs.lib.mapAttrsToList (k: v: "--set ${k} ${pkgs.lib.escapeShellArg v}") env)}
      )
    '';
  };

  # A crashed menu just restarts. The loop ends with its sway ($PPID): logind keeps
  # a closed session's processes, and an orphaned loop put a stale menu (old
  # launchers, reading the same pads) on the next session's socket.
  mkLoop = menu: pkgs.writeShellScript "retro-menu-loop" ''
    while kill -0 "$PPID" 2>/dev/null; do
      # sway aborts when a window maps before it has ever had an output, so with
      # the TV off or on another input the session crashed every two seconds.
      if ${pkgs.sway}/bin/swaymsg -r -t get_outputs | ${pkgs.gnugrep}/bin/grep -q '"active": true'; then
        ${menu}/bin/retro-menu
      fi
      sleep 1
    done
  '';
}
