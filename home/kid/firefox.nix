# Their Firefox: everything blocked except a curated allowlist, family DoH, locked.
{ pkgs, lib, allThemes, ... }:
let
  moon = allThemes.indigo-rose.palette;

  # HARD RULE: NO YouTube, and NO creator / influencer / "channel" sites — EVER.
  # Curated educational sites for their age only, each its own tile and its own
  # WebsiteFilter exceptions (`allow`), so the two can't drift apart. The filter
  # gates pages, not a page's images and scripts, so a site's CDNs need no entry.
  sites = [
    { name = "PBS Kids";          icon = "📺"; url = "https://pbskids.org/";
      allow = [ "pbskids.org" "*.pbskids.org" ]; }
    { name = "Starfall";          icon = "⭐"; url = "https://www.starfall.com/h/";
      allow = [ "www.starfall.com" "*.starfall.com" ]; }
    # Subscription; the rest are free.
    { name = "ABCmouse";          icon = "🐭"; url = "https://www.abcmouse.com/";
      allow = [ "abcmouse.com" "*.abcmouse.com" ]; }
    { name = "Khan Academy";      icon = "🎓"; url = "https://www.khanacademy.org/";
      allow = [ "learn.khanacademy.org" "*.khanacademy.org" ]; }
    # Usborne Foundation (charity): phonics game.
    { name = "Teach Your Monster"; icon = "👾"; url = "https://www.teachyourmonster.org/";
      # Login redirects through the old .com before landing back on .org.
      allow = [ "teachyourmonster.org" "*.teachyourmonster.org" "teachyourmonstertoread.com" "*.teachyourmonstertoread.com" ]; }
    # Sesame Workshop (nonprofit).
    { name = "Sesame Street";     icon = "🍪"; url = "https://www.sesamestreet.org/";
      allow = [ "sesamestreet.org" "*.sesamestreet.org" ]; }
    { name = "NASA Space Place";  icon = "🚀"; url = "https://spaceplace.nasa.gov/";
      allow = [ "spaceplace.nasa.gov" ]; }
    { name = "Nat Geo Kids";      icon = "🦁"; url = "https://kids.nationalgeographic.com/";
      allow = [ "kids.nationalgeographic.com" ]; }
    # Vikidia, not Wikipedia — an encyclopedia actually written for kids (~8-13),
    # not just Wikipedia with simpler words. Full Wikipedia was pulled
    # deliberately: the kid is sharp enough to wiki-walk from any article into
    # genuinely dark subject matter in a couple clicks, which Vikidia's
    # curated/kid-authored scope doesn't have.
    { name = "Vikidia";           icon = "📖"; url = "https://vikidia.org/";
      allow = [ "vikidia.org" "*.vikidia.org" ]; }
  ];
  rows = (builtins.length sites + 2) / 3;
  tile = s: ''<a class="tile" href="${s.url}"><span class="icon">${s.icon}</span>${s.name}</a>'';

  # Firefox's homepage: one tile per site. Plain https:// links, so no launcher/GIO
  # involved — Firefox just navigates, same as any normal link click.
  sitesHtml = pkgs.writeText "kid-sites.html" ''
    <!DOCTYPE html>
    <html>
    <head>
    <meta charset="utf-8">
    <style>
      html, body {
        margin: 0; height: 100%;
        background: ${moon.PIT};
        font-family: sans-serif;
      }
      /* Tiles sized from the window, not in pixels, so all of them fit at the laptop
         scale and at tablet mode's bigger one, landscape or portrait. */
      body {
        display: flex; align-items: center; justify-content: center;
        --cols: 3;
        --rows: ${toString rows};
        --gap: 3vmin;
        --w: min(calc((100vw - (var(--cols) + 1) * var(--gap)) / var(--cols)),
                 calc((100vh - (var(--rows) + 1) * var(--gap)) / var(--rows) * 1.2));
      }
      .tiles {
        display: grid; grid-template-columns: repeat(var(--cols), var(--w));
        gap: var(--gap);
      }
      a.tile {
        display: flex; flex-direction: column; align-items: center; justify-content: center;
        width: var(--w); height: calc(var(--w) / 1.2);
        box-sizing: border-box;
        border-radius: calc(var(--w) * 0.12);
        background: ${moon.PIT_SURFACE};
        border: calc(var(--w) * 0.02) solid ${moon.HORIZON};
        color: ${moon.LIGHT};
        text-decoration: none;
        font-size: calc(var(--w) * 0.1);
        font-weight: bold;
        text-align: center;
      }
      a.tile .icon { font-size: calc(var(--w) * 0.3); margin-bottom: calc(var(--w) * 0.04); }
      a.tile:active { background: ${moon.SUN}; border-color: ${moon.SUN}; }
    </style>
    </head>
    <body>
      <div class="tiles">
        ${lib.concatMapStringsSep "\n        " tile sites}
      </div>
    </body>
    </html>
  '';
in
{
  ########################################
  # Firefox — locked by enterprise policy. Everything is blocked except the
  # curated allowlist below.
  #
  # HARD RULE: NO YouTube, and NO creator / influencer / "channel" sites — EVER.
  # The block-everything-except model enforces this by default. Do NOT add
  # youtube.com, youtubekids.com, or any creator channel to the Exceptions.
  # Curated educational sites only. Re-verify on every edit.
  ########################################
  # Their existing profile, adopted in place so their site logins survive.
  # profiles.ini predates Home Manager managing it, hence force; so does the
  # userContent.css drmis wrote here back when they was on niri.
  home.file.".mozilla/firefox/profiles.ini".force = true;
  home.file.".mozilla/firefox/rpu9mkd5.default/user.js".force = true;
  home.file.".mozilla/firefox/rpu9mkd5.default/chrome/userContent.css".force = true;

  programs.firefox = {
    enable = true;
    configPath = ".mozilla/firefox";
    profiles.default = {
      id = 0;
      path = "rpu9mkd5.default";
      isDefault = true;
      settings."toolkit.legacyUserProfileCustomizations.stylesheets" = true;
      # Without this Firefox treats a finger drag on a game as a page pan: the
      # game gets a few moves, then pointercancel, and the piece stops.
      userContent = ''
        canvas { touch-action: none !important; }
      '';
    };
    policies = {
      WebsiteFilter = {
        Block = [ "<all_urls>" ];
        Exceptions = lib.concatMap (site: lib.concatMap (host: [ "https://${host}/*" "http://${host}/*" ]) site.allow) sites ++ [
          # <all_urls> includes file://, so their start page needs its own exception.
          # Only that one page: a bare file:///* lets their browse the filesystem.
          "file://${sitesHtml}"
        ];
      };

      # Open straight to a tile page for every allowed site, matching
      # the dashboard's look, instead of dropping the kid onto just one of them
      # with no way to reach the others short of typing a URL.
      Homepage = {
        URL = "file://${sitesHtml}";
        StartPage = "homepage";
        Locked = true;
      };
      NewTabPage = false;

      # Every kill of the firefox process (niri close-window, service
      # restart, anything short of the app's own Quit) counts as an
      # unclean shutdown. Without this, that trips Firefox's own "Restore
      # Session?" prompt on next launch, sitting between the kid and the
      # homepage instead of the tile page loading straight away — confirmed
      # live after closing/relaunching the window during this fix.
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
      ExtensionSettings."*".installation_mode = "blocked";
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
