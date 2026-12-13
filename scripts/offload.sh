#!/usr/bin/env bash
# Run a command on desktop against this checkout's HEAD, in a throwaway
# worktree, for work surface can't do itself (8 GB: builds, check-hosts).
#   offload.sh 'scripts/check-hosts.sh'
set -euo pipefail

host=${OFFLOAD_HOST:-desktop}
[ $# -eq 1 ] || { echo "usage: offload.sh '<command>'" >&2; exit 64; }
[ -z "$(git status --porcelain)" ] || { echo "offload: commit first, the tree is dirty" >&2; exit 2; }

rev=$(git rev-parse HEAD)
git push -q "$host:nixos" "HEAD:refs/offload/$rev"

# shellcheck disable=SC2087  # $rev/$1 expand here on purpose; the rest runs remotely
ssh "$host" bash -s -- "$rev" "$(printf '%q' "$1")" <<'EOF'
set -u
# private flake inputs (parsly, sqlch) fetch over ssh with desktop's own key,
# which only its logged-in session's agent holds unlocked
[ -S "${SSH_AUTH_SOCK:-}" ] || export SSH_AUTH_SOCK=/run/user/$(id -u)/gcr/ssh
rev=$1 cmd=$2 dir=/tmp/offload-$1
cd ~/nixos
git worktree add -q --detach "$dir" "$rev" || exit 1
( cd "$dir" && bash -c "$cmd" </dev/null ); rc=$?
git worktree remove --force "$dir"
git update-ref -d "refs/offload/$rev"
exit $rc
EOF
