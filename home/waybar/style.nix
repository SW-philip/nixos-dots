{ p, l }:
let
  # Bar font: palette ARC + 2px. Parsed here so the 13px light-theme
  # sentinel in the palettes stays intact.
  fontBar = "${toString (builtins.fromJSON (builtins.replaceStrings ["px"] [""] p.ARC) + 2)}px";

  # ── Flat kit — same recipe as home/niri/swaync/style.nix ────────────
  # Flat palette fill + one hairline + one soft drop. The house hard-offset
  # survives only under a container shell.
  # Every tint is an alpha over LIGHT (light edge) or UMBRA_RGB (shadow) so
  # palette swaps need no per-theme logic.
  keyline     = "alpha(${p.LIGHT}, 0.15)";
  drop        = "0 2px 3px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP})";
  # Hover "lift" — same UMBRA_RGB drop, pushed further out (bigger offset +
  # blur) so a module reads as picking up off the bar rather than the
  # keycap-sinks-in physics used by swaync/lix-logout. Paired with a
  # matching margin shift so the chip visibly rises instead of just
  # growing its shadow in place.
  lift        = "0 4px 6px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP})";
  # Text half of the same lift — small offset + soft blur, same UMBRA_RGB alpha
  # as everything else. The module rises off a FADE fill close in value to
  # its own DUSK rest, so flat text reads as faded there; this is the
  # minimum shadow that reads as "lifted text" without going hard-offset/
  # no-blur (the old cutout-style themes' 1px 2px 0 look).
  liftText    = "0 1px 2px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP})";
  shellOffset = "3px 4px 0 0 rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP})";
  # LIGHT keyline shared with swaync's .control-center / .notification border.
  thread      = "alpha(${p.LIGHT}, 0.55)";

  # Faint fiber weave — shell grounds only now (it used to sit on every
  # module: invisible on dark themes, muddy on light ones). rect fill is
  # transparent so an unsupported filter degrades to nothing.
  fiber = ''url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='90' height='90'><filter id='paper'><feTurbulence type='fractalNoise' baseFrequency='0.75' numOctaves='2' result='noise'/><feColorMatrix type='matrix' values='0 0 0 0 0   0 0 0 0 0   0 0 0 0 0  0 0 0 0.06 0' in='noise' result='grain'/><feBlend mode='multiply' in='SourceGraphic' in2='grain'/></filter><rect width='100%25' height='100%25' filter='url(%23paper)' fill='transparent'/></svg>")'';
in
''
/* ============================================================
 * WAYBAR — flat restyle, shared vocabulary with swaync + sqlch-gui.
 * Flat palette fills, one LIGHT hairline, one soft UMBRA_RGB drop. The
 * house hard-offset lives only under a container shell (the top bar
 * as a screen-edge strip). No gradient, no text-shadow, no per-module
 * texture — fiber weave on shell grounds only. See
 * home/niri/swaync/style.nix for the same kit.
 * ============================================================ */

window#waybar {
  background-color: ${p.FADE};
  background-image: ${fiber};
  background-repeat: repeat;
  font-family: "Josefin Sans", "Hack Nerd Font", "HackNerdFont", "JetBrainsMono Nerd Font", "JetBrains Mono", "Noto Sans Mono", monospace;
  font-size: ${fontBar};
  color: ${p.LIGHT};
  box-shadow: ${shellOffset};
}

/* -----------------------------------------------------------------
   Generic module — flat chip: DUSK fill, LIGHT hairline, one drop.
   Leaf chip (13/3, diagonal — the J/S/G/K terminals), not card radius — same as swaync keycaps / gui rows.
   ----------------------------------------------------------------- */
.module {
  background-color: ${p.DUSK};
  color: ${p.LIGHT};
  padding: 4px 11px;
  /* GTK clips box-shadow rendering to the margin box, so the vertical
     margin must stay >= the drop's offset + spread or the shadow gets
     sliced at the edge — only the horizontal margin (chip-to-chip gap)
     was tightened here. */
  margin: 4px 3px;
  border: 1px solid ${keyline};
  border-radius: 13px 3px 13px 3px;
  box-shadow: ${drop};
  transition: margin 120ms ease-out, box-shadow 120ms ease-out;
}

