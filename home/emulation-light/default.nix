{ pkgs, ... }:
{
  # Emulators and Pegasus for the Intel-iGPU hosts, which can't run the heavy standalone ones
  # (dolphin-emu, pcsx2, cemu, xemu, azahar, eden): ppsspp, vita3k and libretro cores only. Shared
  # by home/pegasus-surface (prepko) and home/kid so the two can't drift. pegasus-frontend
  # is a system package on surface (hosts/surface/config.nix), so it isn't listed here.
  home.packages = with pkgs; [
    ppsspp
    vita3k
    libretro.nestopia
    libretro.snes9x
    libretro.genesis-plus-gx
    libretro.mgba
    libretro.melonds
    libretro.beetle-psx
    libretro.mupen64plus
    libretro.yabause
    libretro.flycast
  ];

  # The libretro.<core> launchers leave joypad_autoconfig_dir unset, so a DS4 connects with no
  # buttons bound. config_save_on_exit must stay "false": otherwise RetroArch rewrites this file
  # on quit, which replaces the home-manager symlink with a plain file and undoes the fix.
  # savefile_directory is the shared NFS save store
  # (docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md); savestates stay local.
  xdg.configFile."retroarch/retroarch.cfg" = {
    force = true;
    text = ''
      joypad_autoconfig_dir = "${pkgs.retroarch-joypad-autoconfig}/share/libretro/autoconfig"
      config_save_on_exit = "false"
      savefile_directory = "/srv/game-saves"
    '';
  };

  # Pinned because RetroArch otherwise writes this file on the first N64 launch with upstream's
  # defaults, and either an interpreter cpucore or the software "angrylion" renderer drops to
  # single-digit framerates. force: changing a core option from the Quick Menu rewrites the file
  # and detaches the symlink.
  xdg.configFile."retroarch/config/Mupen64Plus-Next/Mupen64Plus-Next.opt" = {
    force = true;
    text = ''
      mupen64plus-cpucore = "dynamic_recompiler"
      mupen64plus-rdp-plugin = "gliden64"
      mupen64plus-rsp-plugin = "hle"
    '';
  };

  # Pegasus doesn't look for metadata.pegasus.txt in subdirectories, so every system dir is
  # listed. Matches the systems hosts/surface/config.nix generates metadata for.
  xdg.configFile."pegasus-frontend/game_dirs.txt".text = ''
    /srv/roms/nes
    /srv/roms/snes
    /srv/roms/genesis
    /srv/roms/gba
    /srv/roms/nds
    /srv/roms/psx
    /srv/roms/n64
    /srv/roms/saturn
    /srv/roms/psp
    /srv/roms/vita
    /srv/roms/dreamcast
  '';

  # Bundled default theme ("Pegasus Grid") only shows if this is
  # missing/misnamed, so pin explicitly for a consistent look.
  xdg.configFile."pegasus-frontend/themes/homage".source = pkgs.fetchFromGitHub {
    owner = "asdfgasfhsn";
    repo = "pegasus-theme-homage";
    rev = "afcf0be9ec0d2298fc69381bcb72e3dd7b46e0db";
    sha256 = "0szlnlznn5q107jfk4hyrlfc7z95ynlcdpkm7769zflprdzznplp";
  };

  # Pegasus rewrites settings.txt on exit; force = true clobbers it back on
  # every rebuild. Value must include the "themes/" prefix or Pegasus falls
  # back to default even though the theme is found.
  xdg.configFile."pegasus-frontend/settings.txt" = {
    force = true;
    text = ''
      general.theme: themes/homage
    '';
  };
}
