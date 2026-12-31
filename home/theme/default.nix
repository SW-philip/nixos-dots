{ config, lib, pkgs, allThemes, ... }:
let
  l = import ../../themes/layout.nix;

  # myConfig.themes (the guest account) narrows drmis to a fixed set whose main
  # wallpapers are git-tracked, so nothing reads ~/nixos at runtime.
  only       = config.myConfig.themes;
  restricted = only != [ ];
  themes =
    let
      unknown  = lib.filter (s: !(allThemes ? ${s})) only;
      untracked = lib.filter (s: allThemes.${s}.wallpaper == null) only;
    in
    assert lib.assertMsg (unknown == [ ]) "myConfig.themes: unknown theme(s) ${toString unknown}";
    assert lib.assertMsg (untracked == [ ])
      "myConfig.themes: git add -f the main wallpaper-<slug>.png of ${toString untracked}";
    if restricted then lib.getAttrs only allThemes else lib.filterAttrs (_: t: !t.private) allThemes;

  # ── Theme config templates ──

  # ── Extracted theme generators ──
  mkSwayncCss       = import ../niri/swaync/style.nix;
  mkGhosttyConfig   = import ../ghostty/config.nix;
  mkGhosttyRemote   = import ../ghostty/remote.nix;
  mkGhosttyCss      = import ../ghostty/style.nix;
  mkRofiColors      = import ../rofi/colors.nix;
  mkSqueekboardCss  = import ./squeekboard.nix;
  mkLixLogoutCSS    = import ../lix-logout/style.nix;
  mkSettingsCSS     = import ../settings-window/style.nix;
  mkUniremoteCss    = import ../uniremote/style.nix;
  mkZedTheme        = import ../zed/theme.nix;
  mkHyprlock        = import ../hyprlock/config.nix;
  mkGtklockCss      = import ../gtklock/style.nix;
  mkFastfetchConfig = import ../fastfetch/config.nix;
  mkFastfetchLogo   = import ../fastfetch/logo.nix;
  mkNixMark         = import ../nix-mark/mark.nix;
  mkHoriznMark      = import ../horizn-mark/mark.nix;
  mkHoriznLogo      = import ../horizn-mark/logo.nix;

  # ── Utility scripts ──
  # surface (8 GB) keeps the still pit
  s = import ../session/scripts.nix { inherit pkgs lib; animatePit = config.myConfig.isDesktop; };
  mon = import ../../lib/monitors.nix { inherit pkgs; };

  # Mod+B / surface MouseMiddle / TV hamburger — toggles the eww notif-center
  # (notif-center-toggle, installed by home/eww). Script name kept from the
  # swaync days; the binds spawn it by this derivation.
  sidebarToggleBin = pkgs.writeShellScript "swaync-toggle" ''
    exec notif-center-toggle
  '';

  lockScreenBin = config.myConfig.lockScreenScript;

  home = config.home.homeDirectory;

  # Bars are dark in both modes: a light theme's rail, popovers and tmux bar wear its
  # dark partner. These two were fitted by hand with pale bars and keep them.
  paleBars = [ "kid" "axolotl-light" ];
  shellOf = t:
    let partner = allThemes.${t.palette.PAIR or ""} or t;
    in if t.isLight && !partner.isLight && !(lib.elem t.slug paleBars) then partner else t;

  # ── Per-theme derivations — generated from allThemes ──
  themeConfigs = lib.mapAttrs (slug: t:
    let
      wallpaperFallback = if restricted then t.wallpaper
                          else if t.isLight then "${home}/Images/rothkos_dawn_tall.png"
                          else "${home}/Images/rothkos_moon_tall.png";
      # wallpaper-*.png files are gitignored so builtins.readDir never sees them;
      # record the live FS dir so apply-theme can find them at runtime instead.
      wallpaperLiveDir  = if restricted then t.dir
                          else "${home}/nixos/themes/${t.family}/${builtins.baseNameOf t.dir}";
      # pandora config still needs a path baked in — use fallback since PNGs aren't in store
      pandoraWallpaper  = wallpaperFallback;
    in {
      swayncCss      = pkgs.writeText "swaync-style-${slug}.css"        (mkSwayncCss     { p = t.palette; inherit l; });
      # runCommand, not writeText: emit_colors.py does CIE76 ΔE math to pick the bar
      # colours per theme (a fixed accent pair goes invisible where harmonize_accents collapses them).
      ewwScss        = pkgs.runCommand "eww-colors-${slug}.scss" { } ''
        cp ${../eww/emit_colors.py} emit_colors.py
        cp ${../../scripts/theme_lib/colormath.py} colormath.py
        ${pkgs.python3}/bin/python3 emit_colors.py \
          "${t.palette.DUSK}" "${t.palette.LIGHT}" "${t.palette.HAZE}" "${t.palette.DAWN}" \
          "${t.palette.GLOAM}" "${t.palette.METEOR}" "${t.palette.MOON}" "${t.palette.AURORA}" \
          "${t.palette.SPOT}" "${t.palette.STAR}" "${t.palette.FLARE}" "${t.palette.SUN}" \
          "${t.palette.UMBRA_RGB}" "${t.palette.FADE}" "${t.palette.UMBRA_A_DROP}" > $out
      '';
      niriKdl        = pkgs.writeText "niri-config-${slug}.kdl"         (import ../niri/config.kdl.nix { p = t.palette; inherit l mon; cursorSize = if config.myConfig.hiDpi then 48 else 24; isDesktop = config.myConfig.isDesktop; hasTouch = config.myConfig.hasTouch; toggleOskBin = "${s.toggleOsk}/bin/toggle-osk"; launcherBin = "${s.launcher}/bin/launcher"; workspaceStepBin = "${s.workspaceStep}/bin/niri-workspace-step"; inherit sidebarToggleBin lockScreenBin; });
      waybarCss      = pkgs.writeText "waybar-style-${slug}.css"        (import ../waybar/style.nix { p = t.palette; inherit l; });
      waybarSh       = pkgs.writeText "waybar-palette-${slug}.sh"       t.shContent;
      nemoCss        = pkgs.writeText "nemo-gtk3-${slug}.css"           (import ../nemo/gtk3.css.nix t.palette);
      libadwaitaCss  = pkgs.writeText "libadwaita-gtk4-${slug}.css"     (import ../libadwaita/gtk4.css.nix t.palette);
      squeekboardCss = pkgs.writeText "squeekboard-gtk-${slug}.css"     (mkSqueekboardCss { p = t.palette; });
      rofiColors     = pkgs.writeText "rofi-colors-${slug}.rasi"        (mkRofiColors    { p = t.palette; inherit lib; });
      pinnacleLua    = pkgs.writeText "pinnacle-palette-${slug}.lua"    (import ../pinnacle/palette.lua.nix { p = (shellOf t).palette; desk = t.palette; inherit lib; logo = mkHoriznLogo { t = shellOf t; inherit pkgs; size = 72; }; });
      lixLogoutCss   = pkgs.writeText "lix-logout-style-${slug}.css"    (mkLixLogoutCSS  { p = t.palette; inherit l; });
      settingsCss    = pkgs.writeText "settings-window-style-${slug}.css" (mkSettingsCSS { p = t.palette; inherit l; });
      uniremoteCss   = pkgs.writeText "uniremote-style-${slug}.css"     (mkUniremoteCss  { p = t.palette; });
      ghostty        = pkgs.writeText "ghostty-config-${slug}"          (mkGhosttyConfig { p = t.palette; });
      ghosttyRemote  = pkgs.writeText "ghostty-remote-${slug}"          (mkGhosttyRemote { p = t.palette; });
      ghosttyCss     = pkgs.writeText "ghostty-gtk-${slug}.css"         (mkGhosttyCss    { p = t.palette; });
      tmuxTheme      = pkgs.writeText "tmux-theme-${slug}.conf"         (import ../tmux/theme.nix { p = (shellOf t).palette; });
      digikamColors  = pkgs.writeText "digikam-${slug}.colors"          (import ../digikam/colors.nix { p = t.palette; });
      hyprlockConf   = pkgs.writeText "hyprlock-${slug}.conf"           (mkHyprlock      { p = t.palette; inherit l config lib; lockInfo = lib.getExe pkgs.lock-info; });
      gtklockCss     = pkgs.writeText "gtklock-${slug}.css"             (mkGtklockCss    { p = t.palette; home = config.home.homeDirectory; });
      firefoxCss     = pkgs.writeText "firefox-chrome-${slug}.css"      (import ../firefox/userChrome.css.nix  t.palette);
      userContentCss = pkgs.writeText "firefox-content-${slug}.css"     (import ../firefox/userContent.css.nix t.palette);
      floorpCss      = pkgs.writeText "floorp-chrome-${slug}.css"       (import ../floorp/userChrome.css.nix   t.palette);
      pandora        = pkgs.writeText "pandora-${slug}.kdl"             (mkPandoraCfg pandoraWallpaper);
      inherit wallpaperFallback wallpaperLiveDir;
      fastfetchLogo   = mkFastfetchLogo   { inherit t pkgs lib; };
      nixMark         = mkNixMark        { inherit t pkgs lib; };
      horiznMark      = mkHoriznMark     { inherit t pkgs; height = if config.myConfig.hiDpi then 1824 else 1080; };
      fastfetchConfig = pkgs.writeText "fastfetch-config-${slug}.jsonc" (mkFastfetchConfig { inherit t config pkgs; });
      fastfetchConfigSsh = pkgs.writeText "fastfetch-config-ssh-${slug}.jsonc" (mkFastfetchConfig { inherit t config pkgs; ssh = true; });
      zedTheme        = pkgs.writeText "zed-theme-${slug}.json"         (builtins.toJSON (mkZedTheme { inherit t; }));
      startpageCss   = pkgs.writeText "startpage-palette-${slug}.css" (import ../startpage/palette.css.nix t.palette);
      fluffychatJson = pkgs.writeText "fluffychat-drmis-${slug}.json"  (import ../fluffychat/palette.nix { inherit t; });
      isLight         = t.isLight;
      pair            = t.palette.PAIR or null;
    }
  ) themes;

  # pandora matches connector names only, and either desktop monitor can sit on
  # any DP port (lib/monitors.nix); both get the same settings.
  mkPandoraCfg = wallpaper:
    if config.myConfig.isDesktop then ''
      ${lib.concatMapStrings (port: ''
        output "${port}" {
            image "${wallpaper}"
            mode "scroll-vertical"
        }
      '') [ "DP-1" "DP-2" "DP-3" ]}
      animation {}
    '' else ''
      output "eDP-1" {
          image "${wallpaper}"
          mode "static"
      }
      animation {}
    '';

  # Where each per-theme rendered file lands, relative to $HOME. A new
  # deployable file is one entry here plus its themeConfigs key; drmis needs
  # no change. mode: copy = real file, link = symlink into the store.
  themeTargets =
    let
      copy = dest: { inherit dest; mode = "copy"; };
      link = dest: { inherit dest; mode = "link"; };
    in {
      swayncCss          = copy ".config/swaync/style.css";
      ewwScss            = copy ".config/eww/colors.scss";
      niriKdl            = copy ".config/niri/config.kdl";
      waybarCss          = copy ".config/waybar/style.css";
      waybarSh           = copy ".config/waybar/palette.sh";
      nemoCss            = copy ".config/gtk-3.0/gtk.css";
      libadwaitaCss      = copy ".config/gtk-4.0/gtk.css";
      squeekboardCss     = copy ".config/squeekboard-gtk/gtk-3.0/gtk.css";
      rofiColors         = copy ".config/rofi/colors.rasi";
      pinnacleLua        = copy ".local/share/pinnacle-theme/palette.lua";
      lixLogoutCss       = copy ".config/lix-logout/style.css";
      settingsCss        = copy ".config/settings-window/style.css";
      uniremoteCss       = copy ".config/uniremote/style.css";
      ghostty            = copy ".config/ghostty/config";
      ghosttyRemote      = copy ".config/ghostty/remote";
      ghosttyCss         = copy ".config/ghostty/ghostty.css";
      tmuxTheme          = copy ".config/tmux/theme.conf";
      digikamColors      = copy ".local/share/digikam/colorschemes/drmis.colors";
      hyprlockConf       = copy ".config/hypr/hyprlock.conf";
      gtklockCss         = copy ".config/gtklock/style.css";
      fastfetchLogo      = link ".local/share/fastfetch/logo.png";
      nixMark            = link ".local/state/nix-mark-img";
      horiznMark         = link ".local/state/horizn-lock";
      fastfetchConfig    = copy ".config/fastfetch/config.jsonc";
      fastfetchConfigSsh = copy ".config/fastfetch/config-ssh.jsonc";
      zedTheme           = copy ".config/zed/themes/drmis.json";
      startpageCss       = copy ".local/share/startpage/palette.css";
      fluffychatJson     = copy ".config/fluffychat/drmis.json";
    };

  # labwc's one account has none of these apps (home/labwc).
  deployed = removeAttrs themeTargets (lib.optionals config.myConfig.labwc [
    "digikamColors" "fastfetchConfig" "fastfetchConfigSsh" "fastfetchLogo" "fluffychatJson"
    "ghostty" "ghosttyCss" "ghosttyRemote" "squeekboardCss" "tmuxTheme" "uniremoteCss" "zedTheme"
  ]);

  # themeConfigs keys that are not table-deployed: drmis reads them directly
  # (the Gecko browsers' files go per profile) or they are baked elsewhere (pandora).
  themeDataKeys = [
    "firefoxCss" "floorpCss" "userContentCss" "pandora"
    "wallpaperFallback" "wallpaperLiveDir" "isLight" "pair"
  ];

  # Derived from themeConfigs so a new per-theme key can't be forgotten here.
  # toJSON turns each derivation into its store path; pandora is baked into
  # config, not read by drmis. Every themeConfigs key must be a table target or
  # a listed data key, and every target must exist in themeConfigs.
  themeMapJson =
    let
      sample   = lib.head (lib.attrValues themeConfigs);
      known    = lib.attrNames themeTargets ++ themeDataKeys;
      unknown  = lib.subtractLists known (lib.attrNames sample);
      dests    = lib.mapAttrsToList (_: t: t.dest) themeTargets;
      # PAIR is "the next theme in my group": following it from any theme must
      # come back to that theme through themes that exist (a closed cycle).
      pairCloses = s:
        let
          limit = lib.length (lib.attrNames allThemes);
          go = n: x:
            let y = allThemes.${x}.palette.PAIR or null; in
            if n > limit || y == null || !(allThemes ? ${y}) then false
            else if y == s then true
            else go (n + 1) y;
        in go 1 s;
      badPairs = lib.filter (s: (allThemes.${s}.palette.PAIR or null) != null && !(pairCloses s))
        (lib.attrNames allThemes);
    in
    assert lib.assertMsg (unknown == [ ])
      "themeConfigs keys with no themeTargets entry or themeDataKeys listing: ${toString unknown}";
    assert lib.assertMsg (lib.unique dests == dests)
      "themeTargets has duplicate dest paths";
    assert lib.assertMsg (badPairs == [ ])
      "themes whose PAIR chain does not return to them: ${toString badPairs}";
    pkgs.writeText "drmis-theme-map.json" (builtins.toJSON {
      _meta  = { };
      themes = lib.mapAttrs (_: cfgs:
        removeAttrs cfgs ([ "pandora" ] ++ lib.attrNames themeTargets) // {
          files = lib.mapAttrs (key: tgt: tgt // { src = cfgs.${key}; }) deployed;
        }) themeConfigs;
    });

  drmisPython = pkgs.python3.withPackages (ps: [ ps.rich ps.readchar ps.pillow ]);

  # A directory, not a single file: drmis.py is the core and drmis_tui.py is
  # imported lazily. @THEME_MAP_PATH@ is substituted into the core only.
  drmisSrc = pkgs.runCommand "drmis-src" { } ''
    mkdir $out
    substitute ${./drmis.py} $out/drmis.py --replace-fail @THEME_MAP_PATH@ ${themeMapJson}
    cp ${./drmis_tui.py} $out/drmis_tui.py
  '';

  drmis = pkgs.writeShellScriptBin "drmis" ''
    export PATH="${lib.makeBinPath [ pkgs.resvg pkgs.theme-fade ]}:$PATH"
    exec ${drmisPython}/bin/python3 -c 'import sys; sys.path.insert(0, "${drmisSrc}"); import drmis; drmis.main()' "$@"
  '';

  # What a restricted account gets on its PATH: the authoring commands (new, pick,
  # regen, get) all need ~/nixos. Stepping stays inside the restricted theme map.
  drmisCmd = if !restricted then drmis else pkgs.writeShellScriptBin "drmis" ''
    case "''${1:-}" in
      set|let|next|prev|toggle|mode|list|--list) exec ${drmis}/bin/drmis "$@" ;;
      *) echo "drmis: this account has set, let, next, prev, toggle, mode and list only. Themes: ${toString only}" >&2
         exit 2 ;;
    esac
  '';

  # A fresh home has no state file, and `drmis let` fails on an empty theme.
  # Restricted accounts are also pulled back inside their list.
  seedTheme = ''
    _st="$HOME/.local/state/theme"
    case "$(cat "$_st" 2>/dev/null)" in
      ${if restricted then lib.concatStringsSep "|" only else "?*"}) ;;
      *) mkdir -p "''${_st%/*}"; printf '%s' ${if restricted then lib.head only else "wfp"} > "$_st" ;;
    esac
  '';

in
{

  myConfig.sidebarToggleScript = sidebarToggleBin;
  myConfig.drmisBin = "${drmisCmd}/bin/drmis";

  # After linkGeneration: an account may link ~/.local/state/theme somewhere that persists
  # (profiles/ghost/common.nix), and the seed must write through that link, not beat it.
  home.activation.applyTheme = lib.hm.dag.entryAfter [ "writeBoundary" "linkGeneration" ] (seedTheme + ''
    $DRY_RUN_CMD ${drmis}/bin/drmis let
    ${pkgs.niri}/bin/niri msg action load-config-file 2>/dev/null || true
  '');

  home.packages = [ drmisCmd ];
}
