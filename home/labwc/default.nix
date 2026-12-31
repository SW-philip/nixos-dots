# A plain floating desktop (labwc) wearing the Pinnacle rail, for an account that wants
# windows with title bars. The host registers the session (hosts/boone/config.nix).
{ config, lib, pkgs, inputs, allThemes, ... }:
let
  togglePkg = import ../toggle.nix { inherit pkgs; };
  toggle = "${togglePkg}/bin/toggle";
  # What the bar, the keys and the desktop menu open: a second click closes it.
  calendar = "${toggle} -w org.gnome.Calendar ${pkgs.gnome-calendar}/bin/gnome-calendar";
  mixer = "${toggle} -w com.saivert.pwvucontrol ${pkgs.pwvucontrol}/bin/pwvucontrol";
  settings = "${toggle} -w dev.prepko.settings settings";
  power = "${toggle} -w dev.prepko.lix-logout ${pkgs.lix-logout}/bin/lix-logout";
  music = "${toggle} sqlch-gui-toggle";

  # A panel in the corner by the logo. nwg-drawer fills the screen less its margins, so they
  # are worked out from the screen.
  menu = "${toggle} ${pkgs.writeShellScript "labwc-apps" ''
    PATH=${lib.makeBinPath (with pkgs; [ jq wlr-randr ])}:$PATH
    edge=$(jq -r '.bar // "left"' "''${XDG_STATE_HOME:-$HOME/.local/state}/labwc-prefs.json" 2>/dev/null)
    read -r right left top bottom < <(wlr-randr --json | jq -r --arg edge "''${edge:-left}" '
      def room(have; want): [(have - want - 8 | floor), 0] | max;
      ($edge == "top" or $edge == "bottom") as $flat
      | first(.[] | select(.enabled)) | .scale as $s | first(.modes[] | select(.current))
      | room(.width / $s - (if $flat then 0 else 52 end); 646) as $x
      | room(.height / $s - (if $flat then 52 else 0 end); 536) as $y
      | [ (if $edge == "right" then 8, $x else $x, 8 end), (if $edge == "bottom" then $y, 8 else 8, $y end) ] | @tsv')
    exec ${pkgs.nwg-drawer}/bin/nwg-drawer -nocats -nofs -closebtn right -c 4 -is 40 -spacing 6 \
      -i Papirus-Dark -term foot -s "$HOME/.config/labwc-rail/drawer.css" \
      -mr "''${right:-8}" -ml "''${left:-8}" -mt "''${top:-8}" -mb "''${bottom:-8}"
  ''}";
  feeds = config.statusFeeds;
  lock = "${config.myConfig.lockScreenScript}";

  wallpapers = pkgs.writeText "labwc-wallpapers.json" (builtins.toJSON
    (lib.genAttrs config.myConfig.themes (s: "${allThemes.${s}.wallpaper}")));

  logos = pkgs.linkFarm "labwc-logos" (map (s: {
    name = "${s}.png";
    path = import ../horizn-mark/logo.nix { t = allThemes.${s}; inherit pkgs; size = 36; };
  }) config.myConfig.themes);

  # sqlch's own icon is black, which vanishes into the rail.
  sqlchIcon = pkgs.runCommand "sqlch-gui.svg" { } ''
    sed 's/fill="#000000"/fill="${allThemes.${lib.head config.myConfig.themes}.palette.SUN}"/' ${inputs.sqlch}/sqlch_gui/assets/sqlch-gui-icon.svg > $out # palette-lint: ok
  '';

  labwcTheme = pkgs.writeShellApplication {
    name = "labwc-theme";
    runtimeInputs = with pkgs; [ coreutils jq procps systemd ];
    text = "export WALLPAPERS=${wallpapers} LOGOS=${logos}\n" + builtins.readFile ./theme.sh;
  };
  # Settings (home/settings.nix) saves choices with this; it writes rc.xml from rcBase.
  labwcPrefs = pkgs.writeShellApplication {
    name = "labwc-prefs";
    runtimeInputs = with pkgs; [ dbus dconf gammastep procps systemd wlr-randr ];
    runtimeEnv = {
      LABWC_RC_BASE = "${rcBase}";
      PYTHONPATH = "${../../pkgs/settings-window}";
    };
    text = ''exec ${pkgs.python3}/bin/python3 -m settings_window.labwc "$@"'';
  };
  themeReload = import ../theme/theme-consumer.nix { inherit lib; } {
    name = "labwc-theme";
    description = "Recolour labwc and its rail after a drmis theme change";
    exec = "${labwcTheme}/bin/labwc-theme";
  };

  # One process runs every feed (rail.py says why); waybar follows the files it writes.
  waybarScripts = "~/.config/waybar/scripts";
  railFeeds = pkgs.writeText "labwc-rail-feeds.json" (builtins.toJSON {
    # The Python ones by script rather than feeds.<name>.exec, whose wrapper would start
    # another interpreter; railPath has what those wrappers put on PATH.
    sqlch = { script = "${../waybar/scripts/waybar-sqlch}"; args = [ "--stream" ]; };
    volume = { script = "${waybarScripts}/volume.py"; args = [ "stream" ]; };
    bluetooth = { script = "${waybarScripts}/bluetooth_status.py"; args = [ "stream" ]; };
    network = {
      script = "${../waybar/scripts/waybar-cache-read}";
      args = [ "--stream" "--compact" "network" "90" (builtins.toJSON { text = "󰖪"; tooltip = "loading…"; class = "unknown"; }) ];
    };
    weather = { cmd = [ feeds.weather.exec ]; inherit (feeds.weather) interval; };
    battery = { cmd = [ feeds.battery.exec ]; inherit (feeds.battery) interval; };
  });
  # The feed scripts and click commands are found by name.
  railPath = "PATH=${lib.makeBinPath (with pkgs; [ python3 bash coreutils gnugrep gnused gawk jq procps util-linux bluez glib pipewire wireplumber systemd ])}:${config.home.profileDirectory}/bin:/run/wrappers/bin:/run/current-system/sw/bin";

  icon = name: feed: {
    exec = "exec ${pkgs.coreutils}/bin/tail -n 1 -F \"$XDG_RUNTIME_DIR/labwc-rail/${name}.json\" 2>/dev/null";
    return-type = "json";
    exec-on-event = false;
    restart-interval = 3;
    justify = "center"; align = 0.5;
    on-click = feed.click or "";
    on-click-right = feed.right or "";
  };

  setVolume = d: "${pkgs.wireplumber}/bin/wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ ${d}";
  sunny = d: "${pkgs.brightnessctl}/bin/brightnessctl -q -n s ${d}";

  # labwc has no command to change workspace, so the arrows press keys no keyboard sends.
  spaceKey = { left = "XF86Launch8"; right = "XF86Launch9"; };
  arrow = glyph: side: {
    format = builtins.fromJSON glyph;
    justify = "center"; align = 0.5;
    tooltip-format = "${if side == "left" then "Previous" else "Next"} workspace";
    on-click = "${pkgs.wtype}/bin/wtype -k ${spaceKey.${side}}";
  };

  rail = edge: let
    flat = edge == "top" || edge == "bottom";
    orientation = if flat then "horizontal" else "vertical";
    # rail.py puts the value under the glyph in text and beside it in alt.
    status = name: feed: icon name feed // lib.optionalAttrs flat { format = "{alt}"; };
  in {
    layer = "top";
    position = edge;
    ${if flat then "height" else "width"} = 52;
    spacing = 0;
    modules-left = [ "custom/apps" "clock" "group/spaces" "wlr/taskbar" ];
    modules-right = [ "custom/sqlch" "group/connect" "custom/weather" "custom/notification" "custom/battery" "custom/settings" "custom/power" ];

    "custom/apps" = { format = " "; # the logo: rail.css
      justify = "center"; align = 0.5; tooltip-format = "Apps"; on-click = menu; };
    clock = {
      format = if flat
        then "<span size='13056' weight='600'>{:%I:%M</span>\n<span size='8448' alpha='49151'>%a %e}</span>"
        else "<span size='13056' weight='600'>{:%I\n%M</span>\n<span size='8448' alpha='49151'>%a\n%e}</span>";
      justify = "center"; align = 0.5;
      tooltip-format = "<tt>{calendar}</tt>";
      on-click = calendar;
    };
    "group/spaces" = { inherit orientation; modules = [ "custom/space-prev" "ext/workspaces" "custom/space-next" ]; };
    "custom/space-prev" = arrow (if flat then ''"\uf053"'' else ''"\uf077"'') "left";
    "custom/space-next" = arrow (if flat then ''"\uf054"'' else ''"\uf078"'') "right";
    "ext/workspaces" = { format = "{name}"; active-only = true; sort-by-id = true; };
    "wlr/taskbar" = {
      format = "{icon}";
      icon-size = 24;
      tooltip-format = "{title}";
      on-click = "minimize-raise";
      on-click-middle = "close";
    };

    "group/connect" = { inherit orientation; modules = [ "custom/network" "custom/bluetooth" "custom/volume" ]; };
    "custom/sqlch" = status "sqlch" feeds.sqlch // { on-click = music; on-scroll-up = feeds.sqlch.scroll_up; on-scroll-down = feeds.sqlch.scroll_down; };
    "custom/network" = status "network" feeds.network // { on-click = "${toggle} ${feeds.network.click}"; on-click-right = ""; };
    "custom/bluetooth" = status "bluetooth" feeds.bluetooth // { on-click = "${toggle} ${feeds.bluetooth.click}"; };
    "custom/volume" = status "volume" feeds.volume // {
      on-click = mixer;
      on-click-right = feeds.volume.click; # mute
      on-scroll-up = setVolume "5%+";
      on-scroll-down = setVolume "5%-";
    };
    # The tooltip already has the forecast; a click opens the radar.
    "custom/weather" = status "weather" feeds.weather // {
      on-click = "${toggle} ${feeds.weather.right}";
      on-click-right = feeds.weather.middle or "";
    };
    "custom/battery" = status "battery" feeds.battery;
    "custom/notification" = config.programs.waybar.settings.surfaceTopBar."custom/notification" // {
      format = "{icon}"; justify = "center"; align = 0.5;
      # The shared click opens the eww panel, which only runs under niri.
      on-click = "${pkgs.swaynotificationcenter}/bin/swaync-client -t -sw";
    };
    "custom/settings" = {
      format = builtins.fromJSON ''"\udb81\udc93"'';
      justify = "center"; align = 0.5;
      tooltip-format = "Settings";
      on-click = settings;
    };
    "custom/power" = {
      format = builtins.fromJSON ''"\udb81\udc25"'';
      justify = "center"; align = 0.5;
      tooltip-format = "Lock, log out, restart or shut down";
      on-click = power;
    };
  };
  railConfigs = pkgs.linkFarm "labwc-rails" (lib.genAttrs' [ "left" "right" "top" "bottom" ] (edge:
    lib.nameValuePair "${edge}.json" (pkgs.writeText "labwc-rail-${edge}.json" (builtins.toJSON (rail edge)))));
  railStart = pkgs.writeShellScript "labwc-rail" ''
    edge=$(${labwcPrefs}/bin/labwc-prefs get bar)
    case $edge in top|bottom) style=flat ;; *) style=style ;; esac
    exec ${pkgs.waybar}/bin/waybar -c ${railConfigs}/$edge.json -s "$HOME/.config/labwc-rail/$style.css"
  '';

  key = k: action: ''<keybind key="${k}">${action}</keybind>'';
  run = cmd: ''<action name="Execute" command="${lib.escapeXML cmd}"/>'';

  rcBase = pkgs.writeText "labwc-rc.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <labwc_config>
      <core><gap>8</gap></core>
      <placement><policy>cascade</policy></placement>
      <theme>
        <cornerRadius>9</cornerRadius>
        <titlebar><layout>icon:iconify,max,close</layout><showTitle>yes</showTitle></titlebar>
        <icon>Papirus-Dark</icon>
        <font place="ActiveWindow"><name>Josefin Sans</name><size>12</size></font>
        <font place="InactiveWindow"><name>Josefin Sans</name><size>12</size></font>
        <font place="MenuItem"><name>Josefin Sans</name><size>12</size></font>
      </theme>
      <desktops><popupTime>400</popupTime><names><name>1</name><name>2</name><name>3</name><name>4</name></names></desktops>
      <libinput><device category="touchpad"><tap>yes</tap><naturalScroll>yes</naturalScroll><disableWhileTyping>yes</disableWhileTyping></device></libinput>
      <magnifier><width>640</width><height>360</height><initScale>2</initScale><increment>0.5</increment></magnifier>
      <keyboard>
        <default/>
        <keybind key="Super_L" onRelease="yes">${run menu}</keybind>
        ${key "W-b" (run "firefox")}
        ${key "W-e" (run "nemo")}
        ${key "W-s" (run music)}
        ${key "W-l" (run lock)}
        ${key "W-i" (run settings)}
        ${key "W-equal" ''<action name="ZoomIn"/>''}
        ${key "W-minus" ''<action name="ZoomOut"/>''}
        ${key "W-Escape" (run power)}
        ${lib.concatMapStringsSep "\n" (n: key "W-${n}" ''<action name="GoToDesktop" to="${n}"/>'') [ "1" "2" "3" "4" ]}
        ${lib.concatMapStringsSep "\n" (d: key spaceKey.${d} ''<action name="GoToDesktop" to="${d}"/>'') [ "left" "right" ]}
        ${key "Print" (run "sh -c 'mkdir -p ~/Pictures && ${pkgs.grim}/bin/grim ~/Pictures/screenshot-$(date +%F-%H%M%S).png'")}
        ${key "XF86_AudioRaiseVolume" (run (setVolume "5%+"))}
        ${key "XF86_AudioLowerVolume" (run (setVolume "5%-"))}
        ${key "XF86_AudioMute" (run "${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")}
        ${key "XF86_MonBrightnessUp" (run (sunny "5%+"))}
        ${key "XF86_MonBrightnessDown" (run (sunny "5%-"))}
        ${key "XF86_AudioPlay" (run "${pkgs.playerctl}/bin/playerctl play-pause")}
      </keyboard>
      <mouse>
        <default/>
        <!-- By default every button opens the menu on the desktop; an empty binding drops it. -->
        <context name="Root">
          <mousebind button="Left" action="Press"/>
          <mousebind button="Middle" action="Press"/>
        </context>
      </mouse>
    </labwc_config>
  '';

  unit = desc: {
    Description = desc;
    After = [ "graphical-session.target" ];
    PartOf = [ "graphical-session.target" ];
    ConditionEnvironment = [ "WAYLAND_DISPLAY" "XDG_CURRENT_DESKTOP=labwc" ];
  };
