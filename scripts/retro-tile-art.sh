#!/usr/bin/env bash
# Env from modules/retro-tiles.nix: TILE_FADE/SCORE/HALL (colors), TILE_FONT, TILE_DESKTOP_LOGO,
# TILE_SYSTEMS (one `dir<TAB>label<TAB>logo names` line per console).

# Art is cosmetic: never fail the unit over a missing input.
set +e

out="$HOME/.local/share/retro-tiles/art"
mkdir -p "$out" || exit 0

COVERS=()
covers_of() {
  local all=()
  mapfile -d "" -t all < <(find "/srv/roms/$1/media/covers" -maxdepth 1 -type f \
    \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \) -print0 2>/dev/null | sort -z)
  COVERS=("${all[@]:0:4}")
}

# card <dest> <label> <base-image-or-empty> [cover...]
card() {
  local dest="$1" label="$2" base="$3" tmp i x y c
  shift 3
  tmp="$(mktemp -p "$out" .tile.XXXXXX.png)" || return 0

  local name logodir lf=() n f
  name="$(basename "$dest" .png)"
  logodir="$HOME/.config/pegasus-frontend/themes/gameOS/assets/images/logospng"
  local logoh=120
  if [ -f "$HOME/.local/share/retro-tiles/logos/$name.png" ]; then
    lf=("$HOME/.local/share/retro-tiles/logos/$name.png")
  elif [ -n "${LOGO_FILE:-}" ]; then
    lf=("$LOGO_FILE")
    logoh=150
  else
    for n in "${LOGOS[@]}"; do
      f="$logodir/$n.png"
      if [ -f "$f" ]; then lf+=("$f"); fi
    done
  fi

  local bandbg=(-fill "$TILE_FADE" -draw "rectangle 0,540 1280,720")
  local bandtext=(
    "(" -background none -fill "$TILE_LIGHT" -font "$TILE_FONT" -pointsize 72
        -gravity center -size 1200x "caption:$label" ")"
    -gravity center -geometry +0+270 -composite
  )
  local bandend=(-define 'png:exclude-chunks=date,time')

  # One logo fills a 1100x120 box; two (gc + wii) get 530x120 each with a 40px gap.
  local bandlogo=()
  if [ "${#lf[@]}" -eq 1 ]; then
    bandlogo=(
      "(" "${lf[0]}[0]" -background none -filter Lanczos -resize "1100x$logoh" ")"
      -gravity center -geometry +0+270 -composite
    )
  elif [ "${#lf[@]}" -eq 2 ]; then
    bandlogo=(
      "(" "(" "${lf[0]}[0]" -background none -filter Lanczos -resize 530x120
              -gravity center -extent 530x120 +repage ")"
          "(" -size 40x120 xc:none ")"
          "(" "${lf[1]}[0]" -background none -filter Lanczos -resize 530x120
              -gravity center -extent 530x120 +repage ")"
          +append +repage ")"
      -gravity center -geometry +0+270 -composite
    )
  fi

  local args
  if [ -n "$base" ] && [ -f "$base" ]; then
    args=("${base}[0]" -resize "1280x720^" -gravity center -extent 1280x720 +gravity)
  else
    args=(-size 1280x720 "xc:$TILE_NIGHT")
  fi
  i=0
  for c in "$@"; do
    x=$((40 + i * 310))
    y=30
    args+=("(" "${c}[0]" -resize 300x490 -background "$TILE_NIGHT" -gravity center -extent 300x490 +repage ")"
           -gravity northwest -geometry "+$x+$y" -composite)
    i=$((i + 1))
  done

  local done_=0
  if [ "${#bandlogo[@]}" -gt 0 ] \
    && magick "${args[@]}" "${bandbg[@]}" "${bandlogo[@]}" "${bandend[@]}" "PNG:$tmp" 2>/dev/null; then
    done_=1
  elif magick "${args[@]}" "${bandbg[@]}" "${bandtext[@]}" "${bandend[@]}" "PNG:$tmp" 2>/dev/null; then
    done_=1
  fi
  if [ "$done_" -eq 0 ]; then
    magick -size 1280x720 "xc:$TILE_NIGHT" "${bandbg[@]}" "${bandtext[@]}" "${bandend[@]}" "PNG:$tmp" 2>/dev/null \
      || { rm -f "$tmp"; return 0; }
  fi
  chmod 644 "$tmp"
  mv -f "$tmp" "$dest"
}

pegasus=()
while IFS=$'\t' read -r -u 3 dir collection logos; do
  read -ra LOGOS <<<"$logos"
  covers_of "$dir"
  card "$out/$dir.png" "$collection" "" "${COVERS[@]}"
  if [ "${#COVERS[@]}" -gt 0 ]; then pegasus+=("${COVERS[0]}"); fi
done 3<<<"$TILE_SYSTEMS"
LOGOS=(pegasus)
card "$out/pegasus.png" Pegasus "" "${pegasus[@]:0:4}"

wp=""
IFS= read -r wp < "$HOME/.local/state/wallpaper" 2>/dev/null
LOGOS=()
LOGO_FILE="$TILE_DESKTOP_LOGO" card "$out/desktop.png" SurfWax "$wp"

exit 0
