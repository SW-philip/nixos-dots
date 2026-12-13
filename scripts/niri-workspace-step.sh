#!/usr/bin/env bash
# Mod+Tab under niri: step through the named workspaces only, wrapping, like
# Pinnacle's five tags. niri always keeps one empty workspace after the last,
# and plain focus-workspace-down lands on it.
# Usage: niri-workspace-step next|prev [take]   (take: carry the focused column)
set -euo pipefail

dir=${1:?next|prev}
take=${2:-}

out=$(niri msg --json focused-output | jq -r '.name')
target=$(niri msg --json workspaces | jq -r --arg out "$out" --arg dir "$dir" '
  ([.[] | select(.output == $out and .name != null)] | sort_by(.idx)) as $n
  | ($n | length) as $len
  | if $len == 0 then empty
    else
      ($n | map(.is_active) | index(true)) as $i
      | if $i == null then (if $dir == "next" then $n[0] else $n[-1] end).name
        elif $dir == "next" then $n[($i + 1) % $len].name
        else $n[($i - 1 + $len) % $len].name
        end
    end')

# An output with no named workspaces (the second monitor) keeps niri's own stepping.
if [ -z "$target" ]; then
  step=$([ "$dir" = next ] && echo down || echo up)
  if [ -n "$take" ]; then
    exec niri msg action "move-column-to-workspace-$step"
  fi
  exec niri msg action "focus-workspace-$step"
fi

if [ -n "$take" ]; then
  niri msg action move-column-to-workspace "$target"
fi
exec niri msg action focus-workspace "$target"
