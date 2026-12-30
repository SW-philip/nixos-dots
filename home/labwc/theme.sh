# labwc-theme: window frames, bar colours and wallpaper from the live drmis palette.
# shellcheck source=/dev/null
. "$HOME/.config/waybar/palette.sh"
slug=$(cat "$HOME/.local/state/theme")
conf="$HOME/.config/labwc" rail="$HOME/.config/labwc-rail"
mkdir -p "$conf" "$rail" "$HOME/.local/state"

cat > "$rail/colors.css" <<CSS
@define-color pit $PIT;
@define-color night $NIGHT;
@define-color fade $FADE;
@define-color light $LIGHT;
@define-color dawn $DAWN;
@define-color sun $SUN;
@define-color meteor $METEOR;
@define-color flare $FLARE;
CSS

cat > "$conf/themerc-override" <<RC
border.width: 2
window.titlebar.padding.width: 8
window.titlebar.padding.height: 5
window.button.width: 26
window.active.border.color: $SUN
window.inactive.border.color: $FADE
window.active.title.bg.color: $PIT
window.inactive.title.bg.color: $PIT
window.active.label.text.color: $LIGHT
window.inactive.label.text.color: $HORIZON
window.active.button.unpressed.image.color: $LIGHT
window.inactive.button.unpressed.image.color: $HORIZON
menu.border.color: $FADE
menu.items.bg.color: $PIT
menu.items.text.color: $DAWN
menu.items.active.bg.color: $SUN
menu.items.active.text.color: $NIGHT
osd.bg.color: $PIT
osd.border.color: $SUN
osd.label.text.color: $LIGHT
RC

wall=$(jq -r --arg s "$slug" '.[$s] // empty' "$WALLPAPERS")
[ -z "$wall" ] || ln -sfn "$wall" "$HOME/.local/state/labwc-wallpaper"

ln -sfn "$LOGOS/$slug.png" "$rail/logo.png"

[ "${1:-}" = --files ] && exit 0
systemctl --user is-active -q labwc-session.target || exit 0
systemctl --user try-restart labwc-rail-feeds.service labwc-rail.service labwc-wallpaper.service
pkill -HUP -x -u "$(id -u)" labwc || true
