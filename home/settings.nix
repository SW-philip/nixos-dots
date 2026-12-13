{ config, pkgs, lib, allThemes, ... }:
let
  dir = ../scripts/settings;
  only = config.myConfig.themes;
  # Rows and sections gate on these words (has_cap in lib.sh, "requires" in sections.json).
  caps = lib.concatStringsSep " " (
    lib.optional config.myConfig.isDesktop "desktop"
    ++ lib.optional config.myConfig.hasTouch "touch"
    ++ lib.optional config.myConfig.hasBacklight "backlight"
    ++ [ (if config.myConfig.idleLock then "idlelock" else "noidlelock") ]
    ++ lib.optional (!config.myConfig.isDesktop) "idleoff"
    ++ lib.optional (only == [ ]) "fullthemes"
  );
  # The settings window and the welcome tour read the same rows, so they get the same environment.
  windowEnv = {
    SETTINGS_CAPS = caps;
    SETTINGS_THEMES = lib.concatStringsSep " " (if only == [ ] then lib.attrNames allThemes else only);
    SETTINGS_LOCK = "${config.myConfig.lockScreenScript}";
  };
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
    (pkgs.writeShellApplication {
      name = "hrzn-welcome";
      runtimeInputs = [ pkgs.theme-fade ];
      runtimeEnv = windowEnv // {
        HRZN_LOGO_LIGHT = "${../assets/hrzn/hrzn-mark-light.svg}";
        HRZN_LOGO_DARK  = "${../assets/hrzn/hrzn-mark-dark.svg}";
      };
      text = ''exec ${pkgs.settings-window}/bin/hrzn-welcome "$@"'';
    })
    (mk "settings-quick"     "settings-quick.sh" [ pkgs.jq pkgs.procps ])
    (mk "settings-network"   "network.sh"   [ ])
    (mk "settings-bluetooth" "bluetooth.sh" [ ])
    (mk "settings-audio"     "audio.sh"     [ pkgs.jq pkgs.wireplumber pkgs.pipewire pkgs.pwvucontrol ])
    (mk "settings-display"   "display.sh"   [ pkgs.jq pkgs.kanshi pkgs.brightnessctl ])
    (mk "settings-interface" "interface.sh" [ ])
  ];
}
