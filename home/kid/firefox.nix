# Their Firefox: everything blocked except a curated allowlist, family DoH, locked.
{ lib, allThemes, ... }:
let
  moon = allThemes.indigo-rose.palette;

  # "Continue with Google" opens this in a popup. Only the sign-in host: never
  # *.google.com (search), never accounts.youtube.com.
  googleSignIn = "accounts.google.com";

  ublock = "uBlock0@raymondhill.net";

  # HARD RULE: NO YouTube, and NO creator / influencer / "channel" sites — EVER.
  # Never add youtube.com, youtubekids.com or a creator's channel. Curated educational sites for
  # their age only, each its own app in Horizon and its own WebsiteFilter exceptions (`allow`), so
  # the two can't drift apart. The filter gates pages and frames, not a page's images and scripts,
  # so a site's CDNs need no entry. "*.x" covers x itself too.
  # A key is the desktop id behind "site-" (home/pinnacle/config/apps.yaml) and the badge in ./sites.
  sites = {
    pbskids = { name = "PBS Kids"; url = "https://pbskids.org/";
      allow = [ "*.pbskids.org" ]; };
    starfall = { name = "Starfall"; url = "https://www.starfall.com/h/";
      allow = [ "*.starfall.com" ]; };
    khan = { name = "Khan Academy"; url = "https://www.khanacademy.org/";
      allow = [ "*.khanacademy.org" googleSignIn ]; };
    # Usborne Foundation (charity): phonics game.
    monster = { name = "Teach Your Monster"; url = "https://www.teachyourmonster.org/";
      # Login redirects through the old .com before landing back on .org.
      allow = [ "*.teachyourmonster.org" "*.teachyourmonstertoread.com" ]; };
    # Sesame Workshop (nonprofit).
    sesame = { name = "Sesame Street"; url = "https://www.sesamestreet.org/";
      # Its art makers and some games are framed in from these two.
      allow = [ "*.sesamestreet.org" "interactive.sesameonline.net" "sesame-game-prod.s3.us-east-1.amazonaws.com" ]; };
    nasa = { name = "NASA Space Place"; url = "https://spaceplace.nasa.gov/";
      allow = [ "spaceplace.nasa.gov" ]; };
    natgeo = { name = "Nat Geo Kids"; url = "https://kids.nationalgeographic.com/";
      allow = [ "kids.nationalgeographic.com" ]; };
    funbrain = { name = "Funbrain"; url = "https://www.funbrain.com/";
      # Tinybop's science models are framed in. Its videos stay blocked: they come from a
      # third-party player (batterypop.net).
      allow = [ "*.funbrain.com" "schools.tinybop.com" ]; };
    # IXL. Free with a daily limit. Cloudflare's "are you a browser" check runs in a frame.
    education = { name = "Education.com"; url = "https://www.education.com/games/";
      allow = [ "*.education.com" "challenges.cloudflare.com" ]; };
    # nickjr.com lands here too. Shows as well as games, with ads.
    nick = { name = "Nickelodeon"; url = "https://www.nick.com/";
      allow = [ "*.nick.com" "*.nickjr.com" ]; };
    # Vikidia, not Wikipedia: it is written for 8 to 13 year olds. From any Wikipedia article
    # they're a few clicks from genuinely dark subject matter.
    vikidia = { name = "Vikidia"; url = "https://en.vikidia.org/wiki/Main_Page";
      allow = [ "*.vikidia.org" ]; };
  };
