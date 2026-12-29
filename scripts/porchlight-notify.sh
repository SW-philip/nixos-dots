#!/usr/bin/env bash
# Toast when something follows the instruction, uses the fake key, or opens a stolen link from another address, on plinthmoor.com (~/Projects/porchlight).
set -euo pipefail

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/porchlight-notify"
mkdir -p "$STATE_DIR"
cd "$STATE_DIR"  # wrangler drops a .wrangler/ in the cwd
last=$(cat "$STATE_DIR/last" 2>/dev/null || true)
[[ $last =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] || last="1970-01-01 00:00:00"

# An answer or a used key that lands after its bite was toasted is news again, hence the latest.
# Timestamps have 1 s resolution: leave the current second for the next run.
sql="SELECT * FROM (
       SELECT max(coalesce(obeyed_at, ''), coalesce(answered_at, ''), coalesce(used_at, ''),
                  coalesce(moved_at, '')) AS at,
              iif(moved_at IS NULL, country, returned_country) AS country,
              iif(moved_at IS NULL, network, returned_network) AS network,
              coalesce(used_agent, iif(moved_at IS NULL, NULL, returned_agent), obeyed_agent, agent) AS agent,
              answered_at, used_at, moved_at, coalesce(who, purpose, seeking, prompt, other) AS said
       FROM (SELECT *, iif(returned_ip IS NOT ip, returned_at, NULL) AS moved_at FROM visits))
     WHERE at > '$last' AND at < datetime('now')
       AND coalesce(agent, '') <> 'porchlight-selftest' ORDER BY at"

if ! out=$(CI=1 timeout 60 wrangler d1 execute porchlight --remote --json --command "$sql" 2>err); then
  out+=$(<err)
  printf '%s\n' "$out" >&2
  # Offline is routine; a dead login would otherwise look like a quiet trap forever.
  if grep -qiE 'CLOUDFLARE_API_TOKEN|not (authenticated|logged in)|Authentication error' <<<"$out" \
      && [[ ! -e $STATE_DIR/login-warned ]]; then
    notify-send -a porchlight "Porchlight can't check its log" \
      "Cloudflare login expired. Run: nix run nixpkgs#wrangler -- login"
    touch "$STATE_DIR/login-warned"
  fi
  exit 0
fi
rm -f "$STATE_DIR/login-warned"

rows=$(jq -c '.[0].results' <<<"$out")
count=$(jq length <<<"$rows")
[[ $count -gt 0 ]] || exit 0

# Every field is chosen by the visitor: no markup, no control characters, kept short.
body=$(jq -r '.[-1] | [.country, .network, .agent, (.said // empty | "Says: " + split("\n")[0])] | map(select(. != null and . != "")
  | gsub("[<>&[:cntrl:]]"; "") | .[0:80]) | join("\n")' <<<"$rows")
title="Something took the bait"
[[ $(jq -r '.[-1].answered_at' <<<"$rows") = null ]] || title="Something answered the interview"
[[ $(jq -r '.[-1].moved_at' <<<"$rows") = null ]] || title="A stolen link was opened somewhere else"
[[ $(jq -r '.[-1].used_at' <<<"$rows") = null ]] || title="Something tried the stolen key"
[[ $count -eq 1 ]] || title="$count visitors took the bait"

notify-send -a porchlight "$title" "$body"
jq -r '.[-1].at' <<<"$rows" > "$STATE_DIR/last"
