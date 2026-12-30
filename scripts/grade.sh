#!/usr/bin/env bash
# grade.sh — NixOS config quality audit
# Produces a letter grade suitable for a public repo README badge.
# Usage: ./scripts/grade.sh [root] [--fix]
#   --fix   auto-apply safe fixes (delete dead files / stale backups via git rm)

set -uo pipefail

ROOT="."
FIX_MODE=false
for arg in "$@"; do
  [[ "$arg" == "--fix" ]] && FIX_MODE=true
  [[ "$arg" =~ ^(/|\./) ]] && ROOT="$arg"
done
cd "$ROOT" || exit 1

PASS=0; WARN=0; FAIL=0
declare -a AUTO_FIX=()   # commands safe to run automatically (git rm)
declare -a MANUAL_FIX=() # notes requiring human judgment

if [ -t 1 ]; then
  cR='\033[0;31m'; cY='\033[0;33m'; cG='\033[0;32m'
  cC='\033[0;36m'; cD='\033[2m'; cX='\033[0m'
else
  cR=''; cY=''; cG=''; cC=''; cD=''; cX=''
fi

pass() { printf "  ${cG}✔${cX} %s\n" "$1"; ((PASS++)); }
warn() { printf "  ${cY}~${cX} %s\n" "$1"; ((WARN++)); }
fail() { printf "  ${cR}✗${cX} %s\n" "$1"; ((FAIL++)); }

# Safe to auto-apply — queues a git rm command
fix_rm() {
  printf "    ${cC}→ git rm %s${cX}\n" "$1"
  AUTO_FIX+=("git rm $1")
}

# Printable shell command to run manually
fix_run() {
  printf "    ${cC}→ %s${cX}\n" "$1"
  AUTO_FIX+=("$1")
}

# Human-judgment note — not auto-applied
fix_note() {
  printf "    ${cD}  %s${cX}\n" "$1"
  MANUAL_FIX+=("$1")
}

# Show where to look in a file
fix_grep() {
  local pat="$1"; local file="$2"
  printf "    ${cD}  grep -n '%s' %s${cX}\n" "$pat" "$file"
}

# Patterns
GENERATED="hardware-configuration\.nix"

echo "nixos config quality audit"
echo "run from: $(pwd)"
echo "date:     $(date)"
echo

########################################
echo "── Duplicate definitions, per evaluated host"
########################################
# The evaluator reports which files really define each option on each host, so mkForce,
# mkIf, nested attrsets and files a host never imports all come out right.

eval_dir=$(mktemp -d)
trap 'rm -rf "$eval_dir"' EXIT
flake_root=$(nix flake metadata --json 2>/dev/null | jq -r '.path')
git ls-files -z '*.nix' | xargs -0 cat | grep -oE "[A-Za-z_][A-Za-z0-9_'-]*" | sort -u \
  | jq -Rn --arg root "$flake_root" '{root: $root, words: [inputs | select(. != "_module")]}' >"$eval_dir/args"
