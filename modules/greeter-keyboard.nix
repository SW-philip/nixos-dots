# Squeekboard on the login screen while no Type Cover is attached. Runs inside
# the greeter's sway (modules/greetd.nix); preview: scripts/greeter-preview.sh.
{ pkgs }:
pkgs.writeShellScript "greeter-keyboard" ''
  export PATH="${pkgs.lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.systemd pkgs.sway pkgs.squeekboard ]}:$PATH"
  cover_names=''${GREETER_COVER_NAMES:-'/sys/class/input/*/name'}

  conf=$(mktemp -d)
  mkdir -p "$conf/glib-2.0/settings" "$conf/gtk-3.0"
  # squeekboard shows itself on text-field focus only with this set
  printf '[org/gnome/desktop/a11y/applications]\nscreen-keyboard-enabled=true\n' \
    > "$conf/glib-2.0/settings/keyfile"

  # The theme's colours, read as text: any local user can write this file, so it
  # is never sourced by the session that sees passwords.
  colour() { grep -m1 -oE "^(export )?$1=\"?#[0-9a-fA-F]{6}" /run/greeter/palette.sh 2>/dev/null | grep -oE '#[0-9a-fA-F]{6}'; }
  night=$(colour NIGHT) dusk=$(colour DUSK) light=$(colour LIGHT)
  if [[ -n $night && -n $dusk && -n $light ]]; then
    printf '%s\n' \
      "sq_view { background-color: $night; }" \
      "sq_button { color: $light; background: $dusk; }" \
      "sq_button:active { background: alpha($light, 0.16); }" > "$conf/gtk-3.0/gtk.css"
  fi

  pid=
  stop() { [[ -n $pid ]] && kill "$pid" 2>/dev/null; pid=; }
  while swaymsg -t get_version >/dev/null 2>&1; do
    # shellcheck disable=SC2086
    if grep -qsF "Type Cover Keyboard" $cover_names; then
      stop
    elif [[ -z $pid ]] || ! kill -0 "$pid" 2>/dev/null; then
      XDG_CONFIG_HOME="$conf" GSETTINGS_BACKEND=keyfile squeekboard & pid=$!
      # the password field already has focus, so ask for it outright
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        sleep 0.2
        busctl --user call sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b true >/dev/null 2>&1 && break
      done
    fi
    sleep 2
  done
  stop
  rm -rf "$conf"
''
