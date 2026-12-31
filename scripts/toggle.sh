#!/usr/bin/env bash
# toggle [-w APP_ID] COMMAND [ARG...]: start it, or close it if it is already open.
#
# Without -w, "open" means the process started here last time still runs, and closing ends
# it with everything it started: menus and scripts. With -w it means a window with that
# app id exists, whoever opened it, and closing asks the window: apps, which may have
# something to save or keep a process around without a window.
set -euo pipefail

app=""
if [ "${1:-}" = -w ]; then
  app=${2:?toggle: -w needs an app id}
  shift 2
fi
[ $# -gt 0 ] || { echo "usage: toggle [-w APP_ID] COMMAND [ARG...]" >&2; exit 2; }

# A scope of its own: started from the bar, it would otherwise die when the bar restarts.
# Both setsid and systemd-run exec in place, so $! is the command, leading its own group.
start() { setsid systemd-run --user --scope --quiet --collect -- "$@" >/dev/null 2>&1 & }

if [ -n "$app" ]; then
  if wlrctl toplevel find "app_id:$app" >/dev/null 2>&1; then
    exec wlrctl toplevel close "app_id:$app"
  fi
  start "$@"
  exit 0
fi

# A pid alone could be someone else's by now; with its start time it can't.
started() { local s; s=$(cat "/proc/$1/stat" 2>/dev/null) || return 1; read -ra s <<<"${s##*) }"; echo "${s[19]}"; }

dir="${XDG_RUNTIME_DIR:?}/toggle"
mkdir -p "$dir"
name="${1##*/} ${*:2}"
state="$dir/${name//\//_}"
exec 9>"$dir/lock"
flock 9
if read -r pid since 2>/dev/null <"$state" && [ "$(started "$pid")" = "$since" ]; then
  rm -f "$state"
  kill -- "-$pid"
  exit 0
fi
start "$@" 9>&-
echo "$! $(started $!)" >"$state"
