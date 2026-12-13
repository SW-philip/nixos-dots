#!/usr/bin/env bash
# iphone-messages.sh — archive an iPhone's Messages so they can be deleted from the phone
# Usage: iphone-messages [all|backup|export|archive|upload|verify|photos [--dry-run]]
#   backup   device backup over USB (incremental after the first run)
#   export   Messages → browsable HTML, HEIC converted to JPEG
#   archive  dated .tar.zst of backup + export, with .sha256
#   upload   archives → Proton Drive /my-files/iPhone now (proton-backup also does it nightly)
#   verify   download the newest archives back and check their checksums
#   photos   photos/videos others sent you → Immich, tagged "sent to me"
#            (not part of all; run after the Immich library scan finishes)
# Output: /srv/prepko/iPhone/{backup,messages,archives}

set -euo pipefail

ROOT="/srv/prepko/iPhone"
REMOTE_PARENT="/my-files"
REMOTE="$REMOTE_PARENT/iPhone"
STAMP="$(date +%F)"

die() { echo "iphone-messages: $*" >&2; exit 1; }

udid() {
  local ids
  ids="$(idevice_id -l)"
  [[ -n "$ids" ]] || die "no iPhone on USB (plug it in and unlock it)"
  [[ "$(wc -l <<<"$ids")" -eq 1 ]] || die "more than one device connected"
  echo "$ids"
}

cmd_backup() {
  local id
  id="$(udid)"
  if ! idevicepair -u "$id" validate >/dev/null 2>&1; then
    echo "Pairing: tap Trust on the phone and enter its passcode."
    until idevicepair -u "$id" pair; do sleep 3; done
  fi
  if [[ "$(ideviceinfo -u "$id" -q com.apple.mobile.backup -k WillEncrypt 2>/dev/null)" == "true" ]]; then
    echo "Backup is encrypted: export will ask for the backup password."
  fi
  mkdir -p "$ROOT/backup"
  echo "Backing up $(ideviceinfo -u "$id" -k DeviceName) — keep the phone unlocked and plugged in."
  idevicebackup2 -u "$id" backup "$ROOT/backup"
}

backup_dir() {
  local dirs=("$ROOT"/backup/*/)
  [[ -d "${dirs[0]}" ]] || die "no backup yet (run: iphone-messages backup)"
  [[ ${#dirs[@]} -eq 1 ]] || die "several device backups in $ROOT/backup; expected one"
  echo "${dirs[0]%/}"
}

cmd_export() {
  local src new="$ROOT/messages.new"
  src="$(backup_dir)"
  rm -rf "$new"
  imessage-exporter -a iOS -p "$src" -f html -c basic -o "$new"
  rm -rf "$ROOT/messages"
  mv "$new" "$ROOT/messages"
  echo "Export: $ROOT/messages/ ($(find "$ROOT/messages" -maxdepth 1 -name '*.html' | wc -l) conversations)"
}

cmd_archive() {
  [[ -d "$ROOT/messages" ]] || die "no export yet (run: iphone-messages export)"
  backup_dir >/dev/null
  # built outside archives/ and moved in whole: proton-backup uploads archives/
  # nightly and never re-sends a file it already has, so a partial would stick
  local stage="$ROOT/.partial" name file
  rm -rf "$stage"; mkdir -p "$stage" "$ROOT/archives"
  for name in backup messages; do
    file="iphone-$name-$STAMP.tar.zst"
    echo "Archiving $name → $ROOT/archives/$file"
    tar -C "$ROOT" -cf - "$name" | zstd -T0 -10 -q -o "$stage/$file" -f
    (cd "$stage" && sha256sum "$file" >"$file.sha256")
    mv "$stage/$file" "$ROOT/archives/"
    mv "$stage/$file.sha256" "$ROOT/archives/"
  done
  rmdir "$stage"
}

cmd_upload() {
  list_archives >/dev/null
  if ! proton-drive fs info "$REMOTE" >/dev/null 2>&1; then
    proton-drive fs create-folder "$REMOTE_PARENT" iPhone
  fi
  proton-drive fs upload -f skip "$ROOT"/archives/iphone-*.tar.zst* "$REMOTE"
}

list_archives() {
  local files=("$ROOT"/archives/iphone-*.tar.zst)
  [[ -e "${files[0]}" ]] || die "no archives yet (run: iphone-messages archive)"
  printf '%s\n' "${files[@]}"
}

cmd_verify() {
  local tmp="$ROOT/.verify" latest f
  latest="$(list_archives | sed -E 's/.*-([0-9-]{10})\.tar\.zst$/\1/' | sort | tail -1)"
  rm -rf "$tmp"; mkdir -p "$tmp"
  for f in "iphone-backup-$latest.tar.zst" "iphone-messages-$latest.tar.zst"; do
    proton-drive fs download "$REMOTE/$f" "$REMOTE/$f.sha256" "$tmp"
  done
  (cd "$tmp" && sha256sum -c ./*.sha256)
  zstd -tq "$tmp"/*.tar.zst
  rm -rf "$tmp"
  echo "Proton copies of $latest match the local archives."
}

cmd_photos() {
  local src newest
  src="$(backup_dir)"
  # Immich's upload storage has no off-site copy, so import only from a backup
  # already captured in an archive (which proton-backup carries off-site).
  newest="$(list_archives 2>/dev/null | grep -- '-backup-' | sort | tail -1 || true)"
  if [[ -z "$newest" || "$src/Manifest.db" -nt "$newest" ]]; then
    echo "Backup is newer than its last archive; archiving first."
    cmd_archive
  fi
  python3 -I "$SENT_PHOTOS" "$src" "$@"
}

case "${1:-all}" in
  backup|export|archive|upload|verify) "cmd_$1" ;;
  photos) shift; cmd_photos "$@" ;;
  all) cmd_backup; cmd_export; cmd_archive; cmd_upload; cmd_verify ;;
  -h|--help) sed -n '/^# Usage/,/^# Output/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}" ;;
  *) die "unknown step: $1 (try --help)" ;;
esac
