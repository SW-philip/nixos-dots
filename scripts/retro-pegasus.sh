#!/usr/bin/env bash
# retro-pegasus <rom dir>: Pegasus showing one console.

dir="${1:-}"
if [ -z "$dir" ] || [ ! -d "/srv/roms/$dir" ]; then
  echo "retro-pegasus: no such rom dir: /srv/roms/${dir}" >&2
  exit 1
fi

main="$HOME/.config/pegasus-frontend"
base="$HOME/.local/share/retro-tiles/$dir/cfg"
mkdir -p "$base/pegasus-frontend"

# XDG_CONFIG_HOME moves every emulator Pegasus spawns too, so expose the
# real config dir's other entries (retroarch.cfg, dolphin-emu, ...).
shopt -s nullglob dotglob
for e in "$HOME/.config"/*; do
  name="$(basename "$e")"
  [ "$name" = "pegasus-frontend" ] && continue
  # A real (non-link) entry here would make ln -n nest the link inside it.
  if [ -e "$base/$name" ] && [ ! -L "$base/$name" ]; then continue; fi
  ln -sfn "$e" "$base/$name"
done
shopt -u nullglob dotglob

echo "/srv/roms/$dir" > "$base/pegasus-frontend/game_dirs.txt"
# Copied, not linked: Pegasus rewrites settings.txt on exit.
cp -f "$main/settings.txt" "$base/pegasus-frontend/settings.txt"
ln -sfn "$main/themes" "$base/pegasus-frontend/themes"
ln -sfn "$main/favorites.txt" "$base/pegasus-frontend/favorites.txt"

exec env XDG_CONFIG_HOME="$base" pegasus-fe
