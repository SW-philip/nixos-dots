#!/usr/bin/env bash
# horizn-install — make a blank machine a fleet workstation for prepko, from the rescue
# ISO (design: docs/superpowers/specs/2026-11-27-horizn-install-design.md). UEFI gets
# lanzaboote; legacy BIOS (booted without /sys/firmware/efi) gets GRUB and a plain /boot.
#   sudo horizn-install
# Every prompt has an override, so a VM run needs no typing:
#   HORIZN_NAME=<name> HORIZN_NICK=<hostName> HORIZN_LAPTOP|HORIZN_TOUCH|HORIZN_HIDPI=yes|no
#   HORIZN_DISK=/dev/vda HORIZN_WIPE=yes HORIZN_LUKS_PASS_FILE=<file>
#   HORIZN_TEST_HASH=<crypt hash>  VM tests only: skip the re-key, log in with this password
set -euo pipefail

FLAKE=${HORIZN_FLAKE:-/etc/nixos-flake}
EDITOR_KEY=${HORIZN_EDITOR_KEY:-/etc/horizn/editor.age}
BASE_REV=${HORIZN_BASE_REV:-unknown}
USER_NAME=prepko
MNT=/mnt

die() { echo "horizn-install: $*" >&2; exit 1; }
# Plain escapes: gum style asks the terminal for its background colour, which a VT or
# serial console never answers, so every call stalls and leaves ]11;? on screen.
say() { printf '\e[1m%s\e[0m\n' "$*"; }
step() { printf '\n\e[1;4m%s\e[0m\n' "$*"; }
box() { printf '\n'; printf '  %s\n' "$@"; printf '\n'; }

# ask VAR "prompt" [placeholder]: the HORIZN_ override if set, else gum input.
ask() {
  local var=HORIZN_$1 v
  v=${!var:-}
  [[ -n $v ]] || v=$(gum input --prompt "$2 " --placeholder "${3:-}")
  printf '%s' "$v"
}

# yesno VAR "question": prints true/false for Nix.
yesno() {
  local var=HORIZN_$1
  case ${!var:-} in
    yes) echo true; return ;;
    no) echo false; return ;;
  esac
  if gum confirm "$2"; then echo true; else echo false; fi
}

[[ $EUID -eq 0 ]] || die "run as root: sudo horizn-install"
bios=no; [[ -d /sys/firmware/efi ]] || bios=yes
[[ -d $FLAKE ]] || die "no flake at $FLAKE"
has_tpm=no; [[ -e /dev/tpmrm0 ]] && has_tpm=yes
test_hash=${HORIZN_TEST_HASH:-}
if [[ -z $test_hash && ! -e $EDITOR_KEY ]]; then
  die "no sops editor key on this stick ($EDITOR_KEY), so the new host could never decrypt your password. Rebuild the ISO with scripts/horizn-iso.sh on desktop"
fi

box "horizn-install" \
  "Erases one disk and installs a fleet workstation for $USER_NAME." \
  "Firmware: $([[ $bios == yes ]] && echo "legacy BIOS (GRUB, no Secure Boot)" || echo UEFI)   TPM2: $has_tpm"

############################################################
step "1. This machine"
############################################################
name=$(ask NAME "Short name (ssh alias, flake attr):" "thinkpad")
[[ $name =~ ^[a-z][a-z0-9-]{1,14}$ ]] || die "name must be lowercase letters, digits or -, 2-15 long"
[[ -e $FLAKE/hosts/$name ]] && die "hosts/$name already exists in the flake"
jq -e --arg n "$name" 'has($n)' "$FLAKE/hosts/inventory.json" >/dev/null && die "$name is already in hosts/inventory.json"
nick=$(ask NICK "Hostname:" "SW$name")
[[ -n $nick ]] || nick=SW$name
[[ $nick =~ ^[A-Za-z][A-Za-z0-9-]{1,30}$ ]] || die "hostname must be letters, digits or -"
laptop=$(yesno LAPTOP "Is it a laptop (battery, backlit screen)?")
touch=$(yesno TOUCH "Does it have a touchscreen?")
hidpi=$(yesno HIDPI "Is the built-in screen high-DPI (needs fractional scaling)?")

