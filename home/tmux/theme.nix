# Rosé Pine status bar for tmux. Generated from a palette-*.nix and deployed at
# runtime by drmis to ~/.config/tmux/theme.conf (re-sourced on theme switch).
# Mirrors the home/waybar/style.nix { p } pattern. No hardcoded hex.
{ p }:
let
  # Sessions attached over ssh swap the two accents (@remote is set by the hook below).
  pill = "#{?@remote,${p.MOON},${p.SUN}}";
  tab  = "#{?@remote,${p.SUN},${p.MOON}}";
in
''
# ── Status bar ───────────────────────────────────────────────
set -g status on
set -g status-interval 5
set -g status-justify left
set -g status-style "bg=${p.DUSK},fg=${p.LIGHT}"

set -g status-left-length 32
set -g status-left "#[fg=${p.NIGHT},bg=${pill},bold] #S #[fg=${pill},bg=${p.DUSK},nobold] "

# status-right: prefix-pending + copy-mode pills (native #{?...} format, so they
# live-switch with the palette), then date / time / host. Commas inside the
# conditional style blocks are escaped as #, per tmux format syntax.
set -g status-right-length 80
set -g status-right "#{?client_prefix,#[fg=${p.NIGHT}#,bg=${p.FLARE}#,bold] PREFIX #[default],}#{?pane_in_mode,#[fg=${p.NIGHT}#,bg=${p.SPOT}#,bold] COPY #[default],}#[fg=${p.HAZE}] %Y-%m-%d #[fg=${p.MOON}]%H:%M #[fg=${p.NIGHT},bg=${pill},bold] #(demo-mode host) "

setw -g window-status-separator ""
setw -g window-status-format "#[fg=${p.HORIZON},bg=${p.DUSK}] #I:#W "
setw -g window-status-current-format "#[fg=${p.NIGHT},bg=${tab},bold] #I:#W "

# A client whose process env carries SSH_CONNECTION is a remote attach.
# client-session-changed, not client-attached: ghostty's `new-session -t main`
# never fires client-attached; this one fires on attach, new -t and switch-client.
# q: shell-escapes the id: session ids look like $3, which sh would expand.
set-hook -gu client-attached
set-hook -g client-session-changed 'run-shell "grep -qaz ^SSH_CONNECTION= /proc/#{client_pid}/environ && tmux set -t #{q:session_id} @remote 1 || tmux set -t #{q:session_id} @remote 0"'

# ── Panes / messages / copy-mode ─────────────────────────────
set -g pane-border-style "fg=${p.FADE}"
set -g pane-active-border-style "fg=${pill}"
set -g message-style "bg=${p.FADE},fg=${p.LIGHT}"
set -g message-command-style "bg=${p.FADE},fg=${p.LIGHT}"
set -g mode-style "bg=${p.FADE},fg=${p.LIGHT}"
''
