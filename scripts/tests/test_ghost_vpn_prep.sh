#!/usr/bin/env bash
# Tests for scripts/ghost-vpn-prep.sh
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
prep="$here/../ghost-vpn-prep.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail=0

ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

proton=$'[Interface]\nPrivateKey = KEY\nAddress = 10.2.0.2/32\nDNS = 10.2.0.1\n\n[Peer]\nPublicKey = PUB\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = 1.2.3.4:51820'

printf '%s\n' "$proton" > "$tmp/in"
bash "$prep" "$tmp/in" "$tmp/out" 2>/dev/null
[ $? -eq 0 ] && ok "runs on a Proton config" || bad "runs on a Proton config"

grep -qi '^[[:space:]]*DNS' "$tmp/out" && bad "DNS removed" || ok "DNS removed"
[ "$(grep -ci '^Table = off$' "$tmp/out")" -eq 1 ] && ok "exactly one Table = off" || bad "exactly one Table = off"
[ "$(sed -n 2p "$tmp/out")" = "Table = off" ] && ok "Table = off sits right under [Interface]" || bad "Table = off sits right under [Interface]"
for k in 'PrivateKey = KEY' 'Address = 10.2.0.2/32' '[Peer]' 'PublicKey = PUB' 'AllowedIPs = 0.0.0.0/0, ::/0' 'Endpoint = 1.2.3.4:51820'; do
  grep -qxF "$k" "$tmp/out" && ok "keeps: $k" || bad "keeps: $k"
done
[ "$(stat -c %a "$tmp/out")" = "600" ] && ok "output is 0600" || bad "output is 0600"

# an existing Table line of any value is replaced, not duplicated; odd case and spacing
printf '[Interface]\n  table=Auto\n  dns = 9.9.9.9\nAddress = 10.2.0.2/32\n' > "$tmp/in2"
bash "$prep" "$tmp/in2" "$tmp/out2" 2>/dev/null
[ "$(grep -ci '^[[:space:]]*table' "$tmp/out2")" -eq 1 ] && grep -qxF 'Table = off' "$tmp/out2" && ok "replaces Table=Auto" || bad "replaces Table=Auto"
grep -qi 'dns' "$tmp/out2" && bad "removes indented lowercase dns" || ok "removes indented lowercase dns"

# a mark argument adds exactly one FwMark and replaces any existing one; none given adds none
printf '[Interface]\nFwMark = 0x1\nAddress = 10.2.0.2/32\n' > "$tmp/in6"
bash "$prep" "$tmp/in6" "$tmp/out6" 0x1101 2>/dev/null
[ "$(grep -ci '^fwmark' "$tmp/out6")" -eq 1 ] && grep -qxF 'FwMark = 0x1101' "$tmp/out6" && ok "sets one FwMark" || bad "sets one FwMark"
grep -qi fwmark "$tmp/out" && bad "no FwMark without a mark argument" || ok "no FwMark without a mark argument"

# idempotent
bash "$prep" "$tmp/out" "$tmp/out3" 2>/dev/null
cmp -s "$tmp/out" "$tmp/out3" && ok "idempotent" || bad "idempotent"

# the dropped DNS address is reported
bash "$prep" "$tmp/in" "$tmp/out4" 2>&1 | grep -q '10.2.0.1' && ok "reports the dropped DNS address" || bad "reports the dropped DNS address"

# no [Interface]: fail and leave no output
printf '[Peer]\nPublicKey = PUB\n' > "$tmp/in6"
bash "$prep" "$tmp/in5" "$tmp/out5" >/dev/null 2>&1
{ [ $? -ne 0 ] && [ ! -e "$tmp/out5" ]; } && ok "no [Interface]: fails, writes nothing" || bad "no [Interface]: fails, writes nothing"

bash "$prep" >/dev/null 2>&1
[ $? -ne 0 ] && ok "no arguments" || bad "no arguments"

exit "$fail"
