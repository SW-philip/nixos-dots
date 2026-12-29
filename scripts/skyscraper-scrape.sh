#!/usr/bin/env bash
# Fetch game metadata + art via Skyscraper for one console or all of them,
# or (with -d) deploy already-staged output into /srv/roms via
# skyscraper-deploy.sh. Wraps the platform sections in ~/.skyscraper/
# config.ini (see that file's header for why scrapes land in
# ~/skyscraper-staging instead of straight into /srv/roms).
#
# Usage:
#   scrape                    scrape every configured console
#   scrape -r <console>       scrape just one console
#   scrape --for <console>    same as -r (long form)
#   scrape -d [console]       deploy staged output (all consoles, or just one)
#   scrape --deploy [console] same as -d (long form)
#
# <console> accepts either the /srv/roms folder name (nes, genesis,
# gamecube-wii, ...) or the underlying Skyscraper platform token
# (megadrive, gc, wii, ...) where they differ. For folders scraped by more
# than one token (gamecube-wii: gc+wii), `-d <folder>` deploys both passes
# in one go — skyscraper-deploy.sh's <token> argument is handled internally.
#
# Each console is scraped from screenscraper, thegamesdb, igdb (with creds)
# and local import art, then merged; see scrape_modules below. pc scrapes
# igdb, then fills missing logos from SteamGridDB.

set -uo pipefail

# token|folder — one row per Skyscraper scrape pass. gc/wii share a folder
# because /srv/roms/gamecube-wii holds both systems (see config.ini).
JOBS=(
  "nes|nes"
  "snes|snes"
  "megadrive|genesis"
  "gba|gba"
  "psx|psx"
  "n64|n64"
  "saturn|saturn"
  "gc|gamecube-wii"
  "wii|gamecube-wii"
  "ps2|ps2"
  "psp|psp"
  "wiiu|wiiu"
  "xbox|xbox"
  "3ds|3ds"
  "switch|switch"
  "dreamcast|dreamcast"
  "pc|pc"
  "pc|cloud"
)

# /srv/roms/pc holds whole Windows install trees, so a folder scan would
# also scrape every crash handler and _Redist installer. Scrape only the
# entry points the PC collection launches (hosts/desktop/pegasus-pc.nix);
# Skyscraper still searches by their filenames, so name them after the game.
pc_files() {
  local meta="/srv/roms/pc/metadata.pegasus.txt"
  if [[ ! -f "$meta" ]]; then
    echo "==> [pc] $meta missing (tmpfiles link from hosts/desktop/config.nix)" >&2
    return 1
  fi
  sed -n 's#^    #/srv/roms/pc/#p' "$meta"
}

# The Cloud collection (hosts/desktop/pegasus-cloud.nix) is streamed PC games:
# scraped as platform pc, but -i/-g/-o point the pass at its own folders since
# config.ini's [pc] section is /srv/roms/pc. The bare GeForce NOW tile isn't a
# game, so it's left out.
cloud_files() {
  find /srv/roms/cloud -maxdepth 1 -name '*.gfn' ! -name 'GeForce NOW.gfn' | sort
}

# Every pass lands in Skyscraper's resource cache and the `-f pegasus` pass
# merges them per field, ranked by ~/.skyscraper/cache/<token>/priorities.xml
# (pc ranks igdb first: screenscraper matched Hook.exe to the 1992 Hook).
# igdb runs only once sops has rendered its creds; import only for a
# platform with its own ~/.skyscraper/import/<token>/ art folder, since the
# bare import/ dir would be read for every platform.
# pc gets a single pass: igdb matches all of it, while screenscraper misses
# 5 of 6 and thegamesdb 2 of 6. What those two already cached still merges in.
# igdb has no logos, so pc always ends on import: steamgriddb-logos.py puts
# them there just before that pass.
scrape_modules() {
  local token="$1"
  if [[ "$token" == pc ]]; then
    if [[ -r "$IGDB_INI" ]]; then echo igdb; else echo thegamesdb; fi
    echo import
    return
  else
    echo screenscraper thegamesdb
    [[ -r "$IGDB_INI" ]] && echo igdb
  fi
  [[ -d "$HOME/.skyscraper/import/$token" ]] && echo import
}

# The igdb creds come from sops (hosts/desktop/config.nix) and reach
# Skyscraper only through a 0600 config copy on the runtime tmpfs, passed
# with -c: never argv (`-u` shows in ps) and never ~/.skyscraper/config.ini.
IGDB_INI="/run/secrets/rendered/skyscraper-igdb.ini"
igdb_config=""
skyscraper_module() {
  local token="$1" module="$2"
  shift 2
  if [[ "$module" == igdb ]]; then
    if [[ -z "$igdb_config" ]]; then
      igdb_config="$(umask 077; mktemp -p "${XDG_RUNTIME_DIR:-/tmp}" skyscraper-igdb.XXXXXX.ini)"
      trap 'rm -f "$igdb_config"' EXIT
      cat ~/.skyscraper/config.ini "$IGDB_INI" > "$igdb_config"
    fi
    Skyscraper -c "$igdb_config" -p "$token" -s igdb "$@"
  else
    Skyscraper -p "$token" -s "$module" "$@"
  fi
}

