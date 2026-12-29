# The gamepad start screen (scripts/retro-menu.py), shared by retro's kiosk and
# desktop's couch session. apps: [{ name, blurb, command, streamed ? false }].
# env: extra RETRO_* variables for the script.
{ pkgs, p }:
rec {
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
    while kill -0 "$PPID" 2>/dev/null; do ${menu}/bin/retro-menu; sleep 1; done
  '';
}
