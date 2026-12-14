# The session every graphical account needs, whatever it runs: the theme engine (drmis),
# lock and idle, notifications, the rail's feeds, the look. No shells, terminals, file
# managers or other apps: those are base.nix, which kid leaves out.
{ inputs, pkgs, lib, config, ... }:
{
  imports = [
    ../modules/home-options.nix
    ../home/session-unit.nix
    ../home/waybar
    ../home/niri/swaync
    ../home/hyprlock
    ../home/hypridle.nix
    ../home/desktop-prefs.nix
    ../home/eww
    ../home/theme
    ../home/session
    ../home/session/display-audio.nix
    ../home/niri
    ../home/niri/xwayland-satellite.nix
    ../home/usb-notify.nix
    ../home/bluetooth-battery-notify.nix
    ../home/bluetooth-device-probe.nix
    ../home/screenshot-sound.nix
    ../home/resource-warn.nix
    ../home/settings.nix
    ../home/snark.nix
    ../home/polkit-agent.nix
  ];

  ########################################
  # Session / GTK
  ########################################
  gtk = {
    enable = true;
    gtk4.theme = config.gtk.theme;
    theme = {
      name    = "Adwaita-dark";
      package = pkgs.gnome-themes-extra;
    };
    iconTheme = {
      name    = "Papirus-Dark";
      package = pkgs.papirus-icon-theme;
    };
  };

  # home-manager's gtk module only writes gtk-3.0/gtk-4.0 settings.ini, never
  # dconf — so without this, org/gnome/desktop/interface.color-scheme stays
  # at the GNOME default (light) even though gtk.theme.name above is dark.
  # Firefox's native urlbar widgets follow settings.ini (dark) while its own
  # "Auto" chrome theme follows this dconf key (light) — the mismatch is a
  # white urlbar with white text. Both hosts need the same value here.
  dconf.settings."org/gnome/desktop/interface" = {
    color-scheme = "prefer-dark";
    gtk-theme    = "Adwaita-dark";
  };

  home.pointerCursor = {
    enable  = true;
    name    = "posys_cursor_scalable";
    package = inputs.posys-cursor.packages.${pkgs.stdenv.hostPlatform.system}.default;
    size    = 48;
    gtk.enable = true;
  };

  xdg.portal.config.common.default = "*";

  xdg.configFile."systemd/user/xdg-desktop-portal-gnome.service.d/unset-gdk-backend.conf".text = ''
    [Service]
    UnsetEnvironment=GDK_BACKEND
  '';

  xdg.dataFile."mime/packages/custom-dev.xml".text = ''
    <?xml version="1.0" encoding="UTF-8"?>
    <mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">
      <mime-type type="text/x-nix">
        <comment>Nix expression</comment>
        <glob pattern="*.nix"/>
        <sub-class-of type="text/plain"/>
      </mime-type>
      <mime-type type="text/x-conf">
        <comment>Configuration file</comment>
        <glob pattern="*.conf"/>
        <sub-class-of type="text/plain"/>
      </mime-type>
    </mime-info>
  '';

  home.activation.papirus-violet = lib.hm.dag.entryAfter ["writeBoundary"] ''
    export PATH="${pkgs.gawk}/bin:${pkgs.coreutils}/bin:$PATH"
    _ICONS="$HOME/.local/share/icons"
    _THEME="$_ICONS/Papirus-Dark"
    _SRC="${pkgs.papirus-icon-theme}/share/icons/Papirus-Dark"
    _FLUENT="${pkgs.fluent-icon-theme}/share/icons/Fluent-dark/scalable/places"
    _STAMP="$_ICONS/.papirus-dark-src"
    if [ "$(cat "$_STAMP" 2>/dev/null)" != "${pkgs.papirus-icon-theme}:${pkgs.fluent-icon-theme}" ]; then
      $DRY_RUN_CMD rm -rf "$_THEME"
      $DRY_RUN_CMD cp -rL "$_SRC" "$_THEME"
      $DRY_RUN_CMD chmod -R u+w "$_THEME"
      $DRY_RUN_CMD ${pkgs.papirus-folders}/bin/papirus-folders -C violet -t Papirus-Dark
      for _SIZE in 16x16 22x22 24x24 32x32 48x48 64x64; do
        _DIR="$_THEME/$_SIZE/mimetypes"
        [ -d "$_DIR" ] || continue
        $DRY_RUN_CMD ln -sf text-x-haskell.svg      "$_DIR/text-x-nix.svg"
        $DRY_RUN_CMD ln -sf text-x-systemd-unit.svg "$_DIR/text-x-conf.svg"
      done
      # Fluent ships an actual "folder-violet" alias (-> purple-folder.svg) with a layered/sheen
      # look, unlike Papirus's flat recolor. Swap it in for the generic + bookmark places Nemo
      # renders; papirus-folders' violet recolor above still covers the long tail of app-specific
      # folder icons (git/steam/docker/...) Fluent doesn't ship colored variants of.
      for _PLACES in "$_THEME"/*/places; do
        [ -d "$_PLACES" ] || continue
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder.svg"             "$_PLACES/folder.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-documents.svg"   "$_PLACES/folder-documents.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-download.svg"    "$_PLACES/folder-download.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-download.svg"    "$_PLACES/folder-downloads.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-music.svg"       "$_PLACES/folder-music.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-pictures.svg"    "$_PLACES/folder-pictures.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-publicshare.svg" "$_PLACES/folder-public.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-publicshare.svg" "$_PLACES/folder-publicshare.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-recent.svg"      "$_PLACES/folder-recent.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-templates.svg"   "$_PLACES/folder-templates.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-video.svg"       "$_PLACES/folder-video.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-folder-video.svg"       "$_PLACES/folder-videos.svg"
        $DRY_RUN_CMD ln -sf "$_FLUENT/purple-user-desktop.svg"       "$_PLACES/user-desktop.svg"
      done
      $DRY_RUN_CMD printf '%s' "${pkgs.papirus-icon-theme}:${pkgs.fluent-icon-theme}" > "$_STAMP"
    fi
    $DRY_RUN_CMD ${pkgs.shared-mime-info}/bin/update-mime-database \
      "$HOME/.local/share/mime"
  '';

  home.stateVersion = "25.11";
  home.sessionPath = [ "$HOME/.local/bin" ];

  ########################################
  # systemd user services
  ########################################
  systemd.user.startServices = "sd-switch";

  systemd.user.services = lib.optionalAttrs config.myConfig.clipboardHistory (lib.genAttrs' [ "text" "image" ] (type: lib.nameValuePair "cliphist-${type}" {
    Unit = {
      Description = "cliphist ${type} clipboard watcher";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type ${type} --watch ${pkgs.cliphist}/bin/cliphist store -max-items 400";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  }));
}
