#!/usr/bin/env bash
# Env from home/archive.nix: the rclone credentials, DRIVE_ACCOUNTS (space-separated aliases).

remote() { if [ "$1" = main ]; then echo gdrive; else echo "gdrive-$1"; fi; }

if [ "${1:-}" = setup ]; then
  account=${2:-main}
  r=$(remote "$account")
  rclone config encryption check 2>/dev/null || rclone config encryption set
  echo "sign in as the Google account you call '$account'" >&2
  # stdout gets the finished remote, live token included; the sign-in link is on stderr.
  # Recreated rather than reconnected: reconnect prompts on the stdout hidden here.
  if rclone listremotes | grep -qxF "$r:"; then rclone config delete "$r"; fi
  exec rclone config create "$r" drive scope=drive.readonly >/dev/null
fi

# Drive allows same-named files in one folder; `copy` keeps one and skips the rest.
# Fetch every member of such a group by ID as "name (<last 8 of id>).ext" so none is lost.
# Called under `||`, where errexit is off, so every failure returns explicitly.
args=("$@")
pull() {
  local r=$1 dest=$2 rc=0 path id ext
  shift 2
  local extra=("$@")
  # drive-prune apply writes these; what it pruned must not come back.
  mkdir -p "$dest" && touch "$dest/.prune-exclude" "$dest/.prune-ids" "$dest/.export-fallback" || return 1
  # drive-prune purge stages files in a drive-prune-trash-* folder seconds before
  # trashing it; a pull racing a failed purge mustn't archive them.
  pull_copy() {
    rclone copy "$r:" "$dest" --exclude-from "$dest/.prune-exclude" --exclude-from "$dest/.export-fallback" \
      --exclude "/drive-prune-trash-*/**" "${extra[@]}" "${args[@]}" 2>&1 >&3 | tee "$dest/.pull.log" >&2
  } 3>&1
  # drive-prune maps local files back to Drive IDs from this listing.
  rclone lsjson -R --files-only "$r:" "$@" > "$dest/.listing.json" || return 1
  if ! pull_copy; then
    # Google refuses a big Doc's docx/xlsx/pptx export (HTTP 413) while its OpenDocument
    # export works: fetch that instead and leave the path out of every later copy.
    while IFS= read -r path; do
      case ${path##*.} in docx) ext=odt ;; xlsx) ext=ods ;; pptx) ext=odp ;; *) continue ;; esac
      id=$(jq -r --arg p "$path" 'first(.[] | select(.Path == $p) | .ID) // empty' "$dest/.listing.json")
      [ -n "$id" ] || continue
      # shellcheck disable=SC2001 # escapes each glob char; ${//} can't backreference
      rclone backend copyid "$r:" "$id" "$dest/${path%.*}.$ext" "$@" --drive-export-formats odt,ods,odp \
        && printf '/%s\n' "$(sed 's/[][\\*?{}]/\\&/g' <<<"$path")" >> "$dest/.export-fallback"
    done < <(sed -n 's/^.*ERROR : \(.*\): Failed to copy: .*response code 413.*$/\1/p' "$dest/.pull.log" | sort -u)
    pull_copy || return 1
  fi
  while IFS=$'\t' read -r id path; do
    base=${path##*/} dir=${path%"$base"}
    if [[ $base == *.* ]]; then
      out="$dest/$dir${base%.*} (${id: -8}).${base##*.}"
    else
      out="$dest/$dir$base (${id: -8})"
    fi
    if grep -qxF -- "$id" "$dest/.prune-ids"; then continue; fi
    [ -e "$out" ] || rclone backend copyid "$r:" "$id" "$out" || rc=1
  # rclone IDs a shortcut "<target>\t<shortcut>"; copyid can't take one, and its target
  # is pulled under its own name anyway.
  done < <(jq -r 'map(select(.ID | contains("\t") | not)) | group_by(.Path)[] | select(length > 1)[] | [.ID, .Path] | @tsv' "$dest/.listing.json")
  return "$rc"
}

# One account failing (revoked sign-in, quota) doesn't stop the rest; the run still
# exits non-zero so the unit's OnFailure notification fires.
failed=()
read -ra accounts <<<"$DRIVE_ACCOUNTS"
for account in "${accounts[@]}"; do
  r=$(remote "$account") root=/srv/prepko/Drive/$account
  if ! rclone listremotes | grep -qxF "$r:"; then
    echo "drive-pull: $account isn't signed in; run: drive-pull setup $account" >&2
    failed+=("$account")
    continue
  fi
  pull "$r" "$root/mine" || failed+=("$account mine")
  pull "$r" "$root/shared" --drive-shared-with-me || failed+=("$account shared")
done
if [ ${#failed[@]} -gt 0 ]; then
  printf 'drive-pull: failed: %s\n' "${failed[@]}" >&2
  exit 1
fi