usage() {
  echo "Usage: scrape [-r|--for <console>]"
  echo "       scrape -d|--deploy [console]"
  echo
  echo "Consoles:"
  for job in "${JOBS[@]}"; do
    echo "  ${job%%|*} (${job#*|})"
  done
}

mode="scrape"
console=""
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  -r|--for)
    console="${2:-}"
    [[ -z "$console" ]] && { echo "scrape: -r/--for needs a console name" >&2; usage >&2; exit 1; }
    ;;
  -d|--deploy)
    mode="deploy"
    console="${2:-}"
    ;;
  "") ;;
  *)
    echo "scrape: unrecognized argument '$1'" >&2
    usage >&2
    exit 1
    ;;
esac

matched=()
if [[ -z "$console" ]]; then
  matched=("${JOBS[@]}")
else
  for job in "${JOBS[@]}"; do
    token="${job%%|*}"
    folder="${job#*|}"
    # `-r pc` means the pc folder; cloud only by its own name
    if [[ "$folder" == "$console" || ( "$token" == "$console" && "$folder" != cloud ) ]]; then
      matched+=("$job")
    fi
  done
  if [[ ${#matched[@]} -eq 0 ]]; then
    echo "scrape: unknown console '$console'" >&2
    usage >&2
    exit 1
  fi
fi

# Folders scraped by more than one platform token (gamecube-wii: gc+wii)
# need skyscraper-deploy.sh's <token> argument so each pass's staged
# gamelist deploys to (or is read from) its own sidecar/subdir instead of
# colliding with the other's. Count occurrences up front so both deploy
# mode and the "publish with" hint below know which folders need it.
declare -A folder_job_count
for job in "${JOBS[@]}"; do
  folder_job_count["${job#*|}"]=$(( ${folder_job_count["${job#*|}"]:-0} + 1 ))
done

if [[ "$mode" == "deploy" ]]; then
  failed=()
  for job in "${matched[@]}"; do
    token="${job%%|*}"
    folder="${job#*|}"
    if [[ ${folder_job_count["$folder"]} -gt 1 ]]; then
      echo "==> deploying [$folder $token]..."
      ~/nixos/scripts/skyscraper-deploy.sh "$folder" "$token" || failed+=("$folder/$token")
    else
      echo "==> deploying [$folder]..."
      ~/nixos/scripts/skyscraper-deploy.sh "$folder" || failed+=("$folder")
    fi
  done
  if [[ ${#failed[@]} -gt 0 ]]; then
    echo "Failed to deploy: ${failed[*]}" >&2
    exit 1
  fi
  exit 0
fi

failed=()
touched_pairs=()
for job in "${matched[@]}"; do
  token="${job%%|*}"
  folder="${job#*|}"
  romfiles=()
  path_args=()
  if [[ "$folder" == pc ]]; then
    mapfile -t romfiles < <(pc_files)
  elif [[ "$folder" == cloud ]]; then
    mapfile -t romfiles < <(cloud_files)
    path_args=(-i /srv/roms/cloud -g "$HOME/skyscraper-staging/cloud" -o "$HOME/skyscraper-staging/cloud/media")
  fi
  if [[ "$token" == pc && ${#romfiles[@]} -eq 0 ]]; then
    failed+=("$folder")
    continue
  fi

  scraped=0
  for module in $(scrape_modules "$token"); do
    if [[ "$token" == pc && "$module" == import ]]; then
      echo "==> [$token] fetching missing logos from steamgriddb..."
      ~/nixos/scripts/steamgriddb-logos.py "$token" "${romfiles[@]}" ||
        echo "==> [$token] some logos not fetched, continuing with the rest" >&2
    fi
    echo "==> [$token] scraping art+metadata from $module..."
    if skyscraper_module "$token" "$module" "${path_args[@]}" "${romfiles[@]}"; then
      scraped=$((scraped + 1))
    else
      echo "==> [$token] $module pass failed, continuing with the rest" >&2
    fi
  done
  if [[ "$scraped" -eq 0 ]]; then
    echo "==> [$token] every scrape pass failed, skipping gamelist" >&2
    failed+=("$token")
    continue
  fi
  echo "==> [$token] writing Pegasus gamelist..."
  if ! Skyscraper -p "$token" -f pegasus "${path_args[@]}" "${romfiles[@]}"; then
    echo "==> [$token] gamelist generation failed" >&2
    failed+=("$token")
    continue
  fi
  touched_pairs+=("$token|$folder")
done

echo
if [[ ${#touched_pairs[@]} -gt 0 ]]; then
  echo "Staged. Publish into /srv/roms with:"
  declare -A hinted
  for pair in "${touched_pairs[@]}"; do
    folder="${pair#*|}"
    if [[ -z "${hinted[$folder]:-}" ]]; then
      echo "  scrape -d $folder"
      hinted["$folder"]=1
    fi
  done
fi

if [[ ${#failed[@]} -gt 0 ]]; then
  echo "Failed: ${failed[*]}" >&2
  exit 1
fi