in
{
  # Horizon lists each site as an app. They share one Firefox window: a tap on another
  # site turns it to that one.
  xdg.dataFile = lib.mapAttrs' (id: site: lib.nameValuePair "applications/site-${id}.desktop" {
    text = ''
      [Desktop Entry]
      Type=Application
      Name=${site.name}
      Exec=firefox ${site.url}
      Icon=${./sites + "/${id}.png"}
      X-Pinnacle-Raise=firefox
    '';
  }) sites;
  pinnacle.apps = map (id: "site-${id}") (lib.attrNames sites);

  # Everything is blocked by enterprise policy except the sites above; the hard rule there applies.
  # Their existing profile, adopted in place so their site logins survive.
  # profiles.ini predates Home Manager managing it, hence force; so does the
  # userContent.css drmis wrote here back when they was on niri.
  home.file.".mozilla/firefox/profiles.ini".force = true;
  home.file.".mozilla/firefox/rpu9mkd5.default/user.js".force = true;
  home.file.".mozilla/firefox/rpu9mkd5.default/chrome/userContent.css".force = true;
  home.file.".mozilla/firefox/rpu9mkd5.default/chrome/userChrome.css".force = true;

  programs.firefox = {
    enable = true;
    configPath = ".mozilla/firefox";
    profiles.default = {
      id = 0;
      path = "rpu9mkd5.default";
      isDefault = true;
      settings = {
        "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
        # With no tab strip a new tab would hide the page behind it: links and Horizon's
        # launches open in the one tab. 2 still lets a sign-in popup be its own window.
        "browser.link.open_newwindow" = 1;
        "browser.link.open_newwindow.override.external" = 1;
        "browser.link.open_newwindow.restriction" = 2;
        # "Leave this page?" would hold a game on screen when they taps another site
        "dom.disable_beforeunload" = true;
      };
      # Only a Back button. The URL bar is hidden in place, not removed, because the
      # "save password?" panel hangs off it. Sign-in popups keep their title bar and its close button.
      userChrome = ''
        :root:not([chromehidden~="toolbar"]) #TabsToolbar,
        #PersonalToolbar, #toolbar-menubar, #PanelUI-button, #unified-extensions-button,
        #forward-button, #stop-reload-button, #nav-bar .titlebar-buttonbox-container,
        #context-openlinkintab, #context-openlinkinusercontext-menu,
        #context-openlink, #context-openlinkprivate { display: none !important; }
        #nav-bar-customization-target > :not(#back-button) { visibility: hidden !important; }
        #nav-bar { background: ${moon.PIT} !important; border: none !important; }
        #back-button .toolbarbutton-icon {
          width: 88px !important; height: 44px !important; padding: 8px !important;
          border-radius: 22px !important;
          background: ${moon.SUN} !important; color: ${moon.PIT} !important;
        }
      '';
      # Without this Firefox treats a finger drag on a game as a page pan: the
      # game gets a few moves, then pointercancel, and the piece stops.
      userContent = ''
        canvas { touch-action: none !important; }
      '';
    };
    policies = {
      WebsiteFilter = {
        Block = [ "<all_urls>" ];
        Exceptions = lib.concatMap (host: [ "https://${host}/*" "http://${host}/*" ]) (lib.unique (lib.concatMap (site: site.allow) (lib.attrValues sites)));
      };

      # Only for a window Horizon didn't open (Ctrl+N, Alt+Home).
      Homepage = {
        URL = sites.pbskids.url;
        StartPage = "homepage";
        Locked = true;
      };
      NewTabPage = false;

      # Closing the window or restarting the service counts as an unclean shutdown. Without this
      # the next launch stops at "Restore Session?" instead of the site.
      Preferences = {
        "browser.sessionstore.resume_from_crash" = {
          Value = false;
          Status = "locked";
        };
      };

      # Lock it down so a sharp, frustrated 5yo can't wander out.
      # Family filtering at the browser, independent of the port-53 redirect
      # (hosts/surface/config.nix) and of whatever DNS ProtonVPN pushes.
      DNSOverHTTPS = {
        Enabled = true;
        ProviderURL = "https://family.cloudflare-dns.com/dns-query";
        Fallback = false;
        Locked = true;
      };
      ExtensionSettings = {
        "*".installation_mode = "blocked";
        # Funbrain and Nick carry ads. From Mozilla's store, so it keeps itself up to date.
        ${ublock} = {
          installation_mode = "force_installed";
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
        };
      };
      # Nothing for their to switch off: no popup, no settings page.
      "3rdparty".Extensions.${ublock} = {
        disableDashboard = true;
        disabledPopupPanel = true;
      };
      BlockAboutAddons = true;
      DisableFirefoxAccounts = true;
      # On so their site logins save once and they never retypes them; about:logins
      # stays reachable only because the filter blocks everything not listed.
      PasswordManagerEnabled = true;
      OfferToSaveLogins = true;
      OfferToSaveLoginsDefault = true;
      DisablePrivateBrowsing = true;
      DisableDeveloperTools = true;
      BlockAboutConfig = true;
      BlockAboutProfiles = true;
      DisableTelemetry = true;
      DisableFirefoxStudies = true;
      DisablePocket = true;
      DontCheckDefaultBrowser = true;
      OverrideFirstRunPage = "";
      OverridePostUpdatePage = "";
      FirefoxHome = {
        Search = true;
        TopSites = false;
        SponsoredTopSites = false;
        Highlights = false;
        Pocket = false;
        SponsoredPocket = false;
      };
    };
  };
}