/* FADE fill would equal the bar ground (hover erases the chip); brighten the
   hairline to thread instead — palette-proof, no fill change. Margin shift
   + deepened drop is the lift (see `lift` above); total margin box stays
   4+4=8px so neighbors don't reflow. */
.module:hover {
  background-color: ${p.FADE};
  color: ${p.LIGHT};
  border-color: ${thread};
  margin: 3px 3px 5px;
  box-shadow: ${lift};
  text-shadow: ${liftText};
}

/* -----------------------------------------------------------------
   Start button — the one accent element. Ink-on-accent, like
   sqlch-gui's active nav (the deliberate palette-rule exception).
   ----------------------------------------------------------------- */
#custom-start {
  color: ${p.NIGHT};
  background-color: ${p.SUN};
  letter-spacing: 0.04em;
  padding: 4px 16px;
  margin: 4px 5px;
  border: 1px solid ${keyline};
  border-radius: 13px 3px 13px 3px;
  box-shadow: ${drop};
  transition: margin 120ms ease-out, box-shadow 120ms ease-out;
}

/* CORONA is not reliably brighter than SUN (near-invisible on charcoal-cyan,
   a hue flip on some palettes); brighten the hairline instead. Same lift as
   .module:hover — margin box stays 4+4=8px. */
#custom-start:hover {
  border-color: ${thread};
  margin: 3px 5px 5px;
  box-shadow: ${lift};
  text-shadow: ${liftText};
}

/* -----------------------------------------------------------------
   Clock — always lit, it's the anchor.
   quantum_clock.py's modes swing from ~85px (moon, default) to ~500px
   (caliper's worst case). A min-width freeze sized to that max looked
   right on paper but was visibly wrong live — a mostly-empty ~500px
   box at rest. Fixed via placement instead (default.nix): clock+weather
   moved out of modules-center into modules-right, ahead of the stable
   modules, so their resize pushes against notification's fixed edge
   rather than recentering the whole cluster on the bar's midpoint.
   ----------------------------------------------------------------- */
#custom-clock { font-weight: 700; letter-spacing: 0.05em; color: ${p.LIGHT}; transition: opacity 300ms ease-in-out; }
/* the hourly surprise face swaps under this (quantum_clock.py SURPRISE_FADE) */
#custom-clock.dim { opacity: 0; }

/* -----------------------------------------------------------------
   Weather — bimodal, not just the resting "{icon} {temp}°F": clicking
   flips to a 3-day forecast summary (~450px). See #custom-clock above
   for why this isn't width-frozen either.
   ----------------------------------------------------------------- */
#custom-weather { color: ${p.HAZE}; }

/* -----------------------------------------------------------------
   Notification bell (swaync -swb) — dim at rest, accent when something
   is waiting, muted-slash when DND is on. Matches the volume module's
   rest/muted treatment.
   ----------------------------------------------------------------- */
#custom-notification                       { color: ${p.HAZE}; }
#custom-notification.notification          { color: ${p.SUN}; }
#custom-notification.inhibited-notification { color: ${p.SUN}; }
#custom-notification.dnd-none,
#custom-notification.dnd-notification,
#custom-notification.dnd-inhibited-none,
#custom-notification.dnd-inhibited-notification { color: ${p.HORIZON}; opacity: 0.55; }
#custom-notification:hover                 { color: ${p.LIGHT}; }
#custom-notification.notification:hover,
#custom-notification.dnd-notification:hover { color: ${p.FLARE}; }

/* -----------------------------------------------------------------
   Battery — neutral at rest, state color on hover
   ----------------------------------------------------------------- */
#custom-battery                { color: ${p.HAZE}; }
#custom-battery.full:hover     { color: ${p.MOON}; }
#custom-battery.high:hover     { color: #7ab3c0; }
#custom-battery.medium:hover   { color: #a0d44e; }
#custom-battery.low:hover      { color: ${p.AURORA}; }
#custom-battery.critical:hover { color: ${p.FLARE}; }

/* -----------------------------------------------------------------
   Volume — neutral at rest, thermal scale on hover
   ----------------------------------------------------------------- */
#custom-volume         { color: ${p.LIGHT}; }
#custom-volume.muted   { color: ${p.HORIZON}; opacity: 0.55; }

