# Ghostty terminal colour/font config. Generated from a palette and deployed by
# drmis to ~/.config/ghostty/config (alongside ghostty.css). No hardcoded hex.
{ p }:
''
  palette = 0=${p.FADE}
  palette = 1=${p.FLARE}
  palette = 2=${p.STAR}
  palette = 3=${p.SPOT}
  palette = 4=${p.MOON}
  palette = 5=${p.SUN}
  palette = 6=${p.METEOR}
  palette = 7=${p.LIGHT}
  palette = 8=${p.GLOAM}
  palette = 9=${p.FLARE}
  palette = 10=${p.STAR}
  palette = 11=${p.SPOT}
  palette = 12=${p.MOON}
  palette = 13=${p.SUN}
  palette = 14=${p.METEOR}
  palette = 15=${p.LIGHT}

  background = ${p.NIGHT}
  foreground = ${p.LIGHT}
  background-opacity = 0.80

  cursor-color = ${p.SUN}
  cursor-text = ${p.NIGHT}
  cursor-style = block
  cursor-style-blink = true
  shell-integration-features = no-cursor

  selection-background = ${p.GLOAM}
  selection-foreground = ${p.LIGHT}

  font-family = JetBrainsMono Nerd Font
  font-family = Symbols Nerd Font Mono

  window-padding-x = 14
  window-padding-y = 10
  window-decoration = false

  # Each window is its own session grouped into "main" (shared windows, independent current
  # window); the group session dies with its terminal, "main" itself survives detached.
  # A second window opens on a fresh tmux window so it doesn't land on the one already shown.
  command = shell:tmux new-session -d -s main 2>/dev/null; if [ -n "$(tmux list-clients 2>/dev/null)" ]; then exec tmux new-session -t main \; set destroy-unattached on \; new-window; else exec tmux new-session -t main \; set destroy-unattached on; fi

  split-divider-color = ${p.FADE}

  gtk-custom-css = ?ghostty.css

  # io_uring's idle waits count as iowait, so every open window showed up as
  # phantom disk pressure in vmstat/PSI. Benchmarks show no difference.
  async-backend = epoll
''
