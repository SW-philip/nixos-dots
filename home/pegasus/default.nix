{ config, lib, pkgs, ... }:
let
  ports = import ../../hosts/ports.nix;

  # BackgroundInput: under Xwayland Dolphin misjudges focus and drops the pad.
  rioDefaults = pkgs.writeText "project-rio-Dolphin.ini" ''
    [General]
    ISOPaths = 1
    ISOPath0 = /srv/roms/gamecube-wii
    [Input]
    BackgroundInput = True
    [NetPlay]
    TraversalChoice = traversal
  '';

  # Starting values for skylineOS2. Only missing keys are written, so anything
  # changed in the theme's own settings sticks. The bottom-row buttons and the
  # game art behind the home row stay hidden until their key exists, even though
  # the settings page shows "Yes". The Index is the settings page's list position.
  skylineDefaults = pkgs.writeText "skylineOS2-defaults.json" (builtins.toJSON {
    "Game Background" = "Yes";
    "Background Transparency" = "50"; # percent of the art showing; upstream's 25 is very dim
    "Background TransparencyIndex" = 3;
    "Feed Button Show" = "Yes";
    "Store Button Show" = "Yes";
    "Store URI" = "steam://store";
    "Browser Button Show" = "Yes";
    "Browser default link" = "https://duckduckgo.com";
    "Gallery Button Show" = "Yes";
    "Gallery URI" = "http://localhost:${toString ports.immich}";
    "Cloud Button Show" = "Yes";
    "Cloud URI" = "http://localhost:${toString ports.jellyfin}";
    "RetroAchievements Username" = "SWphilip";
  });

  # Hidden prompts for the theme's API keys, instead of typing them on the TV.
  pegasus-keys = pkgs.writeShellApplication {
    name = "pegasus-keys";
    runtimeInputs = [ pkgs.python3 ];
    text = "exec python3 ${../../scripts/pegasus-keys.py}";
  };

  pegasus-ra-ids = pkgs.writeShellApplication {
    name = "pegasus-ra-ids";
    runtimeInputs = [ pkgs.python3 pkgs.rahasher pkgs.dolphin-emu ];
    text = "exec python3 ${../../scripts/pegasus-ra-ids.py}";
  };

  # Desktop-only themes, distinct from surface/kid's "homage" (a retro
  # NES-manual look, home/emulation-light) -- gameOS is a modern
  # dashboard/grid style built for a full library on a big screen.
  # gameOS looks up logospng/<collection shortname>.png; ./logos fills in
  # the collections it doesn't ship (gcwii, cloud). PNGs are rendered from
  # the .svg sources beside them with rsvg-convert + magick -trim.
  gameOS =
    let
      upstream = pkgs.fetchFromGitHub {
        owner = "PlayingKarrde";
        repo = "gameOS";
        rev = "7a5a5223ff7371d0747a7c5d3a3b8f2f5e36b4f2";
        hash = "sha256-EBpIe0aw1FO7DzB6F3oAWD5FRLF2iZGtOHllMxuamdc=";
      };
    in
    pkgs.runCommand "gameOS-with-logos" { } ''
      cp -r ${upstream} $out
      chmod -R u+w $out
      cp ${./logos}/*.png $out/assets/images/logospng/
    '';
in
{
  # The emulator/game-library setup itself lives in home/emulation. This
  # file is prepko's delta on top of it: scraper tooling, and (see below)
  # the desktop-only Pegasus theme.
  imports = [ ../emulation ./controller-home.nix ];

  home.packages = [ pkgs.skyscraper pegasus-keys pegasus-ra-ids pkgs.project-rio ];

  xdg.configFile."pegasus-frontend/themes/gameOS".source = gameOS;

  # by-screen's theme away from the TV. gameOS above stays installed because retro-tiles
  # renders retro's Moonlight tiles from its logospng/. COLORFUL resolves
  # every logo/device/video/colour through CollectionData.qml's aliases
  # map, so our non-standard shortnames just get aliased onto its own;
  # wiiu, xbox, pc, steam and cloud have no upstream entry, so
  # they're added.
  xdg.configFile."pegasus-frontend/themes/colorful".source =
    let
      upstream = pkgs.fetchFromGitHub {
        owner = "RobZombie9043";
        repo = "COLORFUL";
        rev = "5afca291bbf82cb63cc07bd1d8ad052d547c8903";
        hash = "sha256-M4SOCDoSlGwIEI1Wy+1GNgv2r9mHs9xKxfoc2j3M1Yo=";
      };
    in
    pkgs.runCommand "colorful-aliased" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
      cp -r ${upstream} $out
      chmod -R u+w $out
      substituteInPlace $out/components/CollectionData.qml \
        --replace-fail "property var aliases: {" \
                       "property var aliases: { 'n3ds': '3ds', 'gcwii': 'wii'," \
        --replace-fail "property var metadata: {" \
                       "property var metadata: {
      $(cat ${./colorful-metadata.js})"

      # Logos are white wordmarks cropped to 1920px wide, recoloured per
      # variant (Color = the collection's metadata colour). Upstream's
      # device art is photographic console renders we can't match, so the
      # white wordmark stands in, centred on the same 2160px canvas.
      img=$out/assets/images
      while read -r name src; do
        color=$(grep -oP "'$name': \\{ color: '\\K#[0-9a-f]+" ${./colorful-metadata.js})
        logo=$TMPDIR/$name.png
        magick "$src" -alpha set -trim +repage -resize 1920x $logo
        tint() { magick $logo -fill "$1" -colorize 100 "$img/logos/$2/$name.png"; }
        tint black "Dark - Black"
        tint white "Light - White"
        tint "$color" "Dark - Color"
        tint "$color" "Light - Color"
        magick -size 2160x2160 xc:none \( $logo -fill white -colorize 100 -resize 1500x900 \) \
          -gravity center -composite $img/devices/$name.png
      done <<EOF
      wiiu ${gameOS}/assets/images/logospng/wiiu.png
      xbox ${gameOS}/assets/images/logospng/xbox.png
      pc ${gameOS}/assets/images/logospng/windows.png
      steam ${gameOS}/assets/images/logospng/steam.png
      cloud ${./logos/cloud.png}
      EOF
    '';

  # by-screen's TV theme. Upstream decodes art at 256/512px for small handheld screens,
  # which is soft on the TV.
  xdg.configFile."pegasus-frontend/themes/refios".source =
    let
      upstream = pkgs.fetchFromGitHub {
        owner = "eleo95";
        repo = "pegasus-theme-refiOS";
        rev = "cef73ccb7065db28bc8ef30b89ddc64593530351";
        hash = "sha256-j3mEtrhKtuXg8aIIFRTawmsZFHYZJlQJv5CkCv66s7s=";
      };
    in
    pkgs.runCommand "refios-tv" { } ''
      cp -r ${upstream} $out
      chmod -R u+w $out
      substituteInPlace $out/GameAxisCell.qml \
        --replace-fail "sourceSize { width: 256; height: 256 }" "sourceSize { width: 768; height: 768 }"
      substituteInPlace $out/Screenshot.qml \
        --replace-fail "sourceSize { width: 512; height: 512 }" "sourceSize { width: 1920; height: 1920 }"
    '';

  # The active theme, on every screen: a Switch 2 home menu. Its settings (dark
  # mode, API keys, bottom-row buttons) are edited in the theme and saved to
  # theme_settings/, not here. Platform icons are looked up by shortname, so
  # ours are aliased onto the names it ships.
  xdg.configFile."pegasus-frontend/themes/skylineOS2".source =
    let
      upstream = pkgs.fetchFromGitHub {
        owner = "Gheovgos";
        repo = "skylineOS2";
        rev = "572edc8b30eb5a948188aebfc00b4e70c8558d23";
        hash = "sha256-rryeNycVLMUnVACoPhlNNX3uEQMtxCf9INHj23/A9jg=";
      };
    in
    pkgs.runCommand "skylineos2-aliased" { } ''
      cp -r ${upstream} $out
      chmod -R u+w $out
      substituteInPlace $out/layer_home/HomeScreen.qml \
        --replace-fail 'tr("Cloud Drive")' '"Jellyfin"'
      cp ${./CoverFill.qml} $out/global/CoverFill.qml
      substituteInPlace $out/layer_home/HomeBar.qml \
        --replace-fail "            AnimatedImage {
                      id: gameImage" "            CoverFill {
                      anchors.fill: gameImage
                      art: gameBG
                      mask: imageMask
                      visible: isGame
                  }

                  AnimatedImage {
                      id: gameImage"
      # 256px covers are soft on the TV.
      substituteInPlace $out/layer_grid/SoftwareScreen.qml \
        --replace-fail "                        Image {
                                  id: gameImage" "                        CoverFill {
                                  anchors.fill: parent
                                  art: delegateContainer.gameBG
                                  mask: tileMask
                              }

                              Image {
                                  id: gameImage" \
        --replace-fail "width: 256" "width: 512" \
        --replace-fail "height: 256" "height: 512"
      cp ${./platform-icons}/*.svg $out/assets/images/platforms/
      cd $out/assets/images/platforms
      while IFS=: read -r name icon; do
        cp "$icon.svg" "$name.svg"
      done <<EOF
      n3ds:3ds
      gcwii:gamecube
      psx:playstation
      ps2:playstation 2
      cloud:moonlight
      EOF
    '';

  home.activation.skylineDefaults = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    f="$HOME/.config/pegasus-frontend/theme_settings/skylineOS2.json"
    run mkdir -p "''${f%/*}"
    [ -s "$f" ] || run cp --no-preserve=mode ${skylineDefaults} "$f"
    run sh -c '${pkgs.jq}/bin/jq -c -s ".[0] + .[1]" ${skylineDefaults} "$1" > "$1.new" && mv "$1.new" "$1" || rm -f "$1.new"' _ "$f"
  '';

  # Project Rio starts from Dolphin's pad bindings and game folder, then owns its
  # config: it rewrites both files, and account keys live beside them.
  home.activation.projectRio = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    d="$HOME/.config/project-rio"
    run mkdir -p "$d"
    [ -e "$d/Dolphin.ini" ] || run cp --no-preserve=mode ${rioDefaults} "$d/Dolphin.ini"
    [ -e "$d/GCPadNew.ini" ] || run cp --no-preserve=mode ${
      config.xdg.configFile."dolphin-emu/GCPadNew.ini".source
    } "$d/GCPadNew.ini"
  '';

  # Previous setup, still selectable: refios on the TV, colorful on any other screen.
  xdg.configFile."pegasus-frontend/themes/by-screen".source = ./by-screen;

  # Netplay: host through RetroArch's relay, so no router port has to be opened.
  # Set here because retroarch.cfg is not saved from the menu (home/emulation).
  # Combo 2 is L3+R3 for the menu: controller-home.nix takes the PS button.
  # The lobby finds a room's core by name in the .info files; without both paths
  # every room says "No core found". The info marks N64 savestates as not
  # netplay-safe, which would refuse N64 rooms outright, hence the bypass.
  xdg.configFile."retroarch/retroarch.cfg".text = ''
    netplay_use_mitm_server = "true"
    netplay_mitm_server = "nyc"
    netplay_nickname = "roqsalt"
    input_menu_toggle_gamepad_combo = "2"
    libretro_directory = "${config.home.path}/lib/retroarch/cores"
    libretro_info_path = "${pkgs.libretro-core-info}/share/retroarch/cores"
    core_info_savestate_bypass = "true"
  '';

  # Pegasus rewrites settings.txt on exit; force = true clobbers it back on
  # every rebuild. Value must include the "themes/" prefix or Pegasus falls
  # back to default even though the theme is found.
  xdg.configFile."pegasus-frontend/settings.txt" = {
    force = true;
    text = ''
      general.theme: themes/skylineOS2
    '';
  };
}