mapfile -t eval_hosts < <(nix eval --json .#nixosConfigurations --apply builtins.attrNames 2>/dev/null | jq -r '.[]')

[ "${#eval_hosts[@]}" -eq 0 ] && fail "flake does not evaluate — duplicate checks skipped"
for h in "${eval_hosts[@]}"; do
  # One at a time: a workstation's evaluation takes a few GB.
  if ! nix eval --impure --json ".#nixosConfigurations.$h" \
      --apply "import $PWD/scripts/grade-eval.nix (builtins.fromJSON (builtins.readFile $eval_dir/args))" \
      >"$eval_dir/$h.json" 2>"$eval_dir/$h.err"; then
    fail "$h does not evaluate: $(grep 'error:' "$eval_dir/$h.err" | tail -1)"
    rm "$eval_dir/$h.json"
    continue
  fi
  [ "$(jq '(.options + .packages) | length' "$eval_dir/$h.json")" -eq 0 ] && pass "$h — nothing defined twice"
done

# The same pair of files usually repeats on several hosts: report it once.
while IFS=$'\t' read -r opt files hosts; do
  [ -z "$opt" ] && continue
  fail "\"$opt\" set in $files (on $hosts)"
  fix_note "Set \"$opt\" in only one of: $files"
done < <(cd "$eval_dir" && for f in *.json; do
    [ -f "$f" ] && jq --arg h "${f%.json}" '.options[] + {host: $h}' "$f"
  done | jq -rs 'group_by([.option, .files])[] | [.[0].option, (.[0].files | join(", ")), (map(.host) | join(", "))] | @tsv')

while IFS=$'\t' read -r pkg hosts; do
  [ -z "$pkg" ] && continue
  warn "\"$pkg\" is in environment.systemPackages twice (on $hosts)"
  fix_note "List $pkg in only one environment.systemPackages"
done < <(cd "$eval_dir" && for f in *.json; do
    [ -f "$f" ] && jq --arg h "${f%.json}" '.packages[] | {pkg: ., host: $h}' "$f"
  done | jq -rs 'group_by(.pkg)[] | [.[0].pkg, (map(.host) | join(", "))] | @tsv')

echo
########################################
echo "── Duplicate imports"
########################################

declare -A imp_count

while IFS= read -r line; do
  imp=$(echo "$line" | grep -oP '\.\.?/[\w./]+\.nix' | head -1)
  [ -z "$imp" ] && continue
  imp=${imp#./}
  imp_count[$imp]=$((${imp_count[$imp]:-0} + 1))
done < <(grep -rh "^\s*\.\." --include="*.nix" --exclude-dir=.claude . 2>/dev/null || true)

imp_issues=0
for imp in "${!imp_count[@]}"; do
  count="${imp_count[$imp]}"
  is_profile=$(echo "$imp" | grep -c "profiles/" || true)
  if [ "$is_profile" -gt 0 ]; then
    [ "$count" -gt 10 ] && warn "profile \"$imp\" imported $count times — unexpectedly high"
  else
    if [ "$count" -ge 4 ]; then
      fail "\"$imp\" imported $count times — should this be a profile?"
      fix_note "Move $imp into profiles/ and import it from there once per host"
      ((imp_issues++))
    elif [ "$count" -eq 3 ]; then
      warn "\"$imp\" imported 3 times — watch this"
      ((imp_issues++))
    fi
  fi
done
[ "$imp_issues" -eq 0 ] && pass "import structure looks clean"

echo
########################################
echo "── Dead files"
########################################
# Follows path literals from flake.nix and every hosts/*/config.nix, so a file only counts as
# used if something that is itself used imports it. Dead files are grouped by depth-2 prefix.
# themes/ is loaded with readDir; `# grade:standalone` marks a file that is run by hand.

mapfile -t dead_files < <(python3 - <<'PY'
import os, re, subprocess
files = subprocess.check_output(["git", "ls-files", "*.nix"], text=True).split()
text = {f: open(f).read() for f in files if os.path.isfile(f)}
todo = ["flake.nix"] + [f for f in text if re.fullmatch(r"hosts/[^/]+/config\.nix", f)]
seen = set()
while todo:
    f = todo.pop()
    if f in seen or f not in text:
        continue
    seen.add(f)
    code = re.sub(r"^\s*#.*", "", text[f], flags=re.M)
    for ref in re.findall(r"(?<![\w.])\.\.?(?:/[\w./+@-]*)?", code):
        path = os.path.normpath(os.path.join(os.path.dirname(f), ref))
        todo += [path, os.path.normpath(path + "/default.nix")]
for f in text:
    if f not in seen and not f.startswith("themes/") and "# grade:standalone" not in text[f]:
        print(f)
PY
)

if [ "${#dead_files[@]}" -eq 0 ]; then
  pass "no dead .nix files"
else
  # Group by depth-2 prefix (first two path components)
  declare -A prefix_bucket  # prefix -> pipe-separated list of files

  for relpath in "${dead_files[@]}"; do
    IFS='/' read -ra parts <<< "$relpath"
    if [ "${#parts[@]}" -ge 3 ]; then
      prefix="${parts[0]}/${parts[1]}"
    else
      prefix="${parts[0]}"
    fi
    prefix_bucket[$prefix]+="${relpath}|"
  done

  # Determine which prefixes get bulk-deleted (3+ dead files under same ancestor)
  declare -A bulk_prefix=()
  for prefix in "${!prefix_bucket[@]}"; do
    count=$(echo "${prefix_bucket[$prefix]}" | tr '|' '\n' | grep -c "\.nix" || true)
    if [ "$count" -ge 3 ]; then
      fail "$count dead files under $prefix/ — entire subtree unused"
      fix_rm "-r ./$prefix"
      bulk_prefix[$prefix]=1
    fi
  done

  # Emit individual entries for files not covered by a bulk prefix
  for relpath in "${dead_files[@]}"; do
    IFS='/' read -ra parts <<< "$relpath"
    if [ "${#parts[@]}" -ge 3 ]; then
      prefix="${parts[0]}/${parts[1]}"
    else
      prefix="${parts[0]}"
    fi
    [[ -n "${bulk_prefix[$prefix]:-}" ]] && continue

    fail "\"$relpath\" not imported anywhere — dead file"
    fix_rm "./$relpath"
  done
fi

echo
########################################
echo "── Host files setting profile-level options"
########################################

host_issues=0
for host_file in hosts/*/*.nix; do
  [ -f "$host_file" ] || continue
  for opt in \
    "time.timeZone" \
    "i18n.defaultLocale" \
    "programs.zsh.enable" \
    "nix.settings" \
    "nix.gc" \
    "services.pipewire" \
    "hardware.bluetooth.enable" \
    "fonts.packages"
  do
    # `grade:host-specific` on the line marks a deliberate per-machine override
    if grep -F "$opt" "$host_file" 2>/dev/null | grep -qv 'grade:host-specific'; then
      fail "\"$opt\" in $host_file — belongs in a shared profile"
      fix_note "Move \"$opt\" block to roles/base.nix (or a relevant shared role), remove from $host_file"
      ((host_issues++))
    fi
  done
done
[ "$host_issues" -eq 0 ] && pass "host files not setting profile-level options"

echo
########################################
echo "── Stale backup files"
########################################

stale_list=$(find . \( -name "*.bak" -o -name "*.old" -o -name "*~" \) \
  -not -path "./.git/*" -not -path "./.claude/*" 2>/dev/null || true)
stale_count=$(echo "$stale_list" | grep -c "\." || true)

if [ "$stale_count" -gt 0 ]; then
  fail "$stale_count stale backup file(s) found:"
  while read -r f; do
    echo "       $f"
    fix_run "git rm $f"
  done <<<"$stale_list"
else
  pass "no stale backup files"
fi

echo
########################################
echo "── Environment variable style"
########################################

sv=$(grep -rl "environment\.sessionVariables" --include="*.nix" --exclude-dir=.claude . 2>/dev/null \
  | grep -v "flake\.lock" | grep -c "\.nix" || true)
ev=$(grep -rl "environment\.variables" --include="*.nix" --exclude-dir=.claude . 2>/dev/null \
  | grep -v "flake\.lock" | grep -c "\.nix" || true)

if [ "$sv" -gt 0 ] && [ "$ev" -gt 0 ]; then
  sv_files=$(grep -rl "environment\.sessionVariables" --include="*.nix" --exclude-dir=.claude . 2>/dev/null | grep -v "flake\.lock" | tr '\n' ' ')
  ev_files=$(grep -rl "environment\.variables" --include="*.nix" --exclude-dir=.claude . 2>/dev/null | grep -v "flake\.lock" | tr '\n' ' ')
  warn "mixed environment.sessionVariables ($sv files) and environment.variables ($ev files)"
  echo "       sessionVariables: $sv_files"
  echo "       variables:        $ev_files"
  fix_note "Pick one: sessionVariables (home-manager, user-login scope) or variables (system-wide). Convert the minority."
else
  pass "consistent environment variable style"
fi

echo
########################################
echo "── Hardcoded usernames in shared modules/profiles"
########################################

declare -A username_files_seen
hardcoded=0
while IFS= read -r match; do
  file=$(echo "$match" | cut -d: -f1)
  echo "$file" | grep -qE "^./hosts/" && continue
  echo "$file" | grep -qE "$GENERATED" && continue
  [[ -n "${username_files_seen[$file]:-}" ]] || {
    fail "hardcoded username in \"${file#./}\" — use a variable"
    fix_note "Replace literal \"prepko\" with a NixOS option (e.g. config.myConfig.user or a module argument)"
    fix_grep '"prepko"\|/home/prepko' "${file#./}"
    username_files_seen[$file]=1
    ((hardcoded++))
  }
done < <(grep -rn '"prepko"\|/home/prepko' --include="*.nix" --exclude-dir=.claude . 2>/dev/null \
  | grep -v "flake\.lock" \
  | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' \
  | grep -v 'default\s*=\s*"prepko"\|mkOption\|description\s*=' \
  || true)
[ "$hardcoded" -eq 0 ] && pass "no hardcoded usernames in shared modules"

echo
########################################
echo "── Secrets hygiene"
########################################
# Look for actual credential leakage, not file extensions:
#   - literal password/token/apiKey values (not nix interpolations)
#   - absolute paths to secret-extension files not routed through sops
# Skip: lines already using config.sops.secrets, sopsFile declarations,
#        xdg.configFile keys (those are just config file names, not paths),
#        impermanence.nix (a list of paths to persist), and comment lines.

secret_issues=0
declare -A secret_files_seen=()

while IFS= read -r match; do
  file=$(echo "$match" | cut -d: -f1)
  echo "$file" | grep -qE "$GENERATED" && continue
  relfile=${file#./}
  [[ -n "${secret_files_seen[$relfile]:-}" ]] || {
    warn "possible plaintext secret in \"$relfile\""
    fix_note "Replace literal value with: config.sops.secrets.\"<name>\".path (NixOS) or config.home.file via sops-nix HM module"
    fix_grep 'password\|token\|apiKey\|api_key\|secret' "$relfile"
    secret_files_seen[$relfile]=1
    ((secret_issues++))
  }
done < <(
  # Literal password/token/apiKey assignments — value is a plain string, not a ${...} interpolation
  grep -rn \
    -e 'password[[:space:]]*=[[:space:]]*"[^{$\\][^"]*"' \
    -e '[aA][pP][iI][_-]\?[kK][eE][yY][[:space:]]*=[[:space:]]*"[^{$\\]' \
    -e '[tT]oken[[:space:]]*=[[:space:]]*"[a-zA-Z0-9_-]\{16,\}' \
    --include="*.nix" --exclude-dir=.claude . 2>/dev/null \
  | grep -v 'flake\.lock' \
  | grep -v 'config\.sops\.secrets' \
  | grep -v 'sopsFile[[:space:]]*=' \
  | grep -v 'xdg\.configFile\.' \
  | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' \
  || true
)

# Separate check: absolute paths to secret-extension files not going through sops
while IFS= read -r match; do
  file=$(echo "$match" | cut -d: -f1)
  echo "$file" | grep -qE "$GENERATED" && continue
  relfile=${file#./}
  [[ -n "${secret_files_seen[$relfile]:-}" ]] || {
    warn "hardcoded secret file path in \"$relfile\" — use sops"
    fix_note "Replace with: config.sops.secrets.\"<name>\".path"
    fix_grep '\.key\|\.pem\|\.ovpn\|\.env' "$relfile"
    secret_files_seen[$relfile]=1
    ((secret_issues++))
  }
done < <(
  grep -rn '"\/[^"]*\.\(key\|pem\|ovpn\|env\|secret\)[^"]*"' \
    --include="*.nix" --exclude=impermanence.nix --exclude-dir=.claude . 2>/dev/null \
  | grep -v 'flake\.lock' \
  | grep -v 'config\.sops\.secrets' \
  | grep -v 'sopsFile[[:space:]]*=' \
  | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' \
  || true
)

[ "$secret_issues" -eq 0 ] && pass "no obvious hardcoded secrets"

echo
########################################
echo "── Untracked .nix files"
########################################
# Untracked files are invisible to `nix flake build` — a silent footgun
# (build succeeds but the new module is never included in the system closure).

if git rev-parse --git-dir >/dev/null 2>&1; then
  untracked=$(git ls-files --others --exclude-standard -- "*.nix" 2>/dev/null \
    | grep -v "flake\.lock" || true)
  if [ -n "$untracked" ]; then
    count=$(echo "$untracked" | wc -l)
    fail "$count untracked .nix file(s) — invisible to flake builds until git-added:"
    echo "$untracked" | while read -r f; do [ -n "$f" ] && echo "       $f"; done
    fix_note "Run: git add <file> before nixos-rebuild"
  else
    pass "all .nix files tracked in git"
  fi
else
  pass "not a git repo — skipping untracked file check"
fi

echo
########################################
echo "── Outstanding TODOs in .nix files"
########################################

todo_count=$(grep -rnwE 'TODO|FIXME|HACK|XXX' --include="*.nix" --exclude-dir=.claude . 2>/dev/null \
  | grep -v "flake\.lock" | grep -vc "docs/" || true)

if [ "$todo_count" -gt 10 ]; then
  fail "$todo_count TODO/FIXME/HACK markers — high for a public-grade config"
  MANUAL_FIX+=("Resolve or document outstanding TODOs before publishing grade")
elif [ "$todo_count" -gt 3 ]; then
  warn "$todo_count TODO/FIXME/HACK markers"
else
  pass "$todo_count TODO markers — acceptable"
fi

echo
########################################
# Scoring
########################################

TOTAL=$((PASS + WARN + FAIL))
[ "$TOTAL" -eq 0 ] && TOTAL=1

SCORE=$(( (PASS * 100 + WARN * 60) / TOTAL ))

echo "────────────────────────────────"
echo "Results: $TOTAL checks"
echo "  ✔ passed: $PASS"
echo "  ~ warned: $WARN"
echo "  ✗ failed: $FAIL"
echo

if   [ "$SCORE" -ge 93 ]; then GRADE="A"; MSG="excellent — publish-ready config"
elif [ "$SCORE" -ge 83 ]; then GRADE="B"; MSG="good — minor issues before publishing"
elif [ "$SCORE" -ge 72 ]; then GRADE="C"; MSG="moderate issues — worth a cleanup pass"
elif [ "$SCORE" -ge 60 ]; then GRADE="D"; MSG="significant issues — refactor recommended"
else                            GRADE="F"; MSG="major issues — not ready for public reference"
fi

echo "Grade: $GRADE ($SCORE/100) — $MSG"

########################################
# Fix summary
########################################

if [ "${#AUTO_FIX[@]}" -gt 0 ] || [ "${#MANUAL_FIX[@]}" -gt 0 ]; then
  echo
  echo "────────────────────────────────"
  echo "Fix plan"
  echo

  if [ "${#AUTO_FIX[@]}" -gt 0 ]; then
    printf '%bSafe to run (dead files / stale backups — reversible via git):%b\n' "$cC" "$cX"
    printf '%b  Run with: ./scripts/grade.sh --fix%b\n' "$cD" "$cX"
    echo
    for cmd in "${AUTO_FIX[@]}"; do
      echo "  $cmd"
    done
    echo
  fi

  if [ "${#MANUAL_FIX[@]}" -gt 0 ]; then
    printf '%bNeeds your judgment (consolidation, parameterization):%b\n' "$cY" "$cX"
    echo
    printf '%s\n' "${MANUAL_FIX[@]}" | sort -u | while read -r note; do
      echo "  • $note"
    done
    echo
  fi
fi

########################################
# --fix mode: apply the git rm queue
########################################

if $FIX_MODE; then
  if [ "${#AUTO_FIX[@]}" -eq 0 ]; then
    echo "Nothing safe to auto-fix."
  else
    echo "────────────────────────────────"
    echo "Applying safe fixes..."
    echo
    for cmd in "${AUTO_FIX[@]}"; do
      echo "  + $cmd"
      eval "$cmd" 2>&1 | sed 's/^/    /' || true
    done
    echo
    echo "Done. Review with: git status"
    echo "Undo all:          git checkout HEAD -- ."
  fi
fi
