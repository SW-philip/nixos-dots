#!/usr/bin/env bash
# nix-repo-audit.sh — pre-public sweep for a NixOS flake repo
# usage: ./nix-repo-audit.sh [path-to-repo]   (defaults to cwd)
# philosophy: surface, don't filter. read every section.
# A search that fails is a red finding, never a green tick. Exits 1 on any red.

set -uo pipefail

REPO="${1:-$(pwd)}"
cd "$REPO" || { echo "can't cd to $REPO"; exit 1; }

# colors only if stdout is a tty
if [ -t 1 ]; then
  R=$'\e[31m'; Y=$'\e[33m'; G=$'\e[32m'; B=$'\e[34m'; D=$'\e[2m'; N=$'\e[0m'
else
  R=''; Y=''; G=''; B=''; D=''; N=''
fi

section() { printf "\n${B}== %s ==${N}\n" "$1"; }
REDS=0
hit()     { printf "${R}  ! %s${N}\n" "$1"; REDS=$((REDS+1)); }
warn()    { printf "${Y}  ~ %s${N}\n" "$1"; }
ok()      { printf "${G}  ✓ %s${N}\n" "$1"; }
note()    { printf "${D}    %s${N}\n" "$1"; }

# scan <git grep args>: search tracked files, matches in $FOUND. 0 = found, 1 = clean, 2 = the search broke.
scan() {
  local rc
  FOUND=$(git grep -nI "$@" 2>&1); rc=$?
  if (( rc > 1 )); then hit "search failed, nothing was checked: $FOUND"; return 2; fi
  return "$rc"
}
show() { sed 's/^/      /' <<<"$1"; }

# review <label> <git grep args>: yellow with every match, green when clean
review() {
  local label="$1"; shift
  scan "$@"
  case $? in
    0) warn "$label"; show "$FOUND" ;;
    1) ok "none: $label" ;;
  esac
}

# ---------------------------------------------------------------------------
# 0. sanity — are we in a git repo with a flake?
# ---------------------------------------------------------------------------
section "0. sanity check"
if ! git rev-parse --git-dir >/dev/null 2>&1; then
  hit "not a git repo"; exit 1
fi
[ -f flake.nix ] && ok "flake.nix present" || warn "no flake.nix at root"
note "branch: $(git rev-parse --abbrev-ref HEAD)"
REMOTES=$(git remote -v | sed -n 1p)
note "remote: ${REMOTES:-none}"

# ---------------------------------------------------------------------------
# 1. high-confidence secret patterns (working tree, tracked files only)
# ---------------------------------------------------------------------------
section "1. secret patterns in tracked files"

# patterns that are almost never false positives
declare -a HARD_PATTERNS=(
  'AKIA[0-9A-Z]{16}'                              # AWS access key
  'AIza[0-9A-Za-z_-]{35}'                         # Google API key
  'ghp_[0-9A-Za-z]{36}'                           # GitHub PAT (classic)
  'github_pat_[0-9A-Za-z_]{82}'                   # GitHub PAT (fine-grained)
  '(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}'         # OpenAI / Anthropic, sk-proj- and sk-ant- included
  'xox[baprs]-[0-9a-zA-Z-]{10,}'                  # Slack tokens
  '-----BEGIN (RSA |OPENSSH |EC |DSA |PGP )?PRIVATE KEY-----'
  'AGE-SECRET-KEY-1[0-9A-Z]{58}'                  # age secret key
  '\$(y|[56]|2[aby])\$[./A-Za-z0-9$,=]{20,}'       # crypt password hash
  'PrivateKey *= *[A-Za-z0-9+/]{43}='              # WireGuard key
)

FOUND_HARD=0
for pat in "${HARD_PATTERNS[@]}"; do
  scan -E -e "$pat"
  case $? in
    0) hit "pattern: $pat"; show "$FOUND"; FOUND_HARD=1 ;;
    2) FOUND_HARD=1 ;;
  esac
done
[ $FOUND_HARD -eq 0 ] && ok "no hard-pattern matches"

# softer patterns — review manually
section "2. soft patterns (review each)"
declare -a SOFT=(
  "password[\"']?\s*[:=]"
  "passwd[\"']?\s*[:=]"
  "secret[\"']?\s*[:=]"
  'api[_-]?key'
  "token[\"']?\s*[:=]"
  'bearer '
)
for pat in "${SOFT[@]}"; do
  review "$pat" -iE -e "$pat" -- ':!.sops.yaml' ':!secrets/*.yaml'
done

# ---------------------------------------------------------------------------
# 3. sops-nix specific — encrypted files are fine, unencrypted ones are not
# ---------------------------------------------------------------------------
section "3. sops / age artifacts"

