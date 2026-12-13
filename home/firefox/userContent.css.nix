p: ''
/* ── about: pages and blank documents ───────────────────────── */
@-moz-document url("about:blank"), url("about:home"), url("about:newtab") {
  :root, html {
    background-color: ${p.NIGHT} !important;
    color: ${p.LIGHT} !important;
  }
  body {
    background-color: ${p.NIGHT} !important;
    color: ${p.LIGHT} !important;
  }
  a           { color: ${p.MOON} !important; }
  a:visited   { color: ${p.SUN} !important; }
  a:hover     { color: ${p.LIGHT} !important; }
}

/* ── Reader View ─────────────────────────────────────────────── */
@-moz-document url-prefix("about:reader") {
  body, .container, .content-width, .page {
    background-color: ${p.NIGHT} !important;
    color: ${p.LIGHT} !important;
  }
  h1, h2, h3, h4, h5, h6 {
    color: ${p.LIGHT} !important;
  }
  a         { color: ${p.MOON} !important; }
  a:visited { color: ${p.SUN} !important; }
  blockquote {
    border-left: 3px solid ${p.SUN} !important;
    color: ${p.HAZE} !important;
  }
  code, pre {
    background-color: ${p.DUSK} !important;
    color: ${p.METEOR} !important;
    border-radius: 4px !important;
    padding: 2px 4px !important;
  }
  .toolbar {
    background-color: ${p.DUSK} !important;
    color: ${p.LIGHT} !important;
    border-bottom: 1px solid ${p.FADE} !important;
  }
}

/* ── PDF viewer ──────────────────────────────────────────────── */
@-moz-document url-prefix("resource://pdf.js/") {
  body {
    background-color: ${p.FADE} !important;
  }
  #toolbarContainer, #secondaryToolbar {
    background-color: ${p.DUSK} !important;
    color: ${p.LIGHT} !important;
    border-bottom: 1px solid ${p.GLOAM} !important;
  }
  .toolbarButton, .secondaryToolbarButton {
    color: ${p.HAZE} !important;
  }
  .toolbarButton:hover, .secondaryToolbarButton:hover {
    background-color: ${p.GLOAM} !important;
    color: ${p.LIGHT} !important;
  }
  #viewerContainer {
    background-color: ${p.FADE} !important;
  }
}
''