in
{
  myConfig.labwc = true;
  home.packages = [ labwcTheme labwcPrefs pkgs.wlr-randr togglePkg ];

  # After linkGeneration: rc.xml was a home-manager link once.
  home.activation.labwcPrefs = lib.hm.dag.entryAfter [ "linkGeneration" "dconfSettings" ] ''
    run ${labwcPrefs}/bin/labwc-prefs render
  '';

  # Named for the window's app id, so its title bar gets the icon.
  xdg.desktopEntries."dev.prepko.settings" = {
    name = "Settings";
    genericName = "Text size, pointer, sound, Wi-Fi and more";
    exec = "settings";
    icon = "preferences-system";
    categories = [ "Settings" ];
    settings.Keywords = "accessibility;zoom;bigger;mouse;screen;volume;";
  };

  xdg.dataFile."icons/hicolor/scalable/apps/sqlch-gui.svg".source = lib.mkForce sqlchIcon;

  xdg.configFile = {
    "labwc-rail/style.css".source = ./rail.css;
    "labwc-rail/flat.css".source = ./rail-flat.css;
    "labwc-rail/drawer.css".source = ./drawer.css;
    "labwc/environment".text = ''
      XDG_CURRENT_DESKTOP=labwc
      XCURSOR_THEME=${config.home.pointerCursor.name}
    '';
    "labwc/autostart".text = ''
      ${labwcTheme}/bin/labwc-theme --files
      ${labwcPrefs}/bin/labwc-prefs start
      ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XCURSOR_THEME XCURSOR_SIZE PATH LABWC_PID
      kill -HUP "$LABWC_PID"
      systemctl --user start labwc-session.target
    '';
    "labwc/menu.xml".text = ''
      <?xml version="1.0" encoding="UTF-8"?>
      <openbox_menu>
        <menu id="root-menu" label="">
          <item label="Apps">${run menu}</item>
          <item label="Firefox">${run "firefox"}</item>
          <item label="Files">${run "nemo"}</item>
          <item label="Music">${run music}</item>
          <separator/>
          <item label="Next theme">${run "${config.myConfig.drmisBin} next"}</item>
          <item label="Settings">${run settings}</item>
          <item label="Magnifying glass"><action name="ToggleMagnify"/></item>
          <separator/>
          <item label="Lock">${run lock}</item>
          <item label="Power">${run power}</item>
        </menu>
      </openbox_menu>
    '';
  };

  systemd.user.targets.labwc-session.Unit = {
    Description = "labwc session";
    BindsTo = [ "graphical-session.target" ];
    Wants = [ "graphical-session-pre.target" ];
    After = [ "graphical-session-pre.target" ];
  };

  systemd.user.services = {
    labwc-rail-feeds = {
      Unit = unit "What the rail's icons show";
      Service = {
        Type = "exec"; # the directory exists before waybar's tails look for it
        Environment = [ railPath ];
        RuntimeDirectory = "labwc-rail";
        RuntimeDirectoryPreserve = true;
        ExecStart = "${pkgs.python3}/bin/python3 ${./rail.py} ${railFeeds} %t/labwc-rail";
        Restart = "always";
        RestartSec = 3;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    labwc-rail = {
      Unit = unit "The rail (waybar) under labwc" // {
        After = [ "graphical-session.target" "labwc-rail-feeds.service" ];
        Wants = [ "labwc-rail-feeds.service" ];
      };
      Service = {
        Environment = [ railPath ];
        ExecStart = "${railStart}";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    labwc-wallpaper = {
      Unit = unit "Wallpaper under labwc";
      Service = {
        ExecStart = "${pkgs.swaybg}/bin/swaybg -m fill -i %h/.local/state/labwc-wallpaper";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    # The compositor drops the curve when the client goes, so something has to stay.
    labwc-depth = {
      Unit = unit "Colour depth of the screen under labwc";
      Service = {
        ExecStart = "${labwcPrefs}/bin/labwc-prefs depth";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    # lix-logout ends the session by stopping graphical-session.target; labwc isn't a
    # unit, so this passes the stop on to it.
    labwc-exit = {
      Unit = unit "Close labwc when the session target stops";
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.coreutils}/bin/true";
        ExecStop = "-${pkgs.procps}/bin/pkill -TERM -x labwc";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    drmis-labwc-theme = themeReload.service;
    swaync.Unit.ConditionEnvironment = lib.mkOverride 40 [ "WAYLAND_DISPLAY" "XDG_CURRENT_DESKTOP=labwc" ];
  };
  systemd.user.paths.drmis-labwc-theme = themeReload.path;

  # home/hypridle.nix's list ends the session after 18 idle minutes; here it dims, locks
  # and turns the screen off.
  services.hypridle.settings = lib.mkForce {
    general = {
      lock_cmd = "pidof gtklock || ${lock}";
      before_sleep_cmd = "loginctl lock-session";
      after_sleep_cmd = "${pkgs.wlopm}/bin/wlopm --on '*'";
    };
    listener = [
      { timeout = 300; on-timeout = "${pkgs.brightnessctl}/bin/brightnessctl -s s 10%"; on-resume = "${pkgs.brightnessctl}/bin/brightnessctl -r"; }
      { timeout = 900; on-timeout = "loginctl lock-session"; }
      { timeout = 960; on-timeout = "${pkgs.wlopm}/bin/wlopm --off '*'"; on-resume = "${pkgs.wlopm}/bin/wlopm --on '*'"; }
    ];
  };
}
