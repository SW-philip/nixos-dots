#!/usr/bin/env bash
# horizn-iso.sh — build the horizn rescue/install ISO with the sops editor key inside, so
# horizn-install can re-key secrets for a new host offline.
#   scripts/horizn-iso.sh [out-link]        default: ./result-iso
#   scripts/horizn-iso.sh --write /dev/sdX  build, then write it to that stick
#   --universal (first)                   the horizn-live stick instead: rescue tools for
#                                         any machine, no key, no flake, no installer
# Commit first: the ISO carries the git-tracked tree, and a dirty one is refused.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
key=${SOPS_EDITOR_KEY:-$HOME/.config/sops/age/editor.age}
die() { echo "horizn-iso: $*" >&2; exit 1; }

dev=""; out=result-iso; cfg=installer
[[ ${1:-} == --universal ]] && { cfg=rescue; out=result-live; shift; }
case ${1:-} in
  --write) dev=${2:?usage: horizn-iso.sh --write /dev/sdX} ;;
  "") ;;
  *) out=$1 ;;
esac

[[ $cfg == rescue || -r $key ]] || die "no editor key at $key (scripts/sops-editor-key.sh init)"
[[ -z $(git status --porcelain) ]] || die "uncommitted changes"

HORIZN_EDITOR_KEY=$key nix build --impure -o "$out" \
  .#nixosConfigurations.$cfg.config.system.build.isoImage
iso=$(echo "$out"/iso/*.iso)
echo "built $iso ($(du -h --apparent-size "$iso" | cut -f1))"

[[ -n $dev ]] || exit 0
[[ $(lsblk -dno RM "$dev") == 1 ]] || die "$dev is not removable; refusing"
lsblk -o NAME,SIZE,MODEL,LABEL "$dev"
read -rp "Erase $dev and write the ISO? [y/N] " ok
[[ $ok == y ]] || die "not written"
sudo dd if="$iso" of="$dev" bs=4M oflag=direct conv=fsync status=progress
sync
echo "written to $dev"
