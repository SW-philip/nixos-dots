{ config, lib, pkgs, inputs, ports, inventory, ... }:
let
  base = import ../firefox/base.nix { inherit config; };
  # Jellyfin runs on desktop; the Surface reaches it over the tailnet.
  jellyfinHost = if config.myConfig.isDesktop then "localhost" else inventory.desktop.ip;

  # Everything Floorp Hub edits is a `floorp.*` pref, most of them one JSON
  # string per page. They're written here as attrsets and land in user.js,
  # which Floorp re-applies on every start: a change made in the hub lasts
  # until the next launch. Change it here instead.
  #
  # Seeded 2026-12-01 from the hub-written prefs.js (Floorp 12.21.1). Left out
  # on purpose, because Floorp rewrites them at runtime: floorp.experiments.*,
  # floorp.workspaces.v4.store (workspace ids), floorp.workspaces.sync.device-id,
  # floorp.memory.idleReclaim.stats, floorp.commandPalette.{recentCommands,
  # commandFrequency,selectableCommands}, floorp.startup.oldVersion.
  hub = {
    # Hub → Design
    "floorp.design.configs" = {
      globalConfigs = {
        # Plain base for the drmis floating-card chrome (home/floorp/userChrome.css.nix).
        userInterface = "proton";
        faviconColor  = false;
        appliedUserJs = "";
      };
      tabbar = {
        tabbarStyle    = "horizontal";
        tabbarPosition = "default";
        multiRowTabBar = { maxRowEnabled = false; maxRow = 3; };
      };
      tab = {
        tabScroll             = { enabled = false; reverse = false; wrap = false; };
        tabMinHeight          = 30;
        tabMinWidth           = 76;
        tabPinTitle           = false;
        tabDoubleClickToClose = false;
        tabOpenPosition       = -1;
      };
      uiCustomization = {
        navbar      = { position = "top"; searchBarTop = false; };
        display     = { disableFullscreenNotification = false; deleteBrowserBorder = false; };
        special     = { optimizeForTreeStyleTab = false; hideForwardBackwardButton = false; stgLikeWorkspaces = false; };
        multirowTab = { newtabInsideEnabled = false; };
        bookmarkBar = { focusExpand = false; position = "top"; };
        qrCode      = { disableButton = false; };
        chromeExtras = {
          autohideTab                  = false;
          autohideBackButton           = false;
          autohideForwardButton        = false;
          autohidePageAction           = false;
          autohideSidebar              = false;
          autohideNavbar               = false;
          hiddenTabIcon                = false;
          hiddenTabCloseButton         = false;
          hiddenTabAudioIndicator      = false;
          hiddenTabSharingIndicator    = false;
          hiddenTabNoteIcon            = false;
          hiddenTabAttentionIndicator  = false;
          hiddenTabbar                 = false;
          hiddenNavbar                 = false;
          hiddenSidebarHeader          = false;
          hiddenUrlbarIconbox          = false;
          hiddenBookmarkbarIcon        = false;
          hiddenBookmarkbarLabel       = false;
          hiddenDisabledMenu           = false;
          iconDisabled                 = false;
          iconMenu                     = true;
          centeredTab                  = false;
          centeredUrlbar               = false;
          centeredBookmarkbar          = false;
          urlViewMoveIconToLeft        = false;
          urlViewGoButtonWhenTyping    = false;
          urlViewAlwaysShowPageActions = false;
          sidebarOverlap               = false;
          tabbarAsTitlebar             = false;
          tabbarOneLiner               = false;
        };
      };
    };
    "floorp.browser.tabs.openNewTabPosition"     = -1;
    "floorp.chrome-extras.hidden-sidebar-header" = false;

    # Hub → Panel Sidebar
    "floorp.panelSidebar.enabled" = true;
    "floorp.panelSidebar.config" = {
      globalWidth                = 400;
      autoUnload                 = false;
      position_start             = true;
      displayed                  = true;
      webExtensionRunningEnabled = false;
      overlay                    = false;
      openOnHover                = false;
    };
    "floorp.panelSidebar.data".data =
      let
        static = name: { id = "default-panel-${name}"; url = "floorp//${name}"; width = 0; type = "static"; };
        # userContextId = a containers.json id (1 Personal, 2 Work, 3 Banking,
        # 4 Shopping, 6 Private); userAgent = true serves the mobile site.
        web = id: url: extra: { id = "default-panel-${id}"; inherit url; width = 0; type = "web"; } // extra;
      in [
        (static "bookmarks")
        (static "history")
        (static "downloads")
        (static "notes")
        (web "translate-google-com" "https://translate.google.com" { userAgent = true; })
        (web "proton-mail" "https://mail.proton.me" { userContextId = 1; userAgent = true; })
        (web "jellyfin" "http://${jellyfinHost}:${toString ports.jellyfin}" { })
        (web "docs-floorp-app" "https://docs.floorp.app/docs/features/" { })
      ];

    # Hub → Workspaces
    "floorp.workspaces.enabled" = true;
    "floorp.workspaces.v4.config" = {
      manageOnBms                = false;
      showWorkspaceNameOnToolbar = true;
      closePopupAfterClick       = false;
      exitOnLastTabClose         = false;
    };

    # Hub → Keyboard Shortcuts. Any floorp-*/gecko-* action id works here (the
    # same set the command palette lists). Ctrl+Alt is free in niri and Pinnacle.
    "floorp.keyboardshortcut.enabled" = true;
    "floorp.keyboardshortcut.config" =
      let
        bind = action: key: mods: {
          inherit action key;
          modifiers = { alt = false; ctrl = false; meta = false; shift = false; } // mods;
        };
      in {
        schemaVersion = 2;
        enabled = true;
        shortcuts = {
          floorp-toggle-command-palette = bind "floorp-toggle-command-palette" "F2" { };
          floorp-toggle-zen-mode        = bind "floorp-toggle-zen-mode" "KeyZ" { ctrl = true; alt = true; };
          floorp-split-view-open-right     = bind "floorp-split-view-open-right" "KeyS" { ctrl = true; alt = true; };
          floorp-split-view-close          = bind "floorp-split-view-close" "KeyX" { ctrl = true; alt = true; };
          floorp-split-view-swap-panes     = bind "floorp-split-view-swap-panes" "KeyW" { ctrl = true; alt = true; };
          floorp-split-view-cycle-layout   = bind "floorp-split-view-cycle-layout" "KeyL" { ctrl = true; alt = true; };
          floorp-copy-page-url-as-markdown = bind "floorp-copy-page-url-as-markdown" "KeyM" { ctrl = true; alt = true; };
          floorp-show-pip                  = bind "floorp-show-pip" "KeyP" { ctrl = true; alt = true; };
          gecko-workspace-next             = bind "gecko-workspace-next" "PageDown" { ctrl = true; alt = true; };
          gecko-workspace-previous         = bind "gecko-workspace-previous" "PageUp" { ctrl = true; alt = true; };
        };
      };

    # Hub → Command Palette
    "floorp.commandPalette.enabled"                = true;
    "floorp.commandPalette.fontSize"               = 14;
    "floorp.commandPalette.horizontalAlign"        = "center";
    "floorp.commandPalette.width"                  = 560;
    "floorp.commandPalette.maxHeight"              = 400;
    "floorp.commandPalette.offsetTop"              = 20;
    "floorp.commandPalette.maxResultsPerCategory"  = 5;
    "floorp.commandPalette.maxTabsResults"         = 5;
    "floorp.commandPalette.maxBookmarkSuggestions" = 5;
    "floorp.commandPalette.maxHistorySuggestions"  = 5;
    "floorp.commandPalette.showTabs"               = true;
    "floorp.commandPalette.showBookmarks"          = true;
    "floorp.commandPalette.showHistory"            = true;
    # Typed prefix → command id; s/t/b/h are reserved for web/tab/bookmark/history search.
    "floorp.commandPalette.shortcuts" = map (c: { prefix = lib.head c; commandId = lib.last c; }) [
      [ "split" "floorp-split-view-open-right" ]
      [ "md"    "floorp-copy-page-url-as-markdown" ]
      [ "pip"   "floorp-show-pip" ]
      [ "c"     "floorp-reopen-in-container" ]
      [ "x"     "floorp-closed-tab-switcher" ]
      [ "tm"    "gecko-open-task-manager" ]
    ];
    "floorp.commandPalette.categoryPriority" = [
      "navigation" "tabs" "zoom" "bookmarks" "page" "sidebar" "scrolling"
      "history" "window" "tools" "downloads" "workspace" "floorp" "media"
      "open-tabs" "switcher" "history-suggestions" "bookmark-suggestions"
    ];

    # Hub → Mouse Gestures: hold right button and draw. The trail stays hidden:
    # user.js is static, so its colour couldn't follow the drmis theme.
    "floorp.mousegesture.enabled" = true;
    "floorp.mousegesture.config" = {
      enabled               = true;
      rockerGesturesEnabled = true;
      wheelGesturesEnabled  = true;
      sensitivity           = 40;
      showTrail             = false;
      showLabel             = true;
      trailColor            = "#37ff00"; # palette-lint: ok — Floorp's default; never drawn (showTrail = false)
      trailWidth            = 6;
      contextMenu = { minDistance = 5; preventionTimeout = 200; };
      actions = map (g: { pattern = lib.head g; action = lib.last g; }) [
        [ [ "left" ]          "gecko-back" ]
        [ [ "right" ]         "gecko-forward" ]
        [ [ "up" "down" ]     "gecko-reload" ]
        [ [ "down" "right" ]  "gecko-close-tab" ]
        [ [ "down" "left" ]   "gecko-restore-last-tab" ]
        [ [ "down" "up" ]     "gecko-open-new-tab" ]
        [ [ "up" ]            "gecko-scroll-to-top" ]
        [ [ "down" ]          "gecko-scroll-to-bottom" ]
        [ [ "left" "down" ]   "gecko-scroll-up" ]
        [ [ "right" "down" ]  "gecko-scroll-down" ]
      ];
      rockerActions = { leftRight = "gecko-forward"; rightLeft = "gecko-back"; };
      wheelActions  = { scrollUp = "gecko-show-previous-tab"; scrollDown = "gecko-show-next-tab"; };
    };

    # Hub → Memory
    "floorp.memory.idleReclaim" = {
      enabled               = true;
      idleThresholdSec      = 60;
      pollIntervalSec       = 60;
      minIntervalSec        = 300;
      minResidentMB         = 400;
      reclaimOnGhostWindows = true;
    };

    # Site-specific browser (PWA) support
    "floorp.browser.ssb.enabled" = true;
    "floorp.browser.ssb.config"  = { showToolbar = true; };

    # Bookmarks bar only on the new-tab page; it breaks the card's top edge.
    "browser.toolbars.bookmarks.visibility" = "newtab";

    # Skip the first-run welcome tab on a fresh profile.
    "floorp.browser.welcome.page.shown" = true;
  };

  # user.js holds strings, ints and bools only: lists and attrsets become JSON.
  toPref = v: if builtins.isAttrs v || builtins.isList v then builtins.toJSON v else v;
in
{
  programs.floorp = {
    enable = true;
    package = inputs.nixpkgs-floorp.legacyPackages.${pkgs.stdenv.hostPlatform.system}.floorp-bin;
    # Floorp 12 moved its profile root here from home-manager's default ~/.floorp.
    configPath = ".config/floorp";
    policies = base.policies;
    # Adopts the profile Floorp created on first run, so logins, history and
    # extensions carry over. drmis themes its chrome/ (see home/theme/drmis.py).
    profiles.default = {
      id = 0;
      path = "ue8pvhjr.default";
      isDefault = true;
      # Opens on the startpage instead of restoring the last session.
      settings = base.settings // { "browser.startup.page" = 1; } // lib.mapAttrs (_: toPref) hub;
    };
  };

  # Floorp wrote its own profiles.ini on first run; home-manager now owns it.
  home.file."${config.programs.floorp.configPath}/profiles.ini".force = true;
}
