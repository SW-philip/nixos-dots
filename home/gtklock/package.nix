# `lock-touch`: gtklock with an on-screen keyboard. hyprlock takes over if
# gtklock can't start or crashes.
{ pkgs, fallback }:
let
  gtklock = pkgs.gtklock.overrideAttrs (old: {
    # The wrong-password line is hardcoded; take the snark line instead.
    # Upstream unlocks on SIGTERM, so stopping the unit that started it (every
    # hypridle restart) would open the screen. Unlock on SIGUSR1, as hyprlock does.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/source.c --replace-fail \
        'g_unix_signal_add(SIGTERM,' 'g_unix_signal_add(SIGUSR1,'
      substituteInPlace src/window.c --replace-fail '_("Login failed")' \
        'g_getenv("GTKLOCK_FAIL_TEXT") ? g_getenv("GTKLOCK_FAIL_TEXT") : _("Login failed")'

      # --idle-hide wakes only on keys and pointer motion, which a tap isn't, and
      # on-screen keys type straight into the field, so they never reset its timer.
      substituteInPlace src/window.c --replace-fail \
        'g_signal_connect(w->window, "motion-notify-event", G_CALLBACK(window_idle_motion), NULL);' \
        'g_signal_connect(w->window, "motion-notify-event", G_CALLBACK(window_idle_motion), NULL);
         gtk_widget_add_events(w->window, GDK_BUTTON_PRESS_MASK | GDK_TOUCH_MASK);
         g_signal_connect(w->window, "button-press-event", G_CALLBACK(window_idle_motion), NULL);
         g_signal_connect(w->window, "touch-event", G_CALLBACK(window_idle_motion), NULL);'
      substituteInPlace src/window.c --replace-fail \
        'g_signal_connect(w->input_field, "button-press-event", G_CALLBACK(entry_button_press), NULL);' \
        'g_signal_connect(w->input_field, "button-press-event", G_CALLBACK(entry_button_press), NULL);
         g_signal_connect_swapped(w->input_field, "changed", G_CALLBACK(gtklock_idle_show), gtklock);'
    '';
  });
  keyboard = pkgs.gtklock-virtkb-module.overrideAttrs (old: {
    # It draws itself shown even when the form starts hidden.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace source.c --replace-fail 'setup_virtual_keyboard(win);' \
        'setup_virtual_keyboard(win);
         if (gtklock->hidden) gtk_revealer_set_reveal_child(GTK_REVEALER(VIRTUAL_KEYBOARD(win)->revealer), FALSE);'

      # Seat the keys on one plate (#kbpanel) and slow the slide-in, so it
      # doesn't snap onto the wallpaper as loose tiles.
      substituteInPlace source.c --replace-fail \
        'gtk_container_add(GTK_CONTAINER(VIRTUAL_KEYBOARD(ctx)->revealer),' \
        'gtk_container_add(GTK_CONTAINER(kbpanel),'
      substituteInPlace source.c --replace-fail 'create_keys(ctx, &layouts[Landscape]);' \
        'create_keys(ctx, &layouts[Landscape]);
         GtkWidget *kbpanel = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
         gtk_widget_set_name(kbpanel, "kbpanel");
         gtk_container_add(GTK_CONTAINER(VIRTUAL_KEYBOARD(ctx)->revealer), kbpanel);'
      substituteInPlace source.c --replace-fail 'GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP);' \
        'GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP);
         gtk_revealer_set_transition_duration(GTK_REVEALER(VIRTUAL_KEYBOARD(ctx)->revealer), 350);'
    '';
  });
in
pkgs.writeShellScriptBin "lock-touch" ''
  mapfile -t lines < ${../../assets/snark-lines.txt}
  line="''${lines[RANDOM % ''${#lines[@]}]}"
  [[ -e "''${XDG_STATE_HOME:-$HOME/.local/state}/snark-off" ]] && line=""
  export GTKLOCK_FAIL_TEXT="$line"

  if [[ "$(cat "$HOME/.cache/quantum_clock/24h" 2>/dev/null)" = 1 ]]; then
    clock=%H:%M
  else
    clock="%-I:%M %p"
  fi
  background=()
  [[ -r "$HOME/.local/state/lock-bg.png" ]] && background=(-b "$HOME/.local/state/lock-bg.png")

  ${gtklock}/bin/gtklock \
    -m ${keyboard}/lib/gtklock/virtkb-module.so \
    -x ${./layout.ui} \
    -s "$HOME/.config/gtklock/style.css" \
    --start-hidden --idle-hide \
    -t "$clock" -D '%A, %d %B' "''${background[@]}" "$@" \
    || exec ${fallback}
''
