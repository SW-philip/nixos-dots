{ config, osConfig ? null, lib, inventory, ... }:
{
  options.myConfig.isDesktop = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Whether this is the desktop (dual monitor) profile.";
  };

  # Capability flags: hardware facts come from modules/host-options.nix. Call sites should ask for the
  # capability they mean, not the hostname; a profile can override any of them.
  options.myConfig = {
    clipboardHistory = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Run the cliphist watchers; off for accounts that must leave no traces (ghost).";
    };
    labwc = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "The account runs labwc (home/labwc): session units that work under any compositor start there too.";
    };
    hasTouch = lib.mkOption {
      type = lib.types.bool;
      default = if osConfig != null then osConfig.myConfig.hasTouch else !config.myConfig.isDesktop;
      description = "Touchscreen/tablet host: OSK, tablet shell, 3-finger-tap middle-click, ambient backlight.";
    };
    lowMemory = lib.mkOption {
      type = lib.types.bool;
      default = if osConfig != null then osConfig.myConfig.lowMemory else !config.myConfig.isDesktop;
      description = "Memory-constrained host (8 GB): gates Firefox pref trimming and other resident-set savers.";
    };
    onBattery = lib.mkOption {
      type = lib.types.bool;
      default = if osConfig != null then osConfig.myConfig.onBattery else !config.myConfig.isDesktop;
      description = "Portable host: battery widgets, slower polling, bluetooth gadget modules.";
    };
    hasBacklight = lib.mkOption {
      type = lib.types.bool;
      default = if osConfig != null then osConfig.myConfig.hasBacklight else !config.myConfig.isDesktop;
      description = "Internal panel with a backlight (brightnessctl); otherwise monitors dim over DDC.";
    };
    hiDpi = lib.mkOption {
      type = lib.types.bool;
      default = if osConfig != null then osConfig.myConfig.hiDpi else !config.myConfig.isDesktop;
      description = "Fractional-scale high-DPI panel: larger cursor, doubled lock-screen metrics.";
    };
    nick = lib.mkOption {
      type = lib.types.str;
      default = inventory.${config.myConfig.self}.nick;
      description = "networking.hostName of this machine (hosts/inventory.nix).";
    };
    self = lib.mkOption {
      type = lib.types.str;
      default = if osConfig != null then osConfig.myConfig.host else if config.myConfig.isDesktop then "desktop" else "surface";
      description = "Short name of this machine, as used in ssh aliases and fleet tooling.";
    };
    peer = lib.mkOption {
      type = lib.types.str;
      default = if config.myConfig.self == "desktop" then "surface" else "desktop";
      description = "Short name of the other machine two-way sync tooling talks to.";
    };
  };

  options.pinnacle.pinned = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Copy ~/.config/pinnacle into the store (accounts with no ~/nixos checkout); false links it into the repo.";
  };

  options.pinnacle.account = lib.mkOption {
    type = lib.types.attrsOf lib.types.bool;
    default = { };
    example = { terminal = false; files = false; };
    description = "Capabilities this account loses in Pinnacle (config/account.lua): terminal, files, clipboard, reload, and Horizon's centres (stoic, silly, news, tips). Unnamed ones stay on.";
  };

  options.pinnacle.apps = lib.mkOption {
    type = lib.types.nullOr (lib.types.listOf lib.types.str);
    default = null;
    description = "Desktop ids Horizon may list and launch for this account (config/account.lua); null: all.";
  };

  options.pinnacle.maximized = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "firefox" ];
    description = "App ids that open maximized for this account (config/account.lua, rules.lua).";
  };

  options.pinnacle.feeds = lib.mkOption {
    type = lib.types.attrsOf (lib.types.nullOr (lib.types.attrsOf lib.types.anything));
    default = { };
    description = "Extra rail feeds (name -> { exec; interval; … }) beside the waybar-derived ones, or null to drop one. A name the rail has no module for draws nothing; config listens to it with rail.feed.on_change.";
  };

  options.statusFeeds = lib.mkOption {
    type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
    default = { };
    internal = true;
    description = "Status sources (name -> { exec; interval; click; right; middle; … }), defined once by the module that owns the script. Waybar builds its custom modules from them and the Pinnacle rail reads them as feeds.";
  };

  options.waybar.allBars = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = if config.myConfig.isDesktop then [ "leftBar" "rightBar" "tvTopBar" ] else [ "surfaceTopBar" ];
    description = "Every bar that exists on this host; for modules that appear on all of them.";
  };

  options.waybar.primaryBar = lib.mkOption {
    type = lib.types.str;
    default = if config.myConfig.isDesktop then "leftBar" else "surfaceTopBar";
    description = "Bar that hosts the main status modules (volume, sync, fleet, sqlch, ...).";
  };
  options.waybar.secondaryBar = lib.mkOption {
    type = lib.types.str;
    default = if config.myConfig.isDesktop then "rightBar" else "surfaceTopBar";
    description = "Bar for clock/weather; same as primaryBar on single-bar hosts.";
  };

  options.myConfig.sidebarToggleScript = lib.mkOption {
    type = lib.types.package;
    description = "Script that toggles the swaync control center (defined in home/theme/default.nix as `sidebarToggleBin`); shared so other modules (e.g. the TV-bar hamburger) invoke the same toggle as the Mod+B keybind.";
  };

  options.myConfig.idleLock = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Lock on idle and before sleep (profiles/base.nix's hypridle). Off for the passwordless guest.";
  };

  options.myConfig.themes = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Restrict drmis to these theme slugs (the first is the starting theme) and to `drmis set`/`drmis let`. Each needs its main wallpaper-<slug>.png force-tracked in git, since nothing reads ~/nixos at runtime. Empty: every theme, wallpapers from ~/nixos.";
  };

  options.myConfig.drmisBin = lib.mkOption {
    type = lib.types.str;
    description = "Path to the drmis binary, for units that run drmis subcommands.";
  };

  options.myConfig.lockScreenScript = lib.mkOption {
    type = lib.types.package;
    description = "Script that locks the screen: the hyprlock launcher (home/hyprlock) unless the account imports home/gtklock. Shared by hypridle and the Mod+Escape binds; `lock-screen` is its on-PATH form.";
  };
}
