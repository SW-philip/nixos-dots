p: ''
/* ── Reset Firefox chrome defaults ──────────────────────── */
:root {
  --toolbar-bgcolor: ${p.NIGHT} !important;
  --toolbar-color: ${p.LIGHT} !important;
  --tab-selected-bgcolor: ${p.DUSK} !important;
  /* Modern URL bar variables */
  --urlbar-box-bgcolor: ${p.FADE} !important;
  --urlbar-box-focus-bgcolor: ${p.FADE} !important;
  --urlbar-box-hover-bgcolor: ${p.GLOAM} !important;
  --urlbar-box-active-bgcolor: ${p.GLOAM} !important;
  --urlbar-popup-bgcolor: ${p.DUSK} !important;
  --urlbar-popup-color: ${p.LIGHT} !important;
  /* Legacy LWT variables — older Firefox builds still read these */
  --lwt-toolbar-field-background-color: ${p.FADE} !important;
  --lwt-toolbar-field-focus: ${p.FADE} !important;
  --lwt-toolbar-field-color: ${p.LIGHT} !important;
  --lwt-toolbar-field-focus-color: ${p.LIGHT} !important;
}

/* ── Tab bar ─────────────────────────────────────────────── */
#TabsToolbar {
  background-color: ${p.NIGHT} !important;
  border-bottom: 1px solid ${p.FADE} !important;
}

.tab-background {
  background-color: transparent !important;
  border-radius: 6px 6px 0 0 !important;
  border: none !important;
}

.tabbrowser-tab[selected="true"] .tab-background {
  background-color: ${p.DUSK} !important;
  box-shadow: inset 0 2px 0 ${p.SUN} !important;
}

.tabbrowser-tab:not([selected]):hover .tab-background {
  background-color: ${p.GLOAM} !important;
}

.tab-label {
  color: ${p.HAZE} !important;
}

.tabbrowser-tab[selected="true"] .tab-label {
  color: ${p.LIGHT} !important;
}

.tabbrowser-tab[attention] .tab-label {
  color: ${p.SPOT} !important;
}

/* ── Nav / URL bar ───────────────────────────────────────── */
#nav-bar {
  background-color: ${p.NIGHT} !important;
  border-bottom: 1px solid ${p.FADE} !important;
  box-shadow: none !important;
}

#urlbar {
  background-color: ${p.FADE} !important;
  border: 1px solid ${p.GLOAM} !important;
  border-radius: 8px !important;
  color: ${p.LIGHT} !important;
  -moz-appearance: none !important;
}

#urlbar[focused="true"],
#urlbar[open] {
  border-color: ${p.SUN} !important;
  box-shadow: 0 0 0 2px rgba(${p.SUN_RGB}, 0.25) !important;
}

/* -moz-appearance: none strips the native UA draw call that can paint white
   over background-color regardless of !important specificity. */
#urlbar-background {
  background-color: ${p.FADE} !important;
  -moz-appearance: none !important;
  border: none !important;
}

#urlbar[focused="true"] #urlbar-background,
#urlbar[open] #urlbar-background {
  background-color: ${p.FADE} !important;
}

#urlbar-input-container {
  background-color: transparent !important;
  color: ${p.LIGHT} !important;
}

#urlbar-input {
  color: ${p.LIGHT} !important;
  background-color: transparent !important;
  -moz-appearance: none !important;
}

#urlbar-input::placeholder {
  color: ${p.HORIZON} !important;
  opacity: 1 !important;
}

.urlbar-icon,
.urlbar-icon-wrapper {
  color: ${p.HORIZON} !important;
  fill: ${p.HORIZON} !important;
}

/* ── URL bar dropdown (suggestions panel) ────────────────── */
.urlbarView {
  background-color: ${p.DUSK} !important;
  color: ${p.LIGHT} !important;
  -moz-appearance: none !important;
  border: 1px solid ${p.FADE} !important;
  border-top: none !important;
  border-radius: 0 0 8px 8px !important;
}

.urlbarView-body-inner {
  background-color: transparent !important;
}

