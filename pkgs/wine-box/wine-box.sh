# Run a Windows program in a sandbox. Installed under the name of every wine tool, so
# nothing on PATH reaches the unboxed one.
#
#   wine [--net] [--pad] [--to DIR]... PROGRAM.exe [args]
#   winecfg | regedit | wineboot | msiexec | ...    winetricks (always has internet)
#
# The program sees the Wine prefix, the folder it lives in, the GPU, sound and gamepads:
# no home folder, no D-Bus, no Wayland socket, no keyboards or mice under /dev/input.
#   --net     internet through pasta; this PC, the LAN and the tailnet stay unreachable
#   --pad     mirror Sony pads as Xbox 360 ones (xbox-pad.py)
#   --to DIR  also show DIR, writable: somewhere for an installer to install to
#
# Still open to it: the microphone, other XWayland windows and the clipboard.

tool=${0##*/}
[[ $tool != wine-box ]] || tool=wine

# Caps from the 2026-11-05 runaway: ~20k tiny processes and 45 GB of RAM + swap in 17
# minutes. MemoryMax alone wouldn't help, a capped cgroup just pushes the rest into swap.
# TasksMax counts threads: BeamNG hit 256 while loading a level, and 12G of RAM.
if [[ -z ${WINE_BOX_SCOPED:-} ]]; then
  export WINE_BOX_SCOPED=1
  exec systemd-run --user --scope --collect --quiet \
    -p TasksMax=2048 -p MemoryMax=20G -p MemorySwapMax=4G "$0" "$@"
fi

fail() { echo "wine-box: $1" >&2; notify-send -a wine "Windows program not started" "$1" 2>/dev/null || true; exit 1; }

net=0 pad=0 shown=()
[[ $tool != winetricks ]] || net=1
while (($#)); do
  case $1 in
    --net) net=1 ;;
    --pad) pad=1 ;;
    --to) [[ -d ${2:-} ]] || fail "--to needs an existing folder"; shown+=("$(realpath "$2")"); shift ;;
    --) shift; break ;;
    *) break ;;
  esac
  shift
done

run=${XDG_RUNTIME_DIR:?}
prefix=$(realpath -m "${WINEPREFIX:-$HOME/.wine}")
mkdir -p "$prefix/.cache"

