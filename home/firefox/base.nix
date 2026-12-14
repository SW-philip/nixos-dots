# Prefs and policies shared by every Gecko browser on prepko (Firefox, Floorp).
# Browser-specific and per-host prefs stay in each browser's module.
{ config }:
{
  settings = {
    # Restore the last session: the default (homepage) drops every tab and
    # session-cookie login on each quit, or when a waypipe launch's ssh dies.
    "browser.startup.page"               = 3;
    "browser.startup.homepage"           = "file://${config.home.homeDirectory}/.local/share/startpage/index.html";
    "privacy.resistFingerprinting"       = false;
    "privacy.clearOnShutdown.cookies"    = false;
    "privacy.clearOnShutdown.cache"      = false;
    "webgl.disabled"                     = false;
    # Built-in Mozilla VPN: while enabled, its toolbar button comes back every
    # launch however often it's removed. Proton VPN is the extension.
    "browser.ipProtection.enabled"       = false;
    "media.eme.enabled"                  = true;
    # Intel IPU6 (surface's built-in cams) floods raw V4L2 with junk nodes;
    # PipeWire is the only backend that enumerates USB webcams cleanly here.
    "media.webrtc.camera.allow-pipewire" = true;
    # drmis writes userChrome.css/userContent.css into each profile's chrome/.
    "toolkit.legacyUserProfileCustomizations.stylesheets" = true;

    "datareporting.healthreport.uploadEnabled"                        = false;
    "datareporting.policy.dataSubmissionEnabled"                      = false;
    "toolkit.telemetry.unified"                                       = false;
    "browser.ping-centre.telemetry"                                   = false;
    "browser.newtabpage.activity-stream.feeds.telemetry"              = false;
    "browser.newtabpage.activity-stream.telemetry"                    = false;
    "browser.newtabpage.activity-stream.showSponsored"                = false;
    "browser.newtabpage.activity-stream.showSponsoredTopSites"        = false;

    # Crash reporter
    "breakpad.reportURL"                       = "";
    "browser.tabs.crashReporting.sendReport"   = false;
  };

  policies = {
    DisableTelemetry        = true;
    DisableFirefoxStudies   = true;
    DisablePocket           = true;
    DontCheckDefaultBrowser = true;
    OverrideFirstRunPage    = "";
    OverridePostUpdatePage  = "";
    FirefoxHome = {
      Search             = true;
      TopSites           = false;
      SponsoredTopSites  = false;
      Highlights         = false;
      Pocket             = false;
      SponsoredPocket    = false;
    };
  };
}
