#!/usr/bin/env bash
# nix-repo-audit.sh against a temp repo holding a private-key header, first tracked and then only
# in history, then against one planted leak per check. The header is assembled here so this file
# doesn't trip the sweep itself.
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

# one planted leak per check; built from pieces so this file stays clean under the sweep
P="$T/planted"; mkdir -p "$P/secrets"
g() { git -C "$P" "$@"; }
g init -q -b main; g config user.email t@t; g config user.name t; g config commit.gpgsign false
x43=$(printf 'a%.0s' {1..43})
echo "k = sk-""ant-api03-$x43"      > "$P/anthropic"
echo "k = sk-""proj-$x43"           > "$P/openai"
echo "k = ghp_""${x43:0:36}"        > "$P/café"
echo "h = \$""y\$j9T\$$x43"         > "$P/yescrypt"
echo "h = \$""6\$salt\$$x43"        > "$P/sha512"
echo "Private""Key = $x43="         > "$P/wireguard"
echo '{"password": "hunter2"}'      > "$P/jsonpw"
echo 'ip = 100.101.102.103'         > "$P/tailnet"
for i in $(seq 25); do echo "a = 192.168.7.$i"; done > "$P/lan"
printf 'a: ENC[x]\nb: hunter2\nsops:\n  mac: x\n' > "$P/secrets/half.yaml"
printf 'a: ENC[x]\nsops:\n  mac: x\n'             > "$P/secrets/good.yaml"
echo 'results-old' > "$P/.gitignore"
g add -A; g commit -qm add
out=$(bash "$ROOT/scripts/nix-repo-audit.sh" "$P" 2>&1); rc=$?
tracked=${out%%== 2.*}
for f in anthropic openai yescrypt sha512 wireguard; do assert_has "hard pattern: $f" "$tracked" "$f:1:"; done
assert_has "non-ascii filename is searched" "$tracked" "pattern: ghp_"
assert_has "json password" "$out" "jsonpw:1:"
assert_has "tailnet ip" "$out" "tailnet:1:"
assert_has "long lists aren't cut" "$out" "192.168.7.25"
assert_has "half-encrypted secrets file" "$out" "plaintext values in secrets/half.yaml"
assert_has "encrypted secrets file passes" "$out" "encrypted: secrets/good.yaml"
assert_has "gitignore lookalike doesn't count" "$out" "consider ignoring: result"
assert_has "red findings exit 1" "rc=$rc" "rc=1"

# a git whose searches fail must not come out green
mkdir "$T/bin"
printf '#!/bin/sh\ncase "$1" in log|grep) echo broken >&2; exit 128 ;; esac\nexec %s "$@"\n' "$(command -v git)" > "$T/bin/git"
chmod +x "$T/bin/git"
out=$(PATH="$T/bin:$PATH" bash "$ROOT/scripts/nix-repo-audit.sh" "$P" 2>&1)
assert_lacks "failed file search isn't clean" "$out" "no hard-pattern matches"
assert_lacks "failed history search isn't clean" "$out" "no hard patterns found"

# and a clean repo is green
C="$T/clean"; git init -q -b main "$C"; echo '{ }' > "$C/flake.nix"
git -C "$C" config user.email t@t; git -C "$C" config user.name t; git -C "$C" config commit.gpgsign false
git -C "$C" add -A; git -C "$C" commit -qm add
bash "$ROOT/scripts/nix-repo-audit.sh" "$C" >/dev/null 2>&1; assert_has "clean repo exits 0" "rc=$?" "rc=0"

exit "$fail"
