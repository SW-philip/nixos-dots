#!/bin/sh
# quivr-health: framed health readings for quivr, streamed over ssh while it is open.
# POSIX sh + awk only (retro/pi have no python3, retro no jq). Raw values: thresholds live in
# quivr_health.py. Disk reads need root and change slowly, so they run every DISK_EVERY frames.
# PATH shims and QUIVR_ROOTQ let the tests use fixtures.
set -u
INTERVAL=${QUIVR_HEALTH_INTERVAL:-45}
DISK_EVERY=${QUIVR_DISK_EVERY:-12}
COUNT=${QUIVR_COUNT:-0}
ROOTQ=${QUIVR_ROOTQ:-/run/current-system/sw/bin/health-check-root}
CUR=${QUIVR_SYSTEM:-/run/current-system}
BOOTED=${QUIVR_BOOTED:-/run/booted-system}

units() {
  if out=$(systemctl list-units --failed --plain --no-legend 2>/dev/null); then
    printf '%s\n' "$out" | awk 'NF { n++; names = names " " $1 } END { printf "failed %d%s\n", n, names }'
  else echo 'failed ?'; fi
}

journal() {
  # cat output has no host or timestamp, so repeats of one message collapse.
  # Skipped: dbus-broker's duplicate-name lines (every package servicedir is also
  # reachable via system-path, ~50 harmless errors per bus launch),
  # bluetoothd's complaint after every Ember mug poll, and indented
  # continuation lines (a coredump's stack trace is one error, not one per frame).
  if out=$(timeout 10 journalctl -q -p err --since -1h -o cat --no-pager 2>/dev/null); then
    printf '%s\n' "$out" | awk 'NF && !/^[ \t]/ && !/^Ignoring duplicate name / && !/^No matching connection for device$/ { n++; c[substr($0, 1, 160)]++ }
      END { printf "errors %d\n", n; for (m in c) printf "%d %s\n", c[m], m }' \
      | { read -r head; echo "$head"; sort -rn | head -n 3 | sed 's/^/errmsg /'; }
  else echo 'errors ?'; fi
}

reboot() {
  a=$(readlink -f "$BOOTED/kernel" 2>/dev/null); b=$(readlink -f "$CUR/kernel" 2>/dev/null)
  if [ -z "$a" ] || [ -z "$b" ]; then echo 'reboot ?'
  elif [ "$a" = "$b" ]; then echo 'reboot 0'
  else echo 'reboot 1'; fi
}

smart() {
  lsblk -drno PATH,TYPE 2>/dev/null | awk '$2 == "disk" && $1 !~ /zram|loop|mmcblk/ { print $1 }' | while read -r dev; do
    if ! out=$(sudo -n "$ROOTQ" smart "$dev" 2>/dev/null </dev/null); then echo "smart $dev noroot"; continue; fi
    printf '%s\n' "$out" | awk -v dev="$dev" '
      /overall-health|SMART Health Status/ { h = ($0 ~ /PASSED|OK/) ? "pass" : "fail" }
      /STANDBY|standby/ { s = 1 }
      $1 == "199" { crc = $10 }
      $1 == "5" || $1 == "197" || $1 == "198" { bad += $10 }
      /^Percentage Used:/ { sub(/%/, "", $3); life = 100 - $3 }
      /Percentage Used Endurance Indicator/ { life = 100 - $4 }
      $2 == "Remaining_Lifetime_Perc" && life == "" { life = $10 }
      $2 ~ /^(SSD_Life_Left|Percent_Lifetime_Remain)$/ && life == "" { life = $4 + 0 }
      END { printf "smart %s %s life=%s crc=%s bad=%d\n", dev, (h != "" ? h : (s ? "asleep" : "unknown")), life, crc, bad }'
  done
}

btrfs_errors() {
  findmnt -rn -t btrfs -o SOURCE,TARGET 2>/dev/null | awk '{ d = $1; sub(/\[.*/, "", d); if (!seen[d]++) print $2 }' | while read -r mp; do
    if ! out=$(sudo -n "$ROOTQ" btrfs-stats "$mp" 2>/dev/null </dev/null); then echo "btrfs $mp noroot"; continue; fi
    printf '%s\n' "$out" | awk -v mp="$mp" '{ n += $2 } END { printf "btrfs %s %d\n", mp, n }'
  done
}

main() {
  n=0
  disks=
  while :; do
    if [ $((n % DISK_EVERY)) -eq 0 ]; then disks=$(smart; btrfs_errors); fi
    printf '@health %s\n' "$(date +%s)"
    units; journal; reboot
    if [ -n "$disks" ]; then printf '%s\n' "$disks"; fi
    printf '@end\n'
    n=$((n + 1))
    if [ "$COUNT" -gt 0 ] && [ "$n" -ge "$COUNT" ]; then exit 0; fi
    sleep "$INTERVAL"
  done
}

# stdin is the script itself under `sh -s`; nothing in the loop may read it
main </dev/null
