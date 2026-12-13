# Default session at the greeter on both workstations; niri is the fallback. Spec:
# docs/superpowers/specs/2026-11-29-pinnacle-session-design.md
# Only accounts whose home-manager profile imports home/pinnacle can start it:
# pinnacle-session starts the user unit pinnacle.service, so on surface the kid
# account bounces back to the greeter.
{ config, pkgs, ... }:
let
  pkg = config.programs.pinnacle.package;
in
{
  greetd.defaultSession = "pinnacle";

  programs.pinnacle = {
    enable             = true;
    xdg-portals.enable = true;
  };

  # pinnacle-session starts pinnacle.service, but nixpkgs installs neither it nor the
  # shutdown target (upstream ships them only in its own home-manager module). Copied
  # from upstream nix/modules/home-manager/default.nix, v0.2.4.
  # System-level, not home-manager's: a tmpfs home (ghost) has no unit file until home-manager
  # has activated, so the session start found nothing and logged straight out. After/Wants
  # home-manager.service also means the compositor reads ~/.config/pinnacle once it exists.
  # A static file (like niri's), not systemd.user.services: that would pin a minimal PATH
  # over the one the session imports, and Pinnacle couldn't launch anything.
  systemd.packages = [ (pkgs.runCommand "pinnacle-user-units" { } ''
    mkdir -p $out/lib/systemd/user
    cat > $out/lib/systemd/user/pinnacle.service <<'EOF'
    [Unit]
    Description=Pinnacle Wayland compositor
    BindsTo=graphical-session.target
    Wants=graphical-session-pre.target home-manager.service
    After=graphical-session-pre.target home-manager.service
    Before=graphical-session.target

    [Service]
    # nrs from inside the session must not restart the compositor under it: that kills
    # nh before it writes the boot entry. A new build takes effect at the next login.
    X-RestartIfChanged=false
    Slice=session.slice
    Type=notify
    ExecStart=${pkg}/bin/pinnacle --session
    # the client parses .proto defs at runtime and needs protoc on PATH
    ExecReload=${pkgs.coreutils}/bin/env PATH=${pkgs.protobuf}/bin:''${PATH} ${pkg}/bin/pinnacle client -e Pinnacle.reload_config()
    EOF
    cat > $out/lib/systemd/user/pinnacle-shutdown.target <<'EOF'
    [Unit]
    Description=Shutdown running Pinnacle session
    DefaultDependencies=no
    StopWhenUnneeded=yes
    Conflicts=graphical-session.target graphical-session-pre.target
    After=graphical-session.target graphical-session-pre.target
    EOF
  '') ];
}