# every value above the `sops:` block must be ciphertext, not just some of them
while IFS= read -r -d '' f; do
  if [[ $f != *.yaml && $f != *.yml ]]; then
    warn "not encrypted: $f (fine for names and dates, never for values)"
  elif ! grep -q '^sops:' "$f"; then
    hit "no sops: block: $f"
  else
    plain=$(awk '/^sops:/ { exit } /^ *#/ { next } /:[ ]+[^ ]/ && !/ENC\[/ { print FNR ": " $1 }' "$f")
    if [ -n "$plain" ]; then hit "plaintext values in $f"; show "$plain"; else ok "encrypted: $f"; fi
  fi
done < <(git ls-files -z -- secrets)

# any age/ssh keys committed
while IFS= read -r -d '' f; do
  hit "private key file tracked: $f"
done < <(git ls-files -z -- '*.age' '*age.txt' '*id_rsa' '*id_ed25519' '*.key')

# ---------------------------------------------------------------------------
# 4. identifying info
# ---------------------------------------------------------------------------
section "4. identifying info"

# /home/<username> paths — your username will leak if hardcoded
review "hardcoded /home/$(whoami) paths (consider \${config.home.homeDirectory})" -F -e "/home/$(whoami)"

# RFC1918 LAN topology, plus 100.64.0.0/10 (tailnet)
review "private-range IPs (LAN and tailnet topology)" -E \
  -e '(^|[^0-9.])(10\.[0-9]+|192\.168|172\.(1[6-9]|2[0-9]|3[01])|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\.[0-9]+\.[0-9]+'

review "MAC addresses (wake-on-lan etc.)" -E -e '([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}'

# email addresses in source (separate from commit metadata)
review "email addresses in source" -E -e '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}'

# disk UUIDs in hardware-configuration.nix — usually fine, but worth flagging
if [ -n "$(git ls-files -- '*hardware-configuration*')" ]; then
  note "hardware-configuration.nix present (disk UUIDs leak — usually acceptable)"
fi

# ---------------------------------------------------------------------------
# 5. git history sweep
# ---------------------------------------------------------------------------
section "5. git history (this is the one that bites)"

[ "$(git rev-parse --is-shallow-repository)" = false ] || hit "shallow clone: most of the history isn't here to search"

# -G searches every diff of every ref; -m includes what a merge itself introduced
note "searching every commit for hard patterns..."
hist_found=0
for pat in "${HARD_PATTERNS[@]}"; do
  if ! matches=$(git log --all -m --oneline -G "$pat" 2>&1); then
    hit "history search failed for $pat: $matches"; hist_found=1
  elif [ -n "$matches" ]; then
    hit "history contains: $pat"; show "$matches"; hist_found=1
  fi
done
[ $hist_found -eq 0 ] && ok "no hard patterns found in history"

# ---------------------------------------------------------------------------
# 6. git config & author info
# ---------------------------------------------------------------------------
section "6. commit authorship"
authors=$(git log --format='%an <%ae>' --all | sort -u)
echo "$authors" | sed 's/^/    /'
note "if any author/email here surprises you, fix before pushing"

# ---------------------------------------------------------------------------
# 7. untracked / ignored sanity
# ---------------------------------------------------------------------------
section "7. .gitignore sanity"
# asks git about a sample path, so a lookalike line in .gitignore doesn't count
for path in sample.key sample.pem id_rsa id_ed25519 .env .env.local result result-1 .direnv/x; do
  if git check-ignore -q --no-index "$path"; then ok "ignores: $path"; else warn "consider ignoring: $path"; fi
done

# ---------------------------------------------------------------------------
# 8. flake.lock — public, but worth noting
# ---------------------------------------------------------------------------
section "8. flake.lock"
if [ -f flake.lock ]; then
  ok "flake.lock present (will be public — this is normal)"
  # check for any inputs pointing to private repos
  priv=$(grep -E '"url":\s*"(git\+ssh|ssh://)' flake.lock 2>/dev/null || true)
  if [ -n "$priv" ]; then
    hit "flake.lock references private (ssh) inputs:"
    echo "$priv" | sed 's/^/      /'
  fi
fi

# ---------------------------------------------------------------------------
# 9. README / LICENSE
# ---------------------------------------------------------------------------
section "9. public-repo etiquette"
[ -f README.md ] || warn "no README.md"
[ -f LICENSE ] || warn "no LICENSE (consider MIT or CC0 for dotfiles)"

printf '\n%s== done ==%s\n' "$B" "$N"
printf '%s    red = fix before pushing. yellow = read and decide.%s\n\n' "$D" "$N"

[ "$REDS" -eq 0 ]
