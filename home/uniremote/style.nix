# uniremote GTK4/libadwaita override — regenerated per-theme by drmis, deployed
# to ~/.config/uniremote/style.css and loaded by the app at USER priority (not
# ~/.config/gtk-4.0/gtk.css, which every other GTK4 app would also inherit).
# Same vocabulary as home/waybar/style.nix + home/eww/eww.scss: FADE shell,
# DUSK chips, MOON keylines (art deco, as eww), UMBRA_RGB drop, SUN/NIGHT the one accent.
{ p }:
let
  keyline = "alpha(${p.MOON}, 0.35)";
  edge    = "alpha(${p.MOON}, 0.5)";
  bevel   = "inset 0 1px 0 alpha(${p.LIGHT}, 0.12)";
  thread  = "alpha(${p.LIGHT}, 0.55)";
  drop    = "${bevel}, 0 2px 3px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP})";
  lift    = "${bevel}, 0 2px 3px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP}), 0 0 0 1px alpha(${p.LIGHT}, 0.18)";
in
''
  @define-color window_bg_color ${p.FADE};
  @define-color window_fg_color ${p.LIGHT};
  @define-color view_bg_color ${p.FADE};
  @define-color view_fg_color ${p.LIGHT};
  @define-color headerbar_bg_color ${p.FADE};
  @define-color headerbar_fg_color ${p.LIGHT};
  @define-color popover_bg_color ${p.DUSK};
  @define-color popover_fg_color ${p.LIGHT};
  @define-color dialog_bg_color ${p.FADE};
  @define-color dialog_fg_color ${p.LIGHT};
  @define-color card_bg_color ${p.DUSK};
  @define-color card_fg_color ${p.LIGHT};
  @define-color accent_bg_color ${p.SUN};
  @define-color accent_fg_color ${p.NIGHT};
  @define-color accent_color ${p.SUN};
  @define-color destructive_bg_color ${p.FLARE};
  @define-color destructive_fg_color ${p.NIGHT};

  * {
      font-family: "Josefin Sans", "DejaVu Sans", sans-serif;
      text-shadow: none;
  }

  /* Chips: mirrors waybar .module / eww .chip. */
  button {
      background-image: none;
      background-color: ${p.DUSK};
      color: ${p.LIGHT};
      border: 1px solid ${edge};
      border-radius: 13px 3px 13px 3px;
      min-height: 28px;
      min-width: 28px;
      margin: 4px 3px;
      padding: 2px 8px;
      box-shadow: ${drop};
      transition: background-color 120ms ease-out, border-color 120ms ease-out,
                  box-shadow 120ms ease-out;
  }

  button:hover {
      background-color: ${p.FADE};
      border-color: ${thread};
      box-shadow: ${lift};
  }

  button:active {
      background-color: alpha(${p.SUN}, 0.15);
      border-color: ${p.SUN};
      box-shadow: inset 0 1px 3px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_HOVER});
  }

  /* Circular (pill) buttons keep their pill proportions as a leaf: big round corners on one diagonal. */
  button.circular {
      border-radius: 18px 4px 18px 4px;
  }

  button.suggested-action {
      background-color: ${p.SUN};
      color: ${p.NIGHT};
  }

  /* Roku remote: ~25% larger keys than the generic chip (28px min), still compact.
     Tablet CSS below is more specific and keeps its own larger sizes. */
  .ur-roku button.ur-key {
      min-height: 36px;
      min-width: 36px;
      padding: 4px 12px;
      -gtk-icon-size: 20px;
  }

  /* Retro touchpad and its scroll strip. */
  .ur-pad {
      min-height: 120px;
      background-color: alpha(${p.MOON}, 0.08);
      border: 1px solid ${keyline};
      border-radius: 18px 4px 18px 4px;
  }

  /* Channels pane: attached to the remote's right edge. */
  .ur-pane {
      border-left: 1px solid ${keyline};
  }

  .ur-pane-heading {
      font-size: 10px;
      letter-spacing: 0.4em;
      color: ${p.MOON};
      margin: 8px 4px 2px 4px;
  }

  button.ur-chan {
      margin: 0;
      padding: 4px 10px;
      border-radius: 16px 4px 16px 4px;
  }

  button.ur-chan-star {
      margin: 0;
      min-width: 32px;
      padding: 4px 8px;
      border-radius: 13px 3px 13px 3px;
  }

  /* Header toggle for the channels pane: same checked look as the folder tabs. */
  button.ur-chip:checked {
      background-color: ${p.MOON};
      border-color: ${p.MOON};
      color: ${p.NIGHT};
  }

  button.destructive-action {
      background-color: ${p.FLARE};
      color: ${p.NIGHT};
  }

  /* Dialog headerbars and toasts keep libadwaita's flat buttons, not chips. */
  headerbar button,
  headerbar button:hover,
  headerbar button:active,
  toast button,
  toast button:hover,
  toast button:active {
      background-color: transparent;
      border-color: transparent;
      box-shadow: none;
      margin: 0;
  }

  headerbar button:hover,
  toast button:hover {
      background-color: alpha(${p.LIGHT}, 0.1);
  }

  /* Header ------------------------------------------------------ */
  .ur-header {
      padding: 10px 12px 0 12px;
  }

  .ur-nameplate {
      font-size: 10px;
      letter-spacing: 0.4em;
      color: ${p.MOON};
  }

  .ur-plate {
      padding: 6px 2px 10px 2px;
  }

  .ur-led {
      min-width: 9px;
      min-height: 9px;
      border-radius: 9999px;
      background-color: ${p.LIGHT};
      box-shadow: 0 0 6px alpha(${p.LIGHT}, 0.6);
  }

  .ur-plate.offline .ur-led {
      background-color: transparent;
      border: 1px solid ${p.HAZE};
      box-shadow: none;
  }

  .ur-name {
      font-size: 17px;
      letter-spacing: 0.04em;
  }

  .ur-plate.offline .ur-name {
      color: ${p.HAZE};
  }

  .ur-status {
      font-size: 12px;
      font-style: italic;
      color: ${p.HAZE};
  }

  /* Folder tabs: active tab is SUN and its border runs into .ur-body. */
  .ur-tabs {
      margin-top: 2px;
  }

  button.ur-tab {
      margin: 0;
      min-height: 30px;
      padding: 4px 0;
      border-bottom-width: 0;
      border-radius: 16px 4px 0 0;
      background-color: ${p.DUSK};
      color: ${p.HAZE};
      letter-spacing: 0.2em;
      box-shadow: none;
  }

  button.ur-tab:hover {
      margin: 0;
      background-color: ${p.DUSK};
      box-shadow: none;
  }

  button.ur-tab:checked {
      background-color: ${p.MOON};
      border-color: ${p.MOON};
      color: ${p.NIGHT};
  }

  .ur-body {
      border-top: 1px solid ${p.MOON};
      border-bottom: 1px solid ${keyline};
      border-left: 1px solid ${keyline};
      border-right: 1px solid ${keyline};
  }

  toast {
      background-color: ${p.DUSK};
      color: ${p.LIGHT};
      border: 1px solid ${keyline};
      border-radius: 13px 3px 13px 3px;
  }

  /* Tablet mode (Type Cover detached): mirrors eww .ledger-bar.tablet .chip. */
  window.tablet .ur-header button,
  window.tablet .ur-body button {
      font-size: 19px;
      min-height: 56px;
      min-width: 56px;
      padding: 11px 24px;
      border-radius: 16px 4px 16px 4px;
  }

  window.tablet .ur-header button.circular,
  window.tablet .ur-body button.circular {
      border-radius: 28px 6px 28px 6px;
  }

  window.tablet .ur-header button.ur-tab {
      min-height: 46px;
      padding: 8px 0;
      border-radius: 16px 4px 0 0;
  }

  window.tablet .ur-name {
      font-size: 21px;
  }

  window.tablet .ur-status {
      font-size: 14px;
  }
''