#custom-volume.muted:hover,
#custom-volume.vol-0:hover   { color: ${p.HORIZON}; }
#custom-volume.vol-5:hover   { color: #6e9aa8; }
#custom-volume.vol-10:hover  { color: #7ab3c0; }
#custom-volume.vol-15:hover  { color: #8ac8d4; }
#custom-volume.vol-20:hover  { color: ${p.MOON}; }
#custom-volume.vol-25:hover  { color: ${p.MOON}; }
#custom-volume.vol-30:hover  { color: ${p.MOON}; }
#custom-volume.vol-35:hover  { color: #7ecba8; }
#custom-volume.vol-40:hover  { color: #6dc99a; }
#custom-volume.vol-45:hover  { color: #5ec88c; }
#custom-volume.vol-50:hover  { color: #72cc6a; }
#custom-volume.vol-55:hover  { color: #a0d44e; }
#custom-volume.vol-60:hover  { color: ${p.SPOT}; }
#custom-volume.vol-65:hover  { color: #ddd028; }
#custom-volume.vol-70:hover  { color: #f0c020; }
#custom-volume.vol-75:hover  { color: ${p.SPOT}; }
#custom-volume.vol-80:hover  { color: #d94f3a; }
#custom-volume.vol-85:hover  { color: #c0302a; }
#custom-volume.vol-90:hover  { color: #b82020; }
#custom-volume.vol-95:hover  { color: #e0306a; }
#custom-volume.vol-100:hover { color: ${p.FLARE}; }

/* -----------------------------------------------------------------
   sqlch radio — status tint at rest
   ----------------------------------------------------------------- */
#custom-sqlch              { color: ${p.SUN}; min-width: 210px; }
#custom-sqlch.playing      { color: ${p.MOON}; }
#custom-sqlch.paused       { color: ${p.HAZE}; }
#custom-sqlch.remote       { font-style: italic; }
#custom-sqlch.idle         { color: ${p.HORIZON}; opacity: 0.6; }
#custom-sqlch.inactive     { color: ${p.HORIZON}; opacity: 0.55; }

/* -----------------------------------------------------------------
   Network — dim at rest, signal-strength color on hover
   ----------------------------------------------------------------- */
#custom-network                    { color: ${p.HAZE}; }
#custom-network.wifi.low:hover     { color: ${p.AURORA}; }
#custom-network.wifi.mid:hover     { color: ${p.SPOT}; }
#custom-network.wifi.high:hover    { color: #7ab3c0; }
#custom-network.wifi.full:hover    { color: ${p.MOON}; }
#custom-network.wired:hover        { color: ${p.MOON}; }
#custom-network.vpn                { color: ${p.LIGHT}; }
#custom-network.vpn:hover          { color: ${p.SUN}; }
#custom-network.offline            { opacity: 0.45; }
#custom-network.offline:hover      { opacity: 0.7; color: ${p.HORIZON}; }

/* -----------------------------------------------------------------
   Fleet — dim when everything is in step, warn/bad colour otherwise
   ----------------------------------------------------------------- */
#custom-fleet                      { color: ${p.HAZE}; }
#custom-fleet.warn                 { color: ${p.AURORA}; }
#custom-fleet.bad                  { color: ${p.FLARE}; }
#custom-fleet.stale                { color: ${p.HAZE}; opacity: 0.6; }
#custom-fleet.nosnap               { color: ${p.HAZE}; opacity: 0.45; }
#custom-sync                       { color: ${p.HAZE}; }
#custom-sync.warn                  { color: ${p.AURORA}; }
#custom-sync.bad                   { color: ${p.FLARE}; }
#custom-sync.stale                 { color: ${p.HAZE}; opacity: 0.6; }
#custom-sync.nosnap                { color: ${p.HAZE}; opacity: 0.45; }

/* -----------------------------------------------------------------
   Bluetooth — dim at rest, state color on hover
   ----------------------------------------------------------------- */
#custom-bluetooth      { color: ${p.HAZE}; }
#custom-bluetooth.off  { opacity: 0.45; }
#custom-bluetooth:hover { color: ${p.LIGHT}; }

/* -----------------------------------------------------------------
   KDE Connect — dim when offline/unpaired, state color on hover
   ----------------------------------------------------------------- */
#custom-kdeconnect                { color: ${p.HAZE}; }
#custom-kdeconnect.disconnected   { opacity: 0.45; }
#custom-kdeconnect.unpaired       { opacity: 0.45; }
#custom-kdeconnect:hover          { color: ${p.LIGHT}; }

