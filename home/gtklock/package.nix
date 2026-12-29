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

      # Weather and battery labels, filled from lock-info once a minute.
      substituteInPlace src/window.c --replace-fail \
        'void window_update_clock(struct Window *ctx) {' \
        'static void window_update_info(struct Window *ctx) {
           static const char *names[] = { "weather", "battery" };
           static char *text[2];
           static gint64 next = 0;
           gint64 now = g_get_monotonic_time();
           if(now >= next) {
             next = now + 60 * G_USEC_PER_SEC;
             for(int i = 0; i < 2; i++) {
               char *argv[] = { "${pkgs.coreutils}/bin/timeout", "2", "${pkgs.lib.getExe pkgs.lock-info}", (char *)names[i], NULL };
               g_clear_pointer(&text[i], g_free);
               g_spawn_sync(NULL, argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, &text[i], NULL, NULL, NULL);
               if(text[i]) g_strchomp(text[i]);
             }
           }
           for(int i = 0; i < 2; i++) {
             GtkWidget *label = g_object_get_data(G_OBJECT(ctx->window), names[i]);
             if(label) gtk_label_set_text(GTK_LABEL(label), text[i] ? text[i] : "");
           }
         }

         void window_update_clock(struct Window *ctx) {
           window_update_info(ctx);'
      substituteInPlace src/window.c --replace-fail 'window_update_clock(w);' \
        'g_object_set_data(G_OBJECT(w->window), "weather", gtk_builder_get_object(builder, "weather-label"));
         g_object_set_data(G_OBJECT(w->window), "battery", gtk_builder_get_object(builder, "battery-label"));
         window_update_clock(w);'
    '';
  });
  keyboard = pkgs.gtklock-virtkb-module.overrideAttrs (old: {
    # It comes up with the form on any wake, Type Cover keys and trackpad
    # included. Show it only once the screen itself is pressed; idle still hides it.
    postPatch = (old.postPatch or "") + ''
      substituteInPlace source.c --replace-fail \
        '// Handle focus change to setup the keyboard' \
        'static void screen_pressed(GtkGesture *gesture, gint n, gdouble x, gdouble y, gpointer data) {
           struct Window *win = data;
           const GdkEvent *event = gtk_gesture_get_last_event(gesture,
             gtk_gesture_single_get_current_sequence(GTK_GESTURE_SINGLE(gesture)));
           GdkDevice *device = event ? gdk_event_get_source_device(event) : NULL;
           if (!device || !MODULE_DATA(win)) return;
           GdkInputSource source = gdk_device_get_source(device);
           if (source == GDK_SOURCE_TOUCHSCREEN || source == GDK_SOURCE_PEN)
             gtk_revealer_set_reveal_child(GTK_REVEALER(VIRTUAL_KEYBOARD(win)->revealer), TRUE);
         }

         // Handle focus change to setup the keyboard'
      # Capture phase, so a press on the password field counts too.
      substituteInPlace source.c --replace-fail 'setup_virtual_keyboard(win);' \
        'gboolean shown = MODULE_DATA(win) &&
           gtk_revealer_get_reveal_child(GTK_REVEALER(VIRTUAL_KEYBOARD(win)->revealer));
         setup_virtual_keyboard(win);
         gtk_revealer_set_reveal_child(GTK_REVEALER(VIRTUAL_KEYBOARD(win)->revealer), shown);
         if (!g_object_get_data(G_OBJECT(win->window), "kb-press")) {
           GtkGesture *press = gtk_gesture_multi_press_new(win->window);
           gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(press), GTK_PHASE_CAPTURE);
           g_signal_connect(press, "pressed", G_CALLBACK(screen_pressed), win);
           g_object_set_data_full(G_OBJECT(win->window), "kb-press", press, g_object_unref);
         }'
      substituteInPlace source.c --replace-fail \
        'void on_idle_show(struct GtkLock *gtklock) {' \
        'void on_idle_show(struct GtkLock *gtklock) {
           return; // screen_pressed does it'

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
         gtk_revealer_set_transition_duration(GTK_REVEALER(VIRTUAL_KEYBOARD(ctx)->revealer), 350);
         g_signal_connect(VIRTUAL_KEYBOARD(ctx)->revealer, "notify::reveal-child", G_CALLBACK(keys_toggled), ctx);'

      # The stylesheet clears room for the keys by this class.
      substituteInPlace source.c --replace-fail \
        'static void setup_virtual_keyboard(struct Window *ctx) {' \
        'static void keys_toggled(GtkRevealer *revealer, GParamSpec *pspec, gpointer data) {
           GtkStyleContext *style = gtk_widget_get_style_context(((struct Window *)data)->window);
           if (gtk_revealer_get_reveal_child(revealer)) gtk_style_context_add_class(style, "keyboard");
           else gtk_style_context_remove_class(style, "keyboard");
         }

         static void setup_virtual_keyboard(struct Window *ctx) {'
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

  ${gtklock}/bin/gtklock \
    -m ${keyboard}/lib/gtklock/virtkb-module.so \
    -x ${./layout.ui} \
    -s "$HOME/.config/gtklock/style.css" \
    --start-hidden --idle-hide \
    -t "$clock" -D '%A, %d %B' "$@" \
    || exec ${fallback}
''