# Folders holding unrelated things: show only the one file from them, read-only.
broad() {
  local d=$1 up=${1%/*}
  [[ $d == / || $up == "" || $d == "$HOME" || $up == "$HOME" || $up == /srv || $up == /srv/prepko || $up == /srv/roms ]]
}

args=() binds=()
for a in "$@"; do
  if [[ -f $a ]]; then
    a=$(realpath "$a") d=${a%/*}
    if [[ $a == /srv/roms/pc/*/* ]]; then
      d=${a#/srv/roms/pc/}; shown+=("/srv/roms/pc/${d%%/*}")
    elif [[ $a == "$prefix"/* ]]; then
      :
    elif broad "$d"; then
      binds+=(--ro-bind "$a" "$a")
    else
      shown+=("$d")
    fi
  fi
  args+=("$a")
done

cwd=$(pwd -P) chdir=$prefix
for d in "${shown[@]}"; do
  binds+=(--bind "$d" "$d")
  [[ $cwd/ != "$d"/* ]] || chdir=$cwd
done

# Each box has its own /tmp, where wineserver keeps its socket: two boxes on one prefix would
# run two wineservers and corrupt the registry.
exec 9> "$run/wine-box-$(cksum <<<"$prefix" | cut -d' ' -f1).lock"
flock -n 9 || fail "Another Windows program is still running."

# Started outside the box because it needs /dev/uinput, which could also type for the user.
if ((pad)); then
  coproc PAD { exec wine-box-xbox-pad 9>&-; }
  read -r -t 5 _ <&"${PAD[0]}" || echo "wine-box: no Xbox pad mirror" >&2
  udevadm settle -t 2 || true
fi

# Gamepad nodes only. prepko is in the input group, so the whole directory would be a keylogger.
# Sony originals stay out when mirrored, or a game sees two pads.
devs=()
for n in /dev/input/event*; do
  props=$(udevadm info -q property -n "$n" 2>/dev/null) || continue
  [[ $props == *ID_INPUT_JOYSTICK=1* && $props != *ID_INPUT_KEYBOARD=1* && $props != *ID_INPUT_MOUSE=1* ]] || continue
  ((pad)) && [[ $(cat "/sys/class/input/${n##*/}/device/id/vendor" 2>/dev/null) == 054c ]] && continue
  devs+=(--dev-bind "$n" "$n")
done
for n in /dev/dri /dev/ntsync /dev/nvidia0 /dev/nvidiactl /dev/nvidia-modeset /dev/nvidia-uvm /dev/nvidia-uvm-tools; do
  devs+=(--dev-bind-try "$n" "$n")
done

etc=()
for f in static egl nvidia fonts ssl passwd group nsswitch.conf localtime zoneinfo; do
  etc+=(--ro-bind-try "/etc/$f" "/etc/$f")
done

x=${DISPLAY:-:0} x=${x#*:} x=/tmp/.X11-unix/X${x%%.*}

# The caller's environment stays out: it can hold tokens.
# The box lives until the last Windows process is gone, since loaders exit before their game.
# shellcheck disable=SC2016 # expanded inside the box
box=(bwrap --unshare-user --uid "$(id -u)" --gid "$(id -g)" --unshare-pid --unshare-uts --hostname pc
  --unshare-cgroup-try --cap-drop ALL --die-with-parent --new-session
  --ro-bind /nix/store /nix/store --ro-bind /sys /sys --proc /proc --dev /dev --tmpfs /tmp --tmpfs "$HOME"
  --ro-bind-try /run/opengl-driver /run/opengl-driver --ro-bind-try /run/opengl-driver-32 /run/opengl-driver-32
  --ro-bind-try /run/udev/data /run/udev/data
  "${etc[@]}" --ro-bind "$WINE_BOX_HOSTS" /etc/hosts --ro-bind "$WINE_BOX_RESOLV" /etc/resolv.conf
  "${devs[@]}" --perms 0700 --dir "$run"
  --ro-bind-try "$x" "$x" --ro-bind-try "$run/pulse/native" "$run/pulse/native"
  --bind "$prefix" "$prefix" "${binds[@]}" --chdir "$chdir"
  --clearenv --setenv HOME "$HOME" --setenv USER "${USER:-$(id -un)}" --setenv PATH "$WINE_BOX_PATH"
  --setenv XDG_RUNTIME_DIR "$run" --setenv XDG_CACHE_HOME "$prefix/.cache"
  --setenv __GL_SHADER_DISK_CACHE_PATH "$prefix/.cache" --setenv PULSE_SERVER "unix:$run/pulse/native"
  --setenv DISPLAY "${DISPLAY:-:0}" --setenv LANG "${LANG:-C.UTF-8}" --setenv WINEPREFIX "$prefix"
  --setenv WINE_BOX_PAD "$pad"
)
((net)) || box+=(--unshare-net)
for v in WINEDEBUG WINEDLLOVERRIDES WINEARCH DXVK_HUD TERM; do
  [[ -z ${!v:-} ]] || box+=(--setenv "$v" "${!v}")
done
# Hidraw=0 and the SDL ignore list hide a Sony original from Wine. winebus only reads the key
# when the prefix starts, hence the wait before the program.
# shellcheck disable=SC2016
box+=(bash -c '
  if [ "$WINE_BOX_PAD" = 1 ]; then
    export SDL_GAMECONTROLLER_IGNORE_DEVICES=0x054c/0x05c4,0x054c/0x09cc,0x054c/0x0ce6,0x054c/0x0df2
    if ! grep -qsF "winebus\\\\Devices\\\\054C]" "$WINEPREFIX/system.reg"; then
      wine reg add "HKLM\\System\\CurrentControlSet\\Services\\winebus\\Devices\\054C" /v Hidraw /t REG_DWORD /d 0 /f
      timeout 15 wineserver -w
    fi
  fi
  "$@"; rc=$?
  wineserver -w
  exit $rc' wine-box "$tool" "${args[@]}")

((net)) || exec "${box[@]}"

# pasta gives the box its own network; the unreachable routes fence off everything private, and
# the box has no capability to remove them. DNS goes to pasta, which asks this host's resolver.
# Not exec: pasta closes inherited files, and this shell has to keep holding the lock.
# shellcheck disable=SC2016 # expanded inside the namespace
pasta --quiet --config-net -4 -a 10.0.2.15 -n 24 -g 10.0.2.2 --no-map-gw --dns-forward 10.0.2.3 \
  -t none -u none -T none -U none -- bash -ec '
    for r in 10.0.0.0/8 100.64.0.0/10 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16; do ip route add unreachable "$r"; done
    exec "$@"' wine-box "${box[@]}"
