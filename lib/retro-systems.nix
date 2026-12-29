# One entry per emulated system; `dir` becomes /srv/roms/<dir>. The full
# (desktop) list lives here; surface imports it and filters to the subset
# its Intel iGPU can actually run (hosts/surface/config.nix). Keeping one
# ordered definition is what stops the two host copies from drifting.
{ pkgs }:
let
  # Vita3K runs games it has already installed into its own ux0/app/, by
  # title ID — it can't boot a .vpk in place. Each game is a one-line
  # <name>.psvita file holding that ID (the ES-DE convention).
  vita = pkgs.writeShellScript "vita3k-psvita" ''
    exec ${pkgs.vita3k}/bin/vita3k -F -r "$(${pkgs.coreutils}/bin/tr -d '[:space:]' < "$1")"
  '';
  # Mupen64Plus-Next HLE-boots (skips the cart's IPL3), which modern libdragon
  # homebrew needs to load itself: junkrunner64 crashed the dynarec, then hung
  # at 100% CPU with no frame under every cpucore/RDP/RSP combo. ares runs the
  # real boot path, so ROMs listed here go to it; everything else stays on Mupen.
  aresRoms = [ "junkrunner64.z64" ];
  n64 = pkgs.writeShellScript "n64-launch" ''
    case "''${1##*/}" in
      ${pkgs.lib.concatMapStringsSep "|" pkgs.lib.escapeShellArg aresRoms})
        exec ${pkgs.ares}/bin/ares --system "Nintendo 64" --no-file-prompt "$1" ;;
    esac
    exec ${pkgs.libretro.mupen64plus}/bin/retroarch-mupen64plus-next "$1"
  '';
  # A *.netplay file opens the emulator's own window instead of a game: -b hides
  # it, and netplay can only be started from there.
  dolphin = pkgs.writeShellScript "dolphin-launch" ''
    case "$1" in
      */"Project Rio.netplay") exec ${pkgs.project-rio}/bin/project-rio ;;
      *.netplay) exec ${pkgs.dolphin-emu}/bin/dolphin-emu ;;
    esac
    exec ${pkgs.dolphin-emu}/bin/dolphin-emu -b -e "$1"
  '';
in
[
  { dir = "nes"; tile = true;     collection = "Nintendo Entertainment System"; shortname = "nes";     extensions = "nes, fds, unf, unif"; launch = ''${pkgs.libretro.nestopia}/bin/retroarch-nestopia "{file.path}"''; }
  { dir = "snes"; tile = true;    collection = "Super Nintendo Entertainment System"; shortname = "snes"; extensions = "sfc, smc, swc, fig"; launch = ''${pkgs.libretro.snes9x}/bin/retroarch-snes9x "{file.path}"''; }
  { dir = "genesis"; tile = true; collection = "Sega Genesis"; shortname = "genesis"; extensions = "md, bin, gen, smd"; launch = ''${pkgs.libretro.genesis-plus-gx}/bin/retroarch-genesis-plus-gx "{file.path}"''; }
  { dir = "gba"; tile = true;     collection = "Game Boy Advance"; shortname = "gba"; extensions = "gba";           launch = ''${pkgs.libretro.mgba}/bin/retroarch-mgba "{file.path}"''; }
  { dir = "nds";     collection = "Nintendo DS"; shortname = "nds"; extensions = "nds, dsi"; launch = ''${pkgs.libretro.melonds}/bin/retroarch-melonds "{file.path}"''; }
  { dir = "psx"; tile = true;     collection = "PlayStation"; shortname = "psx"; extensions = "cue, chd, pbp, exe, toc, ccd, m3u"; launch = ''${pkgs.libretro.beetle-psx}/bin/retroarch-mednafen-psx "{file.path}"''; }
  { dir = "n64"; tile = true;     collection = "Nintendo 64"; shortname = "n64"; extensions = "n64, z64, v64, bin, u1"; launch = ''${n64} "{file.path}"''; }
  { dir = "saturn";  collection = "Sega Saturn"; shortname = "saturn"; extensions = "cue, chd, iso, mds, ccd, zip, m3u"; launch = ''${pkgs.libretro.yabause}/bin/retroarch-yabause "{file.path}"''; }
  { dir = "gamecube-wii"; tile = true; collection = "GameCube / Wii"; shortname = "gcwii"; extensions = "iso, rvz, wbfs, ciso, gcz, wia, tgc, gcm, netplay"; launch = ''${dolphin} "{file.path}"''; }
  { dir = "ps2";     collection = "PlayStation 2"; shortname = "ps2"; extensions = "iso, bin, chd, cue, cso, mdf, nrg, gz"; launch = ''${pkgs.pcsx2}/bin/pcsx2-qt -batch "{file.path}"''; }
  { dir = "psp"; tile = true;     collection = "PlayStation Portable"; shortname = "psp"; extensions = "iso, cso, pbp, chd"; launch = ''${pkgs.ppsspp}/bin/ppsspp "{file.path}"''; }
  { dir = "vita";    collection = "PlayStation Vita"; shortname = "psvita"; extensions = "psvita"; launch = ''${vita} "{file.path}"''; }
  { dir = "wiiu";    collection = "Wii U"; shortname = "wiiu"; extensions = "wux, rpx, iso, wud, wua"; launch = ''${pkgs.cemu}/bin/cemu -g "{file.path}"''; }
  # -full-screen/-f dropped: exclusive fullscreen (not niri's own
  # maximize) on this box coincides with the Bluetooth adapter dropping
  # its connected device — see home/niri/config.kdl.nix's emulator
  # window-rules, which maximize these instead.
  { dir = "xbox"; tile = true;    collection = "Xbox"; shortname = "xbox"; extensions = "iso";                     launch = ''${pkgs.xemu}/bin/xemu -dvd_path "{file.path}"''; }
  { dir = "3ds";     collection = "Nintendo 3DS"; shortname = "n3ds"; extensions = "3ds, cia, cci, cxi, 3dsx"; launch = ''${pkgs.azahar}/bin/azahar "{file.path}"''; }
  { dir = "switch";  collection = "Nintendo Switch"; shortname = "switch"; extensions = "nsp, xci, nro, nso"; launch = ''${pkgs.eden}/bin/eden "{file.path}"''; }
  { dir = "dreamcast"; tile = true; collection = "Sega Dreamcast"; shortname = "dreamcast"; extensions = "chd, gdi, cdi, cue, elf"; launch = ''${pkgs.libretro.flycast}/bin/retroarch-flycast "{file.path}"''; }
]
