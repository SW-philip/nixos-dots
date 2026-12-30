# grade:standalone
# Screenshots of the splash in a VM, for review without rebooting: boot and
# shutdown at set moments, then the password tile. Build from ~/nixos with
#   nix build --impure --expr 'let f = builtins.getFlake (toString ./.); p = f.nixosConfigurations.desktop.pkgs; in p.callPackage ./pkgs/horizn-plymouth/preview.nix { }'
{ testers, horizn-plymouth }:
testers.runNixOSTest {
  name = "horizn-plymouth-preview";
  nodes.machine = { pkgs, ... }: {
    boot.plymouth = { enable = true; theme = "horizn"; themePackages = [ horizn-plymouth ]; };
    environment.systemPackages = [ pkgs.plymouth ];
    # The test VM logs to ttyS0, and plymouthd forces the text splash
    # whenever it sees a serial console.
    boot.kernelParams = [ "plymouth.ignore-serial-consoles" ];
    virtualisation.resolution = { x = 1920; y = 1080; };
  };
  testScript = ''
    import time
    machine.wait_for_unit("multi-user.target")
    machine.succeed("systemctl stop getty@tty1.service")

    def run(mode, moments):
        machine.succeed("plymouth quit || true")
        machine.succeed(f"plymouthd --mode={mode} --tty=/dev/tty1")
        machine.succeed("plymouth show-splash")
        start = time.monotonic()
        for at in moments:
            time.sleep(max(0, start + at - time.monotonic()))
            machine.screenshot(f"{mode}-{int(at * 1000):05d}ms")
        machine.succeed("plymouth quit")

    run("boot", [0.3, 1.0, 1.6, 2.3, 3.0])
    run("shutdown", [0.2, 1.2, 2.0, 2.8, 3.8])

    machine.succeed("plymouth quit || true")
    machine.succeed("plymouthd --mode=boot --tty=/dev/tty1 && plymouth show-splash")
    machine.succeed("systemd-run --unit=ask plymouth ask-for-password --prompt='Unlock horizn'")
    time.sleep(3)
    machine.send_chars("abc")
    time.sleep(1)
    machine.screenshot("password")
    machine.succeed("plymouth quit")
  '';
}
