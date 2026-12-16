#!/usr/bin/env bash
# nix-repo-audit.sh against a temp repo holding a private-key header, first tracked and then only
# in history. The header is assembled here so this file doesn't trip the sweep itself.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

fail=0
assert_has() { if [[ "$2" != *"$3"* ]]; then echo "FAIL: $1 — missing '$3'"; fail=1; else echo "PASS: $1"; fi; }
assert_lacks() { if [[ "$2" == *"$3"* ]]; then echo "FAIL: $1 — found '$3'"; fail=1; else echo "PASS: $1"; fi; }

git -C "$T" init -q -b main
git -C "$T" config user.email t@t; git -C "$T" config user.name t; git -C "$T" config commit.gpgsign false
printf -- '-----%s PRIVATE KEY-----\n' 'BEGIN OPENSSH' > "$T/leaked"
git -C "$T" add leaked; git -C "$T" commit -qm add

out=$(bash "$ROOT/scripts/nix-repo-audit.sh" "$T" 2>&1)
tracked=${out%%== 2.*}
assert_has "tracked private key is flagged" "$tracked" "leaked:1:"
assert_lacks "no grep usage errors" "$out" "unrecognized option"

git -C "$T" rm -q leaked; git -C "$T" commit -qm remove
out=$(bash "$ROOT/scripts/nix-repo-audit.sh" "$T" 2>&1)
assert_has "removed private key is found in history" "${out##*== 5.}" "contains:"

# more objects than any sample: the key blob is made to sort last by hash, behind 5200 others
mkdir "$T/many"
for i in $(seq 5200); do echo "filler $i" > "$T/many/$i"; done
n=0
until printf -- '-----%s PRIVATE KEY-----\n%s\n' 'BEGIN RSA' "$n" > "$T/late"; [[ $(git -C "$T" hash-object late) == ff* ]]; do n=$((n+1)); done
git -C "$T" add many late; git -C "$T" commit -qm zz-late-key
git -C "$T" rm -q late; git -C "$T" commit -qm "drop late"
out=$(bash "$ROOT/scripts/nix-repo-audit.sh" "$T" 2>&1)
assert_has "history search covers every object" "${out##*== 5.}" "zz-late-key"

exit "$fail"
