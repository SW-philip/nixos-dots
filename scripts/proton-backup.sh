#!/usr/bin/env bash
# Mirror local folders onto Proton Drive with Proton's own CLI (rclone's
# protondrive backend is refused by Proton). Run nightly by goodnight
# (home/proton-backup.nix); bare `proton-backup` does the same by hand.
#
# Sources: ~/.config/proton-backup/sources, "<local dir> <remote dir> [mode]":
#   each (default)  every subfolder (a year, for the photo library) is one unit,
#                   landing as <remote dir>/<subfolder>
#   flat            the folder's own entries go straight into <remote dir>;
#                   nothing is ever deleted remotely, so rotated files pile up
# Uploads use skip/merge, so a broken run resumes. A unit is stamped once it
# lands; later runs re-send it only when it has files changed since the stamp.
# "Changed" is ctime, taken before listing: a file mv'd in keeps its old mtime
# but gets a fresh ctime, so a finished archive moved in mid-run isn't lost.
# A source that doesn't exist yet is skipped with a note, not failed.
# Stops starting new units after PROTON_BACKUP_HOURS (default 5) so a long
# backlog spreads over several nights instead of running into the morning.
set -euo pipefail
CONF="${PROTON_BACKUP_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/proton-backup}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/proton-backup"
deadline=$(( $(date +%s) + ${PROTON_BACKUP_HOURS:-5} * 3600 ))
say() { echo "proton-backup: $*"; }

mkdir -p "$STATE"
[[ -f "$CONF/sources" ]] || { say "no $CONF/sources"; exit 1; }
proton-drive fs list / </dev/null >/dev/null || { say "not logged in (proton-drive auth login)"; exit 1; }

ensure_remote() {
  proton-drive fs info "$1" </dev/null >/dev/null 2>&1 && return
  ensure_remote "${1%/*}"
  proton-drive fs create-folder "${1%/*}" "${1##*/}" </dev/null >/dev/null
}

sent=0 current=0 left=0 failed=0

# One file it can't draw a thumbnail for (a HEIC named .jpg) fails the unit every night, so what
# is still missing after such a failure goes up without thumbnails.
send() { # log dest path...
  local log=$1 dest=$2; shift 2
  proton-drive fs upload -f skip -d merge "$@" "$dest" </dev/null >"$log" 2>&1 && return
  grep -q 'Failed to generate thumbnails' "$log" || return 1
  say "retrying without thumbnails: $*"
  proton-drive fs upload -t -f skip -d merge "$@" "$dest" </dev/null >"$log" 2>&1
}

# upload <stamp> <remote dir> <local path>...  ($stamp.new already taken)
upload() {
  local stamp=$1 dest=$2; shift 2
  # one log per unit, kept: the CLI only writes its summary when it exits
  local log="$STATE/logs/${stamp#"$STATE"/}.log"
  mkdir -p "${log%/*}"
  if (( $(date +%s) >= deadline )); then rm -f "$stamp.new"; left=$((left + 1)); return; fi
  say "uploading ${#@} item(s) -> $dest"
  if ensure_remote "$dest" && send "$log" "$dest" "$@"; then
    mv "$stamp.new" "$stamp"; sent=$((sent + 1))
    grep -E '^  (Uploaded|Skipped|Failed)' "$log" || true
  else
    rm -f "$stamp.new"; failed=$((failed + 1))
    say "failed: $*"; tail -5 "$log"
  fi
}

while read -r src dest mode; do
  [[ -z "$src" || "$src" == \#* ]] && continue
  if [[ ! -e "$src" ]]; then
    # behind a folder we can't enter it only looks missing
    up=$src; while [[ ! -e "$up" ]]; do up=${up%/*}; up=${up:-/}; done
    if [[ -x "$up" ]]; then say "not there yet: $src"
    else say "can't reach $src ($up is closed)"; failed=$((failed + 1)); fi
    continue
  fi
  [[ -d "$src" && -r "$src" && -x "$src" ]] || { say "can't read $src"; failed=$((failed + 1)); continue; }
  key=$(printf '%s' "$src" | tr '/' '_')
  mkdir -p "$STATE/$key"
  case "${mode:-each}" in
    each)
      while IFS= read -r -d '' unit; do
        stamp="$STATE/$key/${unit##*/}"
        touch "$stamp.new"
        if [[ -f "$stamp" && -z $(find "$unit" -type f -cnewer "$stamp" -print -quit) ]]; then
          rm -f "$stamp.new"; current=$((current + 1)); continue
        fi
        upload "$stamp" "$dest" "$unit"
      done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
      ;;
    flat)
      stamp="$STATE/$key/.flat"
      touch "$stamp.new"
      newer=(); [[ -f "$stamp" ]] && newer=(-cnewer "$stamp")
      # in-progress names (Immich's dump .tmp, a writer's .partial, dotfiles) wait for their rename
      mapfile -d '' -t items < <(find "$src" -mindepth 1 -maxdepth 1 "${newer[@]}" \
        ! -name '.*' ! -name '*.tmp' ! -name '*.partial' -print0 | sort -z)
      if ((${#items[@]})); then upload "$stamp" "$dest" "${items[@]}"
      else rm -f "$stamp.new"; current=$((current + 1)); fi
      ;;
    *) say "unknown mode '$mode' for $src"; failed=$((failed + 1)) ;;
  esac
done < "$CONF/sources"

say "$sent sent, $current already current, $left left for next run, $failed failed"
(( failed == 0 ))