.urlbarView-results {
  background-color: transparent !important;
  padding: 4px !important;
}

.urlbarView-row {
  background-color: transparent !important;
  border-radius: 4px !important;
}

.urlbarView-row[selected],
.urlbarView-row:hover {
  background-color: ${p.GLOAM} !important;
}

.urlbarView-row-inner {
  color: ${p.LIGHT} !important;
}

.urlbarView-title,
.urlbarView-title-separator,
.urlbarView-secondary {
  color: ${p.HAZE} !important;
}

.urlbarView-url {
  color: ${p.MOON} !important;
}

.urlbarView-row[selected] .urlbarView-title,
.urlbarView-row[selected] .urlbarView-url,
.urlbarView-row[selected] .urlbarView-secondary {
  color: ${p.LIGHT} !important;
}

/* ── Menu bar (File/Edit/…) and its dropdowns ────────────── */
/* Hidden even when the profile has autohide=false (xulstore); the
   dropdown styling below still applies to the app-menu / context menus. */
#toolbar-menubar {
  visibility: collapse !important;
  background-color: ${p.NIGHT} !important;
  color: ${p.LIGHT} !important;
  -moz-appearance: none !important;
}

#main-menubar > menu {
  color: ${p.LIGHT} !important;
}

#main-menubar > menu:hover,
#main-menubar > menu[_moz-menuactive="true"],
#main-menubar > menu[open] {
  background-color: ${p.GLOAM} !important;
  color: ${p.LIGHT} !important;
}

menupopup,
panel[type="arrow"] {
  --panel-background: ${p.DUSK} !important;
  --panel-color: ${p.LIGHT} !important;
  --panel-border-color: ${p.FADE} !important;
}

menupopup menuitem,
menupopup menu {
  color: ${p.LIGHT} !important;
}

menupopup menuitem[_moz-menuactive="true"],
menupopup menu[_moz-menuactive="true"] {
  background-color: ${p.GLOAM} !important;
  color: ${p.LIGHT} !important;
}

menupopup menuitem[disabled="true"],
menupopup menu[disabled="true"] {
  color: ${p.HORIZON} !important;
}

menuseparator {
  border-color: ${p.FADE} !important;
}

/* ── Bookmarks / personal toolbar ────────────────────────── */
#PersonalToolbar {
  background-color: ${p.NIGHT} !important;
  border-bottom: 1px solid ${p.FADE} !important;
}

.bookmark-item > .toolbarbutton-text {
  color: ${p.HAZE} !important;
}

.bookmark-item:hover > .toolbarbutton-text {
  color: ${p.LIGHT} !important;
}

/* ── Toolbar buttons ─────────────────────────────────────── */
#nav-bar .toolbarbutton-1 {
  color: ${p.HAZE} !important;
  fill: ${p.HAZE} !important;
  border-radius: 6px !important;
}

#nav-bar .toolbarbutton-1:hover {
  background-color: ${p.GLOAM} !important;
  color: ${p.LIGHT} !important;
  fill: ${p.LIGHT} !important;
}

#nav-bar .toolbarbutton-1[open],
#nav-bar .toolbarbutton-1:active {
  background-color: ${p.GLOAM} !important;
  color: ${p.SUN} !important;
  fill: ${p.SUN} !important;
}

/* ── Sidebar ─────────────────────────────────────────────── */
#sidebar-box {
  background-color: ${p.DUSK} !important;
  border-right: 1px solid ${p.FADE} !important;
}

#sidebar-header {
  background-color: ${p.NIGHT} !important;
  color: ${p.LIGHT} !important;
  border-bottom: 1px solid ${p.FADE} !important;
}

/* ── Find bar ────────────────────────────────────────────── */
.findbar-container {
  background-color: ${p.FADE} !important;
  border-top: 1px solid ${p.GLOAM} !important;
}

.findbar-textbox {
  background-color: ${p.DUSK} !important;
  color: ${p.LIGHT} !important;
  border: 1px solid ${p.GLOAM} !important;
  border-radius: 4px !important;
}
''
