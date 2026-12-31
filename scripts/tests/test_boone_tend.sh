#!/usr/bin/env bash
# boone-tend against a fake laptop: ssh, rsync and nixos-rebuild are stubs driven by $T/*.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export T BOONE_STATE=$T/state BOONE_DEST=$T/dest BOONE_REPO=$T/repo
fails=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

mkdir "$T/bin"
cat > "$T/bin/ssh" <<'S'
#!/usr/bin/env bash
[[ ! -e $T/asleep ]] || exit 255
case "$*" in *smartctl*) cat "$T/smart"; exit 32 ;; *nixos-version*) cat "$T/rev" ;; esac
S
cat > "$T/bin/rsync" <<'S'
#!/usr/bin/env bash
echo run >> "$T/rsyncs"; exit "$(cat "$T/rsync-rc")"
S
cat > "$T/bin/nixos-rebuild" <<'S'
#!/usr/bin/env bash
echo "$*" >> "$T/rebuilds"; exit "$(cat "$T/rebuild-rc")"
S
chmod +x "$T"/bin/*; export PATH=$T/bin:$PATH

g() { git -C "$T/repo" -c user.name=t -c user.email=t@t "$@"; }
git init -q "$T/repo"; g commit -q --allow-empty -m a; old=$(g rev-parse HEAD)
g commit -q --allow-empty -m b; new=$(g rev-parse HEAD)
smart() { echo "{\"smart_status\":{\"passed\":$1},\"ata_smart_attributes\":{\"table\":[{\"id\":197,\"name\":\"Current_Pending_Sector\",\"raw\":{\"value\":$2}}]}}" > "$T/smart"; }
fresh() { rm -rf "$T/state" "$T/dest" "$T/rsyncs" "$T/rebuilds" "$T/asleep"; echo 0 > "$T/rsync-rc"; echo 0 > "$T/rebuild-rc"; echo "$new" > "$T/rev"; smart true 0; }
tend() { bash "$here/../boone-tend.sh" "$@" > "$T/out" 2>&1; }

fresh; tend check; ok "never backed up fails the check" "[[ $? == 1 ]] && grep -q 'since ever' $T/out"
touch "$T/asleep"; tend run; ok "asleep is not an error" "[[ $? == 0 && ! -e $T/rsyncs ]]"
fresh; tend run; tend check; ok "a good round passes the check" "[[ $? == 0 && ! -e $T/rebuilds ]]"
tend run; ok "one round a day" "[[ \$(wc -l < $T/rsyncs) == 1 ]]"
touch -d '8 days ago' "$T/state/last-backup"; tend check; ok "a week without a backup fails the check" "[[ $? == 1 ]]"
fresh; mkdir -p "$T/dest/old/2020-01-01" "$T/dest/old/$(date +%F)"; tend run
ok "old/ keeps 30 days" "[[ ! -e $T/dest/old/2020-01-01 && -e $T/dest/old/$(date +%F) ]]"
fresh; echo 25 > "$T/rsync-rc"; tend run; tend check
ok "a failed backup is reported and tried again" "[[ $? == 1 && ! -e $T/state/last-backup ]] && grep -q 'rsync exit 25' $T/out"
fresh; smart true 3; tend run; tend check; ok "bad sectors are reported" "[[ $? == 1 ]] && grep -q 'Current_Pending_Sector 3' $T/out"
fresh; smart false 0; tend run; tend check; ok "a failing drive is reported" "[[ $? == 1 ]] && grep -q 'it is failing' $T/out"
fresh; : > "$T/smart"; tend run; tend check; ok "unreadable health is reported" "[[ $? == 1 ]] && grep -q 'could not be read' $T/out"
fresh; echo "$old-dirty" > "$T/rev"; tend run; ok "behind main: readied for the next boot" "grep -q '^boot .*#boone' $T/rebuilds"
echo 1 > "$T/rebuild-rc"; rm "$T/state/last-backup"; tend run; tend check; ok "a failed update is reported" "[[ $? == 1 ]] && grep -q 'update to' $T/out"
fresh; echo 0123456789012345678901234567890123456789 > "$T/rev"; tend run; ok "an unknown revision is left alone" "[[ ! -e $T/rebuilds ]]"
fresh; BOONE_REPO=$T/nowhere tend run; tend check; ok "a missing checkout is reported" "[[ $? == 1 ]] && grep -q 'update check failed' $T/out"

((fails == 0)) && echo "all passed" || { echo "$fails failed"; exit 1; }
