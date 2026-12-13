p:
# Floorp's chrome: the shared Firefox skin (menus, popups, URL dropdown) plus a
# floating-card layer. Later rules win the !important ties, so the layer only
# has to restate what it changes. Assumes Floorp's plain "proton" interface
# (home/floorp/default.nix); Lepton/Fluerial restyle the same elements.
import ../firefox/userChrome.css.nix p + ''

/* ══ Floorp: floating card ══════════════════════════════════ */
:root {
  --card-arc: ${p.ARC};
  --pill-arc: calc(${p.ARC} * 0.66);
  --card-gap: 6px;
  --hairline: color-mix(in srgb, ${p.LIGHT} 7%, transparent);
}

/* One continuous ground behind toolbars, rail and card: no seams. */
#navigator-toolbox,
#TabsToolbar,
#nav-bar,
#PersonalToolbar,
#browser,
#tabbrowser-tabbox,
#appcontent {
  background-color: ${p.NIGHT} !important;
  border: none !important;
  box-shadow: none !important;
}

/* ── The card ─────────────────────────────────────────────── */
#tabbrowser-tabbox {
  margin: 0 var(--card-gap) var(--card-gap) var(--card-gap) !important;
  border-radius: var(--card-arc) !important;
  overflow: clip !important;
  outline: 1px solid var(--hairline) !important;
  box-shadow: 0 6px 20px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP}) !important;
}

#tabbrowser-tabpanels,
.browserContainer,
.browserStack,
.browserStack > browser {
  border-radius: var(--card-arc) !important;
  background-color: ${p.MURK} !important;
}

/* ── Tabs: pills, close button only where it's useful ─────── */
#TabsToolbar { padding-inline: var(--card-gap) !important; }

.tabbrowser-tab { padding-inline: 2px !important; }

.tab-background {
  border-radius: var(--pill-arc) !important;
  margin-block: 5px !important;
  box-shadow: none !important;
}

.tabbrowser-tab[selected="true"] .tab-background {
  background-color: ${p.DUSK} !important;
  outline: 1px solid var(--hairline) !important;
  box-shadow: 0 1px 4px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_OUTER}) !important;
}

.tabbrowser-tab:not([selected]):hover .tab-background {
  background-color: ${p.MURK} !important;
}

.tabbrowser-tab:not([selected]):not(:hover) .tab-close-button,
.tabbrowser-tab[pinned] .tab-close-button {
  display: none !important;
}

.tab-close-button { border-radius: 50% !important; }

/* Pinned tabs and the attention dot pick up the accent. */
.tabbrowser-tab[pinned][selected="true"] .tab-background {
  box-shadow: inset 0 -2px 0 ${p.SUN} !important;
}

/* ── Nav bar: borderless URL field that lights up on focus ── */
#nav-bar { padding-block: 2px 6px !important; }

#urlbar,
#urlbar-background {
  background-color: ${p.DUSK} !important;
  border: 1px solid transparent !important;
  border-radius: var(--pill-arc) !important;
  box-shadow: none !important;
}

#urlbar:not([focused="true"]):hover #urlbar-background {
  background-color: ${p.GLOAM} !important;
}

#urlbar[focused="true"],
#urlbar[open] {
  border-color: transparent !important;
  box-shadow: none !important;
}

#urlbar[focused="true"] #urlbar-background,
#urlbar[open] #urlbar-background {
  background-color: ${p.MURK} !important;
  border-color: color-mix(in srgb, ${p.SUN} 55%, transparent) !important;
  box-shadow: 0 0 0 3px rgba(${p.SUN_RGB}, 0.12),
              0 8px 24px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP}) !important;
}

/* The open suggestions list hangs off the field as one rounded sheet. */
.urlbarView {
  border: none !important;
  border-radius: 0 0 var(--pill-arc) var(--pill-arc) !important;
  background-color: ${p.MURK} !important;
}

#identity-box > .identity-box-button,
#tracking-protection-icon-container {
  border-radius: calc(var(--pill-arc) - 2px) !important;
}

#nav-bar .toolbarbutton-1 > .toolbarbutton-icon,
#nav-bar .toolbarbutton-1 > .toolbarbutton-badge-stack {
  border-radius: var(--pill-arc) !important;
}

#nav-bar .toolbarbutton-1 {
  color: ${p.HORIZON} !important;
  fill: ${p.HORIZON} !important;
  background: transparent !important;
}

#nav-bar .toolbarbutton-1:hover { background: transparent !important; }

#nav-bar .toolbarbutton-1:hover > .toolbarbutton-icon,
#nav-bar .toolbarbutton-1:hover > .toolbarbutton-badge-stack {
  background-color: ${p.DUSK} !important;
  color: ${p.LIGHT} !important;
  fill: ${p.LIGHT} !important;
}

/* ── Bookmarks bar (shown on the new-tab page only) ───────── */
#PersonalToolbar { padding-inline: var(--card-gap) !important; }

/* ── Floorp panel sidebar: a bare icon rail beside the card ─ */
#panel-sidebar-select-box {
  background-color: ${p.NIGHT} !important;
  border: none !important;
  padding-inline: 2px !important;
}

#panel-sidebar-select-box toolbarbutton,
#panel-sidebar-select-box .toolbarbutton-1 {
  border-radius: var(--pill-arc) !important;
  color: ${p.HORIZON} !important;
  fill: ${p.HORIZON} !important;
}

#panel-sidebar-select-box toolbarbutton:hover,
#panel-sidebar-select-box .toolbarbutton-1:hover {
  background-color: ${p.DUSK} !important;
  color: ${p.LIGHT} !important;
  fill: ${p.LIGHT} !important;
}

/* An open panel is a second, narrower card. */
#panel-sidebar-box {
  margin: 0 0 var(--card-gap) var(--card-gap) !important;
  border: none !important;
  border-radius: var(--card-arc) !important;
  overflow: clip !important;
  outline: 1px solid var(--hairline) !important;
  background-color: ${p.DUSK} !important;
  box-shadow: 0 6px 20px rgba(${p.UMBRA_RGB}, ${p.UMBRA_A_DROP}) !important;
}

#panel-sidebar-header {
  background-color: ${p.DUSK} !important;
  border: none !important;
}

#panel-sidebar-splitter,
#panel-sidebar-overlay-splitter,
#sidebar-splitter {
  background: transparent !important;
  border: none !important;
  width: var(--card-gap) !important;
}

/* ── Workspaces button: quiet label, accent when open ─────── */
#workspaces-toolbar-button { color: ${p.HAZE} !important; }
#workspaces-toolbar-button[open] { color: ${p.SUN} !important; }
''
