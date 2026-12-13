#!/usr/bin/env bash
# Rewrite a Proton WireGuard config for ghost's tunnel.
# wg-quick installs a default route in the main table unless the config says `Table = off`,
# and runs resolvconf (rewriting the whole host's DNS) when it has a `DNS =` line. ghost's
# routing and DNS are handled by modules/ghost-vpn.nix, so both are removed here.
# With a mark argument it also sets `FwMark`: the kill switch accepts the tunnel's encrypted outer
# packets by that mark (they inherit ghost's socket, so a uid match would reject them).
set -euo pipefail

in=${1:?usage: ghost-vpn-prep <proton config> <output> [fwmark]}
out=${2:?usage: ghost-vpn-prep <proton config> <output> [fwmark]}
mark=${3:-}

umask 077
tmp=$(mktemp "$out.XXXXXX")
trap 'rm -f "$tmp"' EXIT

awk -v mark="$mark" '
  { l = tolower($0) }
  l ~ /^[[:space:]]*dns[[:space:]]*=/   { print "ghost-vpn-prep: dropped: " $0 > "/dev/stderr"; next }
  l ~ /^[[:space:]]*table[[:space:]]*=/ { next }
  l ~ /^[[:space:]]*fwmark[[:space:]]*=/ { next }
  { print }
  l ~ /^[[:space:]]*\[interface\][[:space:]]*$/ { print "Table = off"; if (mark != "") print "FwMark = " mark; seen = 1 }
  END { exit seen ? 0 : 3 }
' "$in" > "$tmp" || { echo "ghost-vpn-prep: $in has no [Interface] section" >&2; exit 1; }

mv "$tmp" "$out"
