# niri-session runs a bare `systemctl --user import-environment`, which systemd 258 deprecates.
# Name only the variables greetd and PAM have set by then: an unset one prints a warning on the
# login screen. DISPLAY and WAYLAND_DISPLAY come later (niri imports them itself), and greetd
# never sets XDG_SESSION_CLASS.
# drop when: niri-session stops using import-all (or systemd stops warning).
{ ... }:
_final: prev: {
  niri = prev.niri.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      substituteInPlace $out/bin/niri-session \
        --replace-fail \
          "systemctl --user import-environment" \
          "systemctl --user import-environment PATH HOME USER LOGNAME SHELL XDG_RUNTIME_DIR XDG_SESSION_ID XDG_SESSION_TYPE XDG_SEAT XDG_VTNR DBUS_SESSION_BUS_ADDRESS"
    '';
  });
}
