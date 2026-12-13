#!/usr/bin/env bash
# snowhush-try snow|rain|off: make the weather snow or rain now, so Snowhush
# starts as it would for real (home/pinnacle/config/snowhush.lua); off puts the
# real weather back. Clears the once-a-day guard and stops a run in progress.
set -euo pipefail

case "${1:-}" in
  snow) sky=Snow ;;
  rain) sky=Rain ;;
  storm) sky=Thunderstorm ;;
  off) sky= ;;
  *) echo "usage: snowhush-try snow|rain|storm|off" >&2; exit 2 ;;
esac

override="$HOME/.cache/weather-sky-override"
state="$HOME/.local/state/pinnacle/snowhush"

# state: "day ran|kind pid started hushed run-day"
if [[ -f $state ]]; then
  pid=$(sed -n 's/^[^|]*|[a-z]* \([0-9]*\).*/\1/p' "$state")
  if [[ -n $pid ]] && grep -qa snowhush "/proc/$pid/cmdline" 2>/dev/null; then
    kill -TERM "$pid"
  fi
  rm -f "$state"
fi

if [[ -n $sky ]]; then
  echo "$sky" > "$override"
else
  rm -f "$override"
fi

# a reload re-runs the weather feed at once, which starts Snowhush
systemctl --user reload pinnacle.service
if [[ -n $sky ]]; then
  echo "weather now reads $sky; Snowhush starts in ~10 s, falls 3 min. 'snowhush-try off' to undo."
else
  echo "real weather back; Snowhush stopped."
fi
