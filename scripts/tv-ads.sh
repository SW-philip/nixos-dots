#!/usr/bin/env bash
# tv-ads <kids|adults>/<pool> <url|file>... — add commercial compilations to an
# ad pool: tv-add files them under bumpers/.raw/ (ErsatzTV skips dot
# folders), then split-commercials.sh cuts every unsplit source there into
# bumpers/<kids|adults>/spots-<pool>. No break in ersatztv-lineup.json airs
# those pools right now; `tv air` puts one on.
#
#   tv-ads kids/halloween https://youtu.be/pMy58wP8e7Y
#   tv-ads adults/christmas ~/Downloads/1987.mp4
set -euo pipefail

DEST_ROOT="${DEST_ROOT:-/srv/Videos}"
export DEST_ROOT
here="$(dirname "$(readlink -f "$0")")"

usage="usage: tv-ads <kids|adults>/<pool> <url|file>..."
pool="${1:?$usage}"; shift
if [[ ! "$pool" =~ ^(kids|adults)/[a-z0-9-]+$ ]] || ((!$#)); then echo "$usage" >&2; exit 1; fi
spots="${pool%%/*}/spots-${pool#*/}"

rc=0
NOTE_TAG="$spots" "$here/tv-add.sh" "bumpers/.raw/$pool" "$@" || rc=$?
# split whatever did download, even if a fetch failed
"$here/split-commercials.sh" "$DEST_ROOT/bumpers/$spots" "$DEST_ROOT/bumpers/.raw/$pool"
echo "$spots: $(find "$DEST_ROOT/bumpers/$spots" -name '*.mkv' | wc -l) spots"
exit "$rc"
