#!/usr/bin/env bash
# Record a sound and turn it into a sfizz instrument (home/daw.nix).
set -euo pipefail

usage() {
  echo "usage: voice-sample [-f file] [name] [note]"
  echo "  name  instrument name (default: voice)"
  echo "  note  the note you sang, e.g. 60, c4, a3 (default: 60, middle C)"
  echo "  -f    use an existing recording instead of the mic"
}

src=""
while getopts "f:h" opt; do
  case $opt in
    f) src=$OPTARG ;;
    h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))

name=${1:-voice}
note=${2:-60}
[[ $name != */* ]] || { echo "name can't contain /" >&2; exit 2; }
[[ $note =~ ^([0-9]{1,3}|[a-gA-G][#b]?-?[0-9])$ ]] || { echo "not a note: $note" >&2; exit 2; }

dir=${XDG_DATA_HOME:-$HOME/.local/share}/sfz/$name
tmp=$(mktemp -d)
rec=""
trap '[[ -z $rec ]] || kill "$rec" 2>/dev/null || true; rm -rf "$tmp"' EXIT

if [[ -z $src ]]; then
  src=$tmp/raw.wav
  read -rp "Enter to start recording "
  pw-record --channels 1 "$src" &
  rec=$!
  read -rp "Recording... Enter to stop "
  # SIGTERM: a script's background jobs ignore SIGINT
  kill "$rec"
  wait "$rec" || true
  rec=""
fi

# Trim silence from both ends so the sound starts on the key press, then normalize.
sox "$src" "$tmp/trimmed.wav" \
  silence 1 0.02 1% reverse silence 1 0.02 1% reverse norm -1

if [[ $(soxi -s "$tmp/trimmed.wav") -eq 0 ]]; then
  echo "only silence recorded; check the mic (wpctl status)" >&2
  exit 1
fi

mkdir -p "$dir"
mv "$tmp/trimmed.wav" "$dir/$name.wav"
printf '<region> sample=%s.wav pitch_keycenter=%s lokey=0 hikey=127 ampeg_release=0.3\n' \
  "$name" "$note" > "$dir/$name.sfz"

echo "$(soxi -D "$dir/$name.wav")s saved. Load this in sfizz: $dir/$name.sfz"
