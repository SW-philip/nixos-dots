# Dolphin fork for Mario Superstar Baseball: ranked netplay and stats.
# Netplay needs everyone on the same release, so bump this when they do:
# https://github.com/ProjectRio/client/releases
{ appimageTools, fetchurl, lib }:
let
  pname = "project-rio";
  version = "2.3.0";
  src = fetchurl {
    url = "https://github.com/ProjectRio/client/releases/download/${version}/Project_Rio_Linux.AppImage";
    hash = "sha256-wg4o7iUNqz5Aiv3wcQN3HjsreT+oNfFLKvBXDWofSQs=";
  };
  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;
  # Only the xcb Qt plugin is bundled; a wayland value would stop it starting.
  profile = ''
    export QT_QPA_PLATFORM=xcb
  '';
  extraInstallCommands = ''
    install -Dm444 ${contents}/usr/share/applications/ProjectRio.desktop $out/share/applications/project-rio.desktop
    substituteInPlace $out/share/applications/project-rio.desktop \
      --replace-fail "Exec=dolphin-emu" "Exec=project-rio" \
      --replace-fail "Icon=ProjectRio" "Icon=project-rio"
    install -Dm444 ${contents}/usr/share/icons/hicolor/512x512/apps/ProjectRio.png \
      $out/share/icons/hicolor/512x512/apps/project-rio.png
  '';
  meta = {
    description = "Dolphin fork for competitive Mario Superstar Baseball";
    homepage = "https://www.projectrio.online";
    license = lib.licenses.gpl2Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "project-rio";
  };
}
