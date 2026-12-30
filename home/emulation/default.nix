{ config, lib, pkgs, osConfig, ... }:
let
  # cheevos_username / cheevos_password, rendered by hosts/desktop/config.nix.
  # RetroArch can't log in with the RA web API key, and with
  # config_save_on_exit off it never keeps the token it gets back, so the
  # password itself has to be in the config.
  cheevosLogin = osConfig.sops.templates."retroarch-cheevos.cfg".path or "/run/secrets/rendered/retroarch-cheevos.cfg";
in
{
  options.emulation.saveDir = lib.mkOption {
    type = lib.types.str;
    default = "/srv/game-saves";
    description = "RetroArch's savefile_directory: the shared store, or a private dir for an account that must not touch it (the guest).";
  };
  options.emulation.cheevos = lib.mkEnableOption "RetroAchievements (hardcore) in RetroArch, logged in from the retroachievements_password sops secret";

  # Emulators and the Pegasus library for desktop. Apart from home/pegasus so another account can
  # use the same library.
  config = {
    home.packages = with pkgs; [
      pegasus-frontend

      # Standalone emulators
      dolphin-emu
      # pcsx2 carries the ffmpeg_7 pin from overlays/emulator-ffmpeg7.nix.
      pcsx2
      ppsspp
      vita3k
      cemu
      xemu
      azahar
      eden

      # RetroArch cores (each ships its own retroarch-<core> launcher binary)
      libretro.nestopia
      libretro.snes9x
      libretro.genesis-plus-gx
      libretro.mgba
      libretro.gpsp # GBA netplay rooms only; Pegasus launches mgba
      libretro.fceumm # NES netplay rooms only; Pegasus launches nestopia
      libretro.melonds
      libretro.beetle-psx
      libretro.mupen64plus
      libretro.yabause
      libretro.flycast
    ];

    # Where Pegasus looks for collections. It doesn't look for metadata.pegasus.txt in
    # subdirectories, so every system dir is listed: a missing one is silently absent. Keep in
    # sync with retroSystems in hosts/desktop/config.nix.
    # The libretro.<core> launchers leave joypad_autoconfig_dir unset, so a pad shows as connected
    # with no buttons bound; point it at nixpkgs' autoconfig profiles. config_save_on_exit must
    # stay "false": otherwise RetroArch rewrites this file on quit, which replaces the
    # home-manager symlink with a plain file and undoes the fix. savefile_directory is the shared
    # NFS save store (docs/superpowers/specs/2026-08-29-shared-retroarch-saves-design.md);
    # savestates stay local.
    xdg.configFile."retroarch/retroarch.cfg" = {
      force = true;
      text = ''
        joypad_autoconfig_dir = "${pkgs.retroarch-joypad-autoconfig}/share/libretro/autoconfig"
        config_save_on_exit = "false"
        savefile_directory = "${config.emulation.saveDir}"
      '' + lib.optionalString config.emulation.cheevos ''
        cheevos_enable = "true"
        cheevos_hardcore_mode_enable = "true"
        #include "${cheevosLogin}"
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

    # Dolphin isn't a RetroArch core, so it needs its own pad bindings. Each one is the original
    # keyboard control OR'd (`|`) with the DS4's, so both work; the keyboard and Triforce bindings
    # are kept as found. Names on the DS4 side are SDL's: Cross/Circle/Square/Triangle are
    # A/B/X/Y, R1 is Z, L2/R2 the triggers, the sticks Main and C-Stick, Options is Start.
    # The device is "PS4 Controller", SDL's name for the pad, not the evdev "Wireless Controller"
    # that RetroArch and controller-home.nix match: with the wrong one every binding is silently
    # dead.
    # force: Dolphin rewrites this file from its Controllers dialog and detaches the symlink.
    xdg.configFile."dolphin-emu/GCPadNew.ini" = {
      force = true;
      text = ''
        [GCPad1]
        Device = XInput2/0/Virtual core pointer
        Buttons/A = `X` | `SDL/0/PS4 Controller:Button A`
        Buttons/B = `Z` | `SDL/0/PS4 Controller:Button B`
        Buttons/X = `C` | `SDL/0/PS4 Controller:Button X`
        Buttons/Y = `S` | `SDL/0/PS4 Controller:Button Y`
        Buttons/Z = `D` | `SDL/0/PS4 Controller:Shoulder R`
        Buttons/Start = `Return` | `SDL/0/PS4 Controller:Start`
        Main Stick/Up = `Up` | `SDL/0/PS4 Controller:Left Y+`
        Main Stick/Down = `Down` | `SDL/0/PS4 Controller:Left Y-`
        Main Stick/Left = `Left` | `SDL/0/PS4 Controller:Left X-`
        Main Stick/Right = `Right` | `SDL/0/PS4 Controller:Left X+`
        Main Stick/Modifier = `Shift`
        Main Stick/Calibration = 100.00 141.42 100.00 141.42 100.00 141.42 100.00 141.42
        C-Stick/Up = `I` | `SDL/0/PS4 Controller:Right Y+`
        C-Stick/Down = `K` | `SDL/0/PS4 Controller:Right Y-`
        C-Stick/Left = `J` | `SDL/0/PS4 Controller:Right X-`
        C-Stick/Right = `L` | `SDL/0/PS4 Controller:Right X+`
        C-Stick/Modifier = `Ctrl`
        C-Stick/Calibration = 100.00 141.42 100.00 141.42 100.00 141.42 100.00 141.42
        Triggers/L = `Q` | `SDL/0/PS4 Controller:Trigger L`
        Triggers/R = `W` | `SDL/0/PS4 Controller:Trigger R`
        Triggers/L-Analog = `SDL/0/PS4 Controller:Trigger L`
        Triggers/R-Analog = `SDL/0/PS4 Controller:Trigger R`
        D-Pad/Up = `T` | `SDL/0/PS4 Controller:Pad N`
        D-Pad/Down = `G` | `SDL/0/PS4 Controller:Pad S`
        D-Pad/Left = `F` | `SDL/0/PS4 Controller:Pad W`
        D-Pad/Right = `H` | `SDL/0/PS4 Controller:Pad E`
        Triforce/Test = `1`
        Triforce/Service = `2`
        Triforce/Coin = `3`
        [GCPad2]
        Device = XInput2/0/Virtual core pointer
        [GCPad3]
        Device = XInput2/0/Virtual core pointer
        [GCPad4]
        Device = XInput2/0/Virtual core pointer
      '';
    };

    xdg.configFile."pegasus-frontend/game_dirs.txt".text = ''
      /srv/roms/nes
      /srv/roms/snes
      /srv/roms/genesis
      /srv/roms/gba
      /srv/roms/nds
      /srv/roms/psx
      /srv/roms/n64
      /srv/roms/saturn
      /srv/roms/gamecube-wii
      /srv/roms/ps2
      /srv/roms/psp
      /srv/roms/vita
      /srv/roms/wiiu
      /srv/roms/xbox
      /srv/roms/3ds
      /srv/roms/switch
      /srv/roms/dreamcast
      /srv/roms/pc
      /srv/roms/cloud
    '';
  };
}
