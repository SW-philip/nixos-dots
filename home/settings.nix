{ config, osConfig, lib, pkgs, allThemes, ... }:
let
  dir = ../scripts/settings;
  only = config.myConfig.themes;
  fingerprint = osConfig.services.fprintd.enable;
  # Rows and sections gate on these words (has_cap in lib.sh, "requires" in sections.json).
  caps = lib.concatStringsSep " " (
    lib.optional config.myConfig.isDesktop "desktop"
    ++ lib.optional config.myConfig.hasTouch "touch"
    ++ lib.optional config.myConfig.hasBacklight "backlight"
    ++ [ (if config.myConfig.idleLock then "idlelock" else "noidlelock") ]
    ++ lib.optional (!config.myConfig.isDesktop) "idleoff"
    ++ lib.optional (only == [ ]) "fullthemes"
    ++ lib.optional config.myConfig.labwc "labwc"
    ++ lib.optional fingerprint "fingerprint"
  );
  # The welcome card offers the same themes as the window.
  windowEnv = {
    SETTINGS_CAPS = caps;
    SETTINGS_THEMES = lib.concatStringsSep " " (if only == [ ] then lib.attrNames (lib.filterAttrs (_: t: !t.private) allThemes) else only);
    SETTINGS_LOCK = "${config.myConfig.lockScreenScript}";
  };
  # Snowcap draws raster images only, and takes Pinnacle down on one it can't load.
  logoPng = variant: pkgs.runCommand "horizn-mark-${variant}.png" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
    rsvg-convert -w 192 -h 192 ${../assets/horizn}/horizn-mark-${variant}.svg -o $out
  '';
  mk = name: file: inputs: pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = inputs;
    runtimeEnv = {
      SETTINGS_LIB = "${dir}/lib.sh";
      SETTINGS_SECTIONS = "${dir}/sections.json";
      SETTINGS_CAPS = caps;
    };
    text = builtins.readFile (dir + "/${file}");
  };
in
{
  home.packages = [
    pkgs.pwvucontrol # the window's Mixer row looks it up on PATH
    # The window (Mod+S); `settings <page>` opens it on one page.
    (pkgs.writeShellApplication {
      name = "settings";
      runtimeInputs = [ pkgs.theme-fade ];
      runtimeEnv = windowEnv;
      text = ''exec ${pkgs.settings-window}/bin/settings-window "$@"'';
    })
    # Default apps, storage and equalizer for the Pinnacle control panel (Mod+S there).
    (pkgs.writeShellApplication {
      name = "settings-data";
      runtimeInputs = [ pkgs.xdg-utils ];
      text = ''exec env PYTHONPATH=${../pkgs/settings-window} ${pkgs.python3}/bin/python3 -m settings_window.cli "$@"'';
    })
    # The welcome card (config/welcome/init.lua in home/pinnacle), a client of the running Pinnacle.
    (pkgs.writeShellApplication {
      name = "horizn-welcome";
      runtimeInputs = [ pkgs.theme-fade pkgs.getent pkgs.coreutils ];
      runtimeEnv = {
        inherit (windowEnv) SETTINGS_THEMES;
        HORIZN_LOGO_LIGHT = "${logoPng "light"}";
        HORIZN_LOGO_DARK  = "${logoPng "dark"}";
      };
      text = ''
        if [ "''${XDG_CURRENT_DESKTOP:-}" != pinnacle ]; then
          echo "horizn-welcome needs a Pinnacle session" >&2
          exit 1
        fi
        HORIZN_NAME=$(getent passwd "$(id -un)" | cut -d: -f5)
        export HORIZN_NAME
        if [ "''${1:-}" = resume ]; then export HORIZN_RESUME=1; fi
        exec pinnacle client -e 'dofile((os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config") .. "/pinnacle/welcome/init.lua")'
      '';
    })
    (mk "settings-quick"     "settings-quick.sh" [ pkgs.jq pkgs.procps ])
    (mk "settings-network"   "network.sh"   [ ])
    (mk "settings-bluetooth" "bluetooth.sh" [ ])
    (mk "settings-audio"     "audio.sh"     [ pkgs.jq pkgs.wireplumber pkgs.pipewire pkgs.pwvucontrol ])
    (mk "settings-display"   "display.sh"   [ pkgs.jq pkgs.kanshi pkgs.brightnessctl ])
    (mk "settings-interface" "interface.sh" [ ])
  ] ++ lib.optional fingerprint (pkgs.writeShellApplication {
    name = "fingerprint-setup";
    runtimeEnv = { SETTINGS_CAPS = caps; };
    text = "exec ${pkgs.settings-window}/bin/fingerprint-setup";
  });

  xdg.desktopEntries."dev.prepko.fingerprint" = lib.mkIf fingerprint {
    name = "Fingerprint";
    genericName = "Sign in with a finger";
    exec = "fingerprint-setup";
    icon = "fingerprint";
    categories = [ "Settings" ];
    settings.Keywords = "finger;swipe;password;login;unlock;";
  };

  # The card's last page says to find it in the launcher.
  xdg.desktopEntries.horizn-welcome = {
    name = "Welcome";
    genericName = "Meet this computer and choose how it looks";
    exec = "horizn-welcome";
    icon = "${../assets/horizn/horizn-mark-light.svg}";
    categories = [ "Utility" ];
    settings.Keywords = "welcome;tour;tutorial;help;learn;";
  };
}