############################################################
step "2. Disk"
############################################################
# The stick the ISO runs from is never offered.
boot_src=$(findmnt -no SOURCE /iso 2>/dev/null || true)
boot_disk=""
[[ -n $boot_src ]] && boot_disk=/dev/$(lsblk -no PKNAME "$boot_src" | head -1)
disk=${HORIZN_DISK:-}
if [[ -z $disk ]]; then
  mapfile -t disks < <(lsblk -dnpo NAME,SIZE,MODEL,TYPE | awk '$NF == "disk"' \
    | sed 's/[[:space:]]*disk$//' | grep -v -e '^/dev/zram' -e "^${boot_disk:-/nonexistent} ")
  ((${#disks[@]})) || die "no disk to install to"
  disk=$(gum choose --header "Install to (everything on it is erased):" "${disks[@]}" | awk '{print $1}')
fi
[[ -b $disk ]] || die "$disk is not a block device"
[[ $disk == "$boot_disk" ]] && die "$disk is the stick this runs from"
lsblk -o NAME,SIZE,MODEL,FSTYPE,LABEL "$disk"
if [[ ${HORIZN_WIPE:-} != yes ]]; then
  typed=$(gum input --prompt "Type $(basename "$disk") to erase it: ")
  [[ $typed == "$(basename "$disk")" ]] || die "not confirmed, nothing touched"
fi

if [[ -n ${HORIZN_LUKS_PASS_FILE:-} ]]; then
  luks_pass=$(<"$HORIZN_LUKS_PASS_FILE")
else
  say "Disk passphrase: typed at every boot until a TPM2 unlock is enrolled."
  luks_pass=$(gum input --password --prompt "Passphrase: ")
  [[ $(gum input --password --prompt "Again: ") == "$luks_pass" ]] || die "passphrases differ, nothing touched"
fi
[[ ${#luks_pass} -ge 8 ]] || die "passphrase shorter than 8 characters, nothing touched"

############################################################
step "3. Partition, encrypt, subvolumes"
############################################################
umount -R "$MNT" 2>/dev/null || true
cryptsetup close cryptroot 2>/dev/null || true
wipefs -af "$disk" >/dev/null
sgdisk --zap-all "$disk" >/dev/null
if [[ $bios == yes ]]; then
  # GRUB embeds its core in the 1 MiB bios_grub partition; LUKS2 is read by the initrd, not GRUB.
  sgdisk -n1:0:+1M -t1:ef02 -c1:horizn-bios -n2:0:+1G -t2:8300 -c2:horizn-boot \
    -n3:0:0 -t3:8309 -c3:horizn-luks "$disk" >/dev/null
  # Some pre-UEFI firmware won't boot a disk whose protective MBR isn't marked active.
  parted -s "$disk" disk_set pmbr_boot on
else
  sgdisk -n1:0:+1G -t1:ef00 -c1:horizn-esp -n2:0:0 -t2:8309 -c2:horizn-luks "$disk" >/dev/null
fi
partprobe "$disk"; udevadm settle
mapfile -t parts < <(lsblk -lnpo NAME,TYPE "$disk" | awk '$2 == "part" {print $1}')
if [[ $bios == yes ]]; then
  boot=${parts[1]}; luks=${parts[2]}
  mkfs.ext4 -q -F -L horizn-boot "$boot"
else
  boot=${parts[0]}; luks=${parts[1]}
  mkfs.fat -F 32 -n HORIZN-ESP "$boot" >/dev/null
fi
printf '%s' "$luks_pass" | cryptsetup luksFormat --type luks2 --batch-mode --key-file - "$luks"
printf '%s' "$luks_pass" | cryptsetup open --key-file - "$luks" cryptroot
unset luks_pass
mkfs.btrfs -f -L horizn /dev/mapper/cryptroot >/dev/null

mount -o subvolid=5 /dev/mapper/cryptroot "$MNT"
for s in @ @home @nix @persist; do btrfs -q subvolume create "$MNT/$s"; done
# modules/root-rollback.nix recreates @ from this at every boot.
btrfs -q subvolume snapshot -r "$MNT/@" "$MNT/@blank"
umount "$MNT"

opts=compress=zstd,noatime
mount -o "subvol=@,$opts" /dev/mapper/cryptroot "$MNT"
mkdir -p "$MNT"/{home,nix,persist,boot}
mount -o "subvol=@home,$opts" /dev/mapper/cryptroot "$MNT/home"
mount -o "subvol=@nix,$opts" /dev/mapper/cryptroot "$MNT/nix"
mount -o "subvol=@persist,$opts" /dev/mapper/cryptroot "$MNT/persist"
if [[ $bios == yes ]]; then mount "$boot" "$MNT/boot"
else mount -o fmask=0077,dmask=0077 "$boot" "$MNT/boot"; fi

############################################################
step "4. Keys"
############################################################
install -d -m 700 "$MNT/persist/var/lib/sops-nix"
age-keygen -o "$MNT/persist/var/lib/sops-nix/key.txt" 2>/dev/null
chmod 600 "$MNT/persist/var/lib/sops-nix/key.txt"
age_pub=$(age-keygen -y "$MNT/persist/var/lib/sops-nix/key.txt")
echo "host age key: $age_pub"

if [[ $bios == no ]]; then
  install -d -m 700 "$MNT/persist/var/lib/sbctl"
  # Landlock confines sbctl to its default paths; these are under /mnt.
  sbctl --disable-landlock create-keys -d "$MNT/persist/var/lib/sbctl/GUID" -e "$MNT/persist/var/lib/sbctl/keys" >/dev/null
  # lanzaboote signs from /var/lib/sbctl during the install, before impermanence binds it.
  install -d "$MNT/var/lib/sbctl"
  mount --bind "$MNT/persist/var/lib/sbctl" "$MNT/var/lib/sbctl"
fi

############################################################
step "5. Host in the flake"
############################################################
repo=$MNT/home/$USER_NAME/nixos
install -d -m 700 "$MNT/home/$USER_NAME"
cp -r "$FLAKE/." "$repo"
chmod -R u+w "$repo"
g() { git -C "$repo" -c user.name=horizn-install -c user.email=horizn-install@localhost "$@"; }
g init -q -b main
# -f: secrets/ is gitignored but tracked, and the snapshot holds tracked files only.
g add -Af
g commit -q -m "horizn-install: snapshot of $BASE_REV"
g checkout -q -b "horizn/$name"

install -d "$repo/hosts/$name"
nixos-generate-config --root "$MNT" --no-filesystems --show-hardware-config > "$repo/hosts/$name/hardware.nix"
machine_id=$(systemd-id128 new)
# GRUB's target by a stable id: sdX letters move when a stick or second disk is plugged in.
grub_disk=$disk
for l in /dev/disk/by-id/ata-* /dev/disk/by-id/nvme-* /dev/disk/by-id/virtio-*; do
  [[ -e $l && $l != *-part* && $(readlink -f "$l") == "$disk" ]] && { grub_disk=$l; break; }
done
{
  cat <<EOF
# Written by horizn-install. Shared workstation setup: roles/horizn-host.nix.
{ lib, ... }:
{
  imports = [
    ../../roles/horizn-host.nix
    ./hardware.nix
  ];

  networking.hostName = "$nick";
  myConfig = { onBattery = $laptop; hasBacklight = $laptop; hasTouch = $touch; hiDpi = $hidpi; };

  environment.etc."machine-id" = {
    text = "$machine_id\n";
    mode = "0444";
  };
EOF
  if [[ $bios == yes ]]; then
    cat <<EOF

  # Legacy BIOS: GRUB in this disk's MBR instead of lanzaboote (roles/horizn-host.nix).
  horizn.biosDisk = "$grub_disk";
EOF
  fi
  if [[ -n $test_hash ]]; then
    cat <<EOF

  # VM test install (HORIZN_TEST_HASH): no re-key, so a fixed password instead of sops.
  users.users.$USER_NAME.hashedPasswordFile = lib.mkForce null;
  users.users.$USER_NAME.hashedPassword = lib.mkForce "$test_hash";
EOF
  fi
  echo "}"
} > "$repo/hosts/$name/config.nix"

ts=${nick,,}
jq --arg n "$name" --arg nick "$nick" --arg ts "$ts" \
  '. + {($n): {nick: $nick, ts: $ts, ip: null, class: "horizn"}}' \
  "$repo/hosts/inventory.json" > "$repo/hosts/inventory.json.new"
mv "$repo/hosts/inventory.json.new" "$repo/hosts/inventory.json"

if [[ -z $test_hash ]]; then
  # The new key goes on every file surface can read: those are the workstation files.
  awk -v n="$name" -v k="$age_pub" '
    { lines[NR] = $0 } /^[[:space:]]*-[[:space:]]*&[a-z0-9-]+[[:space:]]+age1/ { last = NR }
    END { for (i = 1; i <= NR; i++) { print lines[i]; if (i == last) print "  - &" n " " k } }
  ' "$repo/.sops.yaml" > "$repo/.sops.yaml.new"
  sed -i -E "/-[[:space:]]*age:[[:space:]]*\[/ s/\*surface([],])/*surface, *$name\1/" "$repo/.sops.yaml.new"
  mv "$repo/.sops.yaml.new" "$repo/.sops.yaml"
  step "6. Re-key secrets"
  say "Type the sops editor passphrase (the one in your password manager)."
  # Lint evaluates every host; check-hosts.sh runs it once the branch is on desktop.
  (cd "$repo" && SOPS_EDITOR_KEY=$EDITOR_KEY SOPS_EDITOR_LINT=true scripts/sops-editor-key.sh sync)
fi
g add -A
g commit -q -m "hosts: add $name (horizn-install)"

############################################################
step "7. Install"
############################################################
# Evaluating the flake plus the live ISO's RAM-backed store overruns 4 GB and the
# machine thrashes to a halt; swap on the new disk lets both page out.
swap=""
if (( $(awk '/^MemTotal/ {print $2}' /proc/meminfo) < 7 * 1024 * 1024 )); then
  swap=$MNT/horizn-install.swap
  btrfs -q filesystem mkswapfile --size 8g "$swap"
  swapon "$swap"
  say "Low RAM: 8 GiB of temporary swap on $disk for the install."
fi
# writeText/runCommandLocal set allowSubstitutes = false, so without this every one of
# ~1700 small files on the stick is rebuilt into /mnt instead of copied.
nixos-install --root "$MNT" --flake "$repo#$name" --no-root-passwd --no-channel-copy \
  --option always-allow-substitutes true
[[ -z $swap ]] || { swapoff "$swap"; rm -f "$swap"; }
# uid 1000 / users: prepko is the first normal account on every workstation.
chown -R 1000:100 "$MNT/home/$USER_NAME"

[[ $bios == yes ]] || umount "$MNT/var/lib/sbctl"
umount -R "$MNT"
cryptsetup close cryptroot

############################################################
step "Done"
############################################################
box "$nick is installed. Remove the stick and reboot." "" \
  "After the first login, connect it to the tailnet:" \
  "  sudo tailscale up" \
  "Then on desktop, pull the host in:" \
  "  git fetch ssh://$USER_NAME@<its address>/~/nixos horizn/$name" \
  "  git cherry-pick FETCH_HEAD   # on wip; fill in its ip in hosts/inventory.json" \
  "  scripts/check-hosts.sh" \
  "$(if [[ $bios == yes ]]; then echo "Legacy BIOS: no Secure Boot or TPM2 unlock, the disk passphrase stays at every boot."
     elif [[ $has_tpm == yes ]]; then echo "Unlock without the passphrase: enroll-secureboot-tpm2 (on $nick)"
     else echo "No TPM2 here: the disk passphrase stays at every boot."; fi)"