/* -----------------------------------------------------------------
   tether (iPhone) — dim offline, MOON when fully linked, LIGHT with unread
   ----------------------------------------------------------------- */
#custom-tether                { color: ${p.HAZE}; }
#custom-tether.offline        { opacity: 0.45; }
#custom-tether.disconnected   { opacity: 0.45; }
#custom-tether.connected      { color: ${p.MOON}; }
#custom-tether.partial        { color: ${p.HAZE}; }
#custom-tether.unread         { color: ${p.LIGHT}; }
#custom-tether.call           { color: ${p.LIGHT}; }
#custom-tether:hover          { color: ${p.LIGHT}; }

/* -----------------------------------------------------------------
   lix-logout (power menu) — dim at rest, FLARE on hover
   ----------------------------------------------------------------- */
#custom-lix-logout       { color: ${p.LIGHT}; }
#custom-lix-logout:hover { color: ${p.FLARE}; }

/* -----------------------------------------------------------------
   Workspace label — a plain module (single label, no child buttons;
   clicking it cycles workspaces). Fixed min-width so it doesn't
   resize as names cycle.
   No hover rule: the ID selector outranks .module:hover — the label
   must not light up as the pointer crosses empty space.
   ----------------------------------------------------------------- */
#custom-niri-workspace {
  background-color: ${p.DUSK};
  color: ${p.LIGHT};
  font-weight: 700;
  border: 1px solid ${keyline};
  border-radius: 13px 3px 13px 3px;
  box-shadow: ${drop};
  margin: 4px 5px;
  padding: 4px 10px;
  /* 86px = glyph + space + "scratch" (the widest workspace name). */
  min-width: 86px;
}

#custom-niri-workspace.empty {
  /* Output has no active workspace (disconnected) — render nothing. */
  background: transparent;
  box-shadow: none;
  border: none;
  padding: 0;
  margin: 0;
  min-width: 0;
}

/* -----------------------------------------------------------------
   Tray
   ----------------------------------------------------------------- */
#tray > .passive          { -gtk-icon-effect: dim; }
#tray > .needs-attention  { -gtk-icon-effect: highlight; }

/* -----------------------------------------------------------------
   Pills — one chip wrapping several modules, segmented like a keycap
   tray. The group carries the chip look; its children drop theirs
   (id+class outranks .module:hover, so no lift inside a pill) and
   instead light an inset FADE segment on hover, so each member still
   reads as its own click target. Pill padding + segment padding = the
   plain .module's 4px, so a pill is the same height as a lone chip.
   ----------------------------------------------------------------- */
#pill-conn, #pill-sys, #pill-audio {
  background-color: ${p.DUSK};
  border: 1px solid ${keyline};
  border-radius: 7px;
  box-shadow: ${drop};
  margin: 4px 3px;
  padding: 2px;
}

#pill-conn .module, #pill-sys .module, #pill-audio .module,
#pill-conn .module:hover, #pill-sys .module:hover, #pill-audio .module:hover {
  background-color: transparent;
  border: none;
  border-radius: 5px;
  box-shadow: none;
  margin: 0;
  padding: 2px 9px;
}

#pill-conn .module:hover, #pill-sys .module:hover, #pill-audio .module:hover {
  background-color: ${p.FADE};
  text-shadow: ${liftText};
}

/* Divider between members. `* + *` because the group's children are
   anonymous eventbox wrappers around each module's label. */
#pill-conn > * + *, #pill-sys > * + *, #pill-audio > * + * {
  border-left: 1px solid ${keyline};
  margin-left: 2px;
  padding-left: 2px;
}

/* -----------------------------------------------------------------
   Tooltips
   ----------------------------------------------------------------- */
window.background.tooltip {
  background: ${p.DUSK};
  border-radius: 8px;
}

tooltip {
  background-color: ${p.DUSK};
  background-image: none;
  border: 1px solid ${keyline};
  border-radius: 8px;
  box-shadow: ${drop};
  padding: 4px 2px;
  margin: 0 3px 4px 0;
}

tooltip label {
  color: ${p.LIGHT};
  font-family: "Josefin Sans", "JetBrainsMono Nerd Font", monospace;
  font-size: 15px;
  padding: 3px 10px;
}
''
