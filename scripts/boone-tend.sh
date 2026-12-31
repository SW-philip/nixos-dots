#!/usr/bin/env bash
# boone-tend: look after SWboone (Phil's dad's laptop) from desktop. home/boone-tend.nix
#   boone-tend run     if it answers and wasn't done today: back up his home, read the disk's
#                      health, and ready the newest origin/main for its next boot
#   boone-tend check   exit 1 when something needs Phil; goodnight runs it, so its report says so
# A laptop is asleep at 02:30, so `run` is tried hourly rather than being a goodnight job.
#   BOONE_DEST=dir     where the copy lives (default /srv/prepko/boone)
#   BOONE_REPO=dir     checkout to update from (default goodnight's, which is always origin/main)
set -euo pipefail

state=${BOONE_STATE:-$HOME/.local/state/boone-tend}
dest=${BOONE_DEST:-/srv/prepko/boone}
repo=${BOONE_REPO:-$HOME/.local/state/goodnight/main}
last=$state/last-backup problems=$state/problems
mkdir -p "$state"

on() { ssh -o BatchMode=yes -o ConnectTimeout=8 boone "$@"; }
note() { echo "$*" | tee -a "$problems.new"; }
age() { echo $(($(date +%s) - $(stat -c %Y "$last" 2>/dev/null || echo 0))); }

backup() {
  # his passwords are in the Firefox profile
  install -d -m 700 "$dest"
  # Deleted and changed files move to old/<day>. --max-delete: a wiped or new disk must not
  # empty the copy, it fails here instead.
  local rc=0
  rsync -a --delete --max-delete=2000 --backup --backup-dir="$dest/old/$(date +%F)" \
    --exclude=/.cache --exclude=/.local/share/icons --rsync-path='sudo -n rsync' \
    -e 'ssh -o BatchMode=yes -o ConnectTimeout=8' boone:/home/sandburg/ "$dest/home/" || rc=$?
  # 24: a file went away while it was being copied
  ((rc == 0 || rc == 24)) || { note "backup failed (rsync exit $rc)"; return; }
  touch "$last"
  # the names, not mtimes: rsync gives a directory the time it had on boone
  local d
  for d in "$dest"/old/*; do
    [[ ! ${d##*/} < $(date -d '30 days ago' +%F) ]] || rm -rf -- "$d"
  done
}

disk() {
  local json bad
  # smartctl's exit status is a bitmask that remembers old warnings; the JSON says what counts
  json=$(on 'sudo -n smartctl -j -H -A /dev/sda' || true)
  bad=$(jq -r 'if .smart_status.passed == null then "health could not be read" else
      (select(.smart_status.passed | not) | "the drive says it is failing"),
      (.ata_smart_attributes.table[]? | select((.id | IN(5, 187, 197, 198)) and .raw.value > 0) | "\(.name) \(.raw.value)")
    end' <<<"${json:-"{}"}") || bad="health could not be read"
  [[ -z $bad ]] || note "disk: $(paste -sd, <<<"$bad")"
}

# For the next boot, not now: he may be in the middle of something.
update() {
  local have want
  want=$(git -C "$repo" rev-parse HEAD) || return 1
  have=$(on '/nix/var/nix/profiles/system/sw/bin/nixos-version --configuration-revision') || return 1
  have=${have%-dirty}
  [[ $have != "$want" ]] || return 0
  # ahead of main, or a revision never pushed here, is Phil's own deploy
  git -C "$repo" merge-base --is-ancestor "$have" "$want" 2>/dev/null \
    || { echo "update: at ${have:0:8}, not behind main; left alone"; return 0; }
  echo "update: ${have:0:8} -> ${want:0:8}"
  nixos-rebuild boot --flake "$repo#boone" --target-host prepko@boone --sudo || note "update to ${want:0:8} failed"
}

case ${1:-} in
  run)
    (($(age) >= 72000)) || exit 0
    on true 2>/dev/null || { echo "boone is not answering"; exit 0; }
    : >"$problems.new"
    backup
    disk
    update || note "update check failed"
    mv "$problems.new" "$problems"
    ;;
  check)
    rc=0
    (($(age) < 7 * 86400)) || { echo "no backup of boone since $(date -r "$last" +%F 2>/dev/null || echo ever)"; rc=1; }
    [[ ! -s $problems ]] || { sed 's/^/boone: /' "$problems"; rc=1; }
    exit "$rc"
    ;;
  *) echo "usage: boone-tend run | check" >&2; exit 2 ;;
esac
