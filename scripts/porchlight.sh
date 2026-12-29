#!/usr/bin/env bash
# Read the plinthmoor.com decoy log (~/Projects/porchlight).
set -euo pipefail

usage() { echo "usage: porchlight [--all] | porchlight <id>" >&2; exit 2; }

# Rows up to 8 are from building it; later tests use a porchlight-* agent.
where="id > 8 AND coalesce(agent, '') NOT LIKE 'porchlight-%'"
id=""
[[ $# -le 1 ]] || usage
case "${1:-}" in
  "") ;;
  --all) where="1" ;;
  *) [[ $1 =~ ^[0-9]+$ ]] || usage; id=$1; where="id = $id" ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"  # wrangler drops a .wrangler/ in the cwd

if ! CI=1 wrangler d1 execute porchlight --remote --json \
    --command "SELECT * FROM visits WHERE $where ORDER BY id DESC LIMIT 30" >out 2>err; then
  cat out err >&2
  echo "porchlight: if that is a login error, run: nix run nixpkgs#wrangler -- login" >&2
  exit 1
fi

# Anyone can call themselves GPTBot: check the address against the operator's published ranges.
cache="${XDG_CACHE_HOME:-$HOME/.cache}/porchlight"
mkdir -p "$cache"
while read -r name url; do
  jq -e --arg name "$name" '.[0].results | any(.agent // "" | ascii_downcase | contains($name | ascii_downcase))' \
    out >/dev/null || continue
  echo "$name" >>names
  file="$cache/$name.json"
  if [[ -z $(find "$cache" -name "$name.json" -mtime -1) ]] \
      && curl -fsSL -m 15 "$url" -o fetched 2>/dev/null \
      && jq -e '.prefixes | length > 0' fetched >/dev/null 2>&1; then
    cp fetched "$file"
  fi
done <<'LISTS'
GPTBot https://openai.com/gptbot.json
ChatGPT-User https://openai.com/chatgpt-user.json
OAI-SearchBot https://openai.com/searchbot.json
ClaudeBot https://claude.com/crawling/bots.json
Claude-User https://claude.com/crawling/bots.json
Claude-SearchBot https://claude.com/crawling/bots.json
PerplexityBot https://www.perplexity.ai/perplexitybot.json
Perplexity-User https://www.perplexity.ai/perplexity-user.json
Googlebot https://developers.google.com/static/search/apis/ipranges/googlebot.json
bingbot https://www.bing.com/toolbox/bingbot.json
LISTS
if [[ -s names ]]; then
  python3 -I -c '
import ipaddress, json, sys
data = json.load(open("out"))
for name in open("names").read().split():
    try:
        with open(f"{sys.argv[1]}/{name}.json") as f:
            nets = [ipaddress.ip_network(v) for p in json.load(f)["prefixes"] for v in p.values()]
    except (OSError, ValueError, KeyError):
        nets = None
    for row in data[0]["results"]:
        if name.lower() not in (row["agent"] or "").lower():
            continue
        if nets is None or not row["ip"]:
            verdict = "unchecked"
        else:
            verdict = "real" if any(ipaddress.ip_address(row["ip"]) in n for n in nets) else "FAKE"
        row["claims"] = f"{name}: {verdict}"
json.dump(data, open("checked", "w"))
' "$cache"
  mv checked out
fi

# Strangers wrote these fields: no control characters reach the terminal.
# shellcheck disable=SC2016
defs='def safe: tostring | gsub("[[:cntrl:]]"; " ");
def when: strptime("%Y-%m-%d %H:%M:%S") | mktime | strflocaltime("%b %d %H:%M");
def did: if .used_at then "USED KEY" elif .returned_at and .returned_ip != .ip then "CAME BACK" elif .answered_at then "answered" elif .obeyed_at then "obeyed"
         elif .returned_at then "opened link" elif .scraped_at then "scraped" else "looked" end;'

if [[ $(jq '.[0].results | length' out) -eq 0 ]]; then
  if [[ -n $id ]]; then echo "No visit $id."; else echo "Nobody yet."; fi
elif [[ -n $id ]]; then
  jq -r "$defs"' .[0].results[0] | to_entries[] | select(.value != null)
    | "\(.key): \(if .key | endswith("at") then .value | when else .value | safe end)"' out
else
  jq -r "$defs"' .[0].results[] | [.id, (.at | when), did, .path, .country // "?", (.network // "?" | safe | .[0:28]), .claims // "-",
    (.agent // "?" | safe | .[0:50])] | @tsv' out | column -t -s $'\t' -N ID,WHEN,DID,PATH,FROM,NETWORK,CLAIMS,AGENT
  echo
  echo "porchlight <id> shows everything about one visit"
fi
