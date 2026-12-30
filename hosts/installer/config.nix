{ config, lib, pkgs, modulesPath, self, ... }:
let
  # Wrap the repo's recovery helpers as PATH commands so they're one word away
  # at 2am in a live shell. Bundled verbatim from scripts/ — kept as-is so the
  # bin name matches what's documented in CLAUDE.md / git history.
  recoveryScripts = pkgs.runCommand "rescue-scripts" { } ''
    mkdir -p $out/bin
    install -m755 ${../../scripts/desktop-enter.sh}          $out/bin/desktop-enter
    install -m755 ${../../scripts/surface-fix-bootloader.sh} $out/bin/surface-fix-bootloader
    install -m755 ${../../scripts/surface-rebuild-enclosure.sh} $out/bin/surface-rebuild-enclosure
    install -m755 ${../../scripts/enroll-secureboot-tpm2.sh} $out/bin/enroll-secureboot-tpm2
  '';

  horiznInstall = pkgs.writeShellApplication {
    name = "horizn-install";
    runtimeInputs = with pkgs; [
      gum jq gawk gnused git age sops sbctl cryptsetup btrfs-progs gptfdisk
      dosfstools e2fsprogs parted util-linux systemd
    ];
    runtimeEnv.HORIZN_BASE_REV = self.rev or self.dirtyRev or "unknown";
    text = builtins.readFile ../../scripts/horizn-install.sh;
  };

  # Every locked flake input, nested ones too, so evaluating the new host needs no network.
  flakeSources = let
    walk = depth: ins: lib.concatMap (i:
      [ i.outPath ] ++ lib.optionals (depth > 0 && i ? inputs) (walk (depth - 1) i.inputs)
    ) (lib.attrValues ins);
  in lib.unique (walk 4 self.inputs);

  # Passed in by scripts/horizn-iso.sh (--impure); passphrase-encrypted, the same file
  # key-escrow parks on the pi. Without it horizn-install refuses, rescue still works.
  editorKey = builtins.getEnv "HORIZN_EDITOR_KEY";
  full = config.horizn.iso.full;
in
{
  # false: the universal stick. Rescue tools only, nothing of the fleet's on it.
  options.horizn.iso.full = lib.mkOption { type = lib.types.bool; default = true; };

  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    ../../modules/horizn-release.nix
  ];

  config = lib.mkMerge [ {

  networking.hostName = if full then "horizn-rescue" else "horizn-live";
  boot.zfs.forceImportRoot = false;

  # iso-image.nix names the file from baseName; fileName alone only changes what it reports.
  image.baseName = lib.mkForce "${config.networking.hostName}-${config.system.nixos.label}-${pkgs.stdenv.hostPlatform.system}";

  # Disk + boot surgery toolkit, plus the flake's own recovery scripts.
  environment.systemPackages = with pkgs; [
    cryptsetup btrfs-progs sbctl
    parted gptfdisk dosfstools e2fsprogs ntfs3g
    nvd git tmux vim ripgrep fd bat fastfetch
    pciutils usbutils lshw smartmontools nvme-cli
    rsync curl wget
  ];
  nix.settings.experimental-features = [ "nix-command" "flakes" ]; # grade:host-specific
  # A serial shell too, for driving it from a VM; tty0 last keeps the screen primary.
  boot.kernelParams = [ "console=ttyS0,115200n8" "console=tty0" ];

  # Reliable rescue shell over fancy: system-wide zsh with the niceties, no
  # home-manager (keeps the ISO lean and the build from dragging in the HM
  # closure). p10k lives in the daily config, not the rescue stick.
  programs.zsh = {
    enable = true;
    autosuggestions.enable = true;
    syntaxHighlighting.enable = true;
  };
  users.users.root.shell = pkgs.zsh;
  users.users.nixos.shell = pkgs.zsh;
  # An empty ~/.zshrc, or zsh greets every login with its new-user wizard.
  systemd.tmpfiles.rules = [ "f /root/.zshrc" "f /home/nixos/.zshrc 0644 nixos users" ];

  # Bigger ISO is fine; this is a rescue stick, not a download.
  isoImage.squashfsCompression = "zstd -Xcompression-level 6";
  }

  (lib.mkIf full {
  environment.systemPackages = [ recoveryScripts horiznInstall ];

  # The template host's whole closure: an install copies from the stick instead of
  # building, and works with no network at all.
  isoImage.storeContents = map (h: self.nixosConfigurations.${h}.config.system.build.toplevel)
    [ "horizn-template" "horizn-template-bios" ] ++ flakeSources;
  environment.etc."horizn/editor.age" = lib.mkIf (editorKey != "") {
    source = builtins.path { path = editorKey; name = "editor.age"; };
  };

  # The flake itself, frozen at the git-tracked snapshot this ISO was built
  # from, for offline `nixos-install --flake /etc/nixos-flake#<host>`.
  environment.etc."nixos-flake".source = self;

  # Login banner: point future-2am-Phil at the tools.
  services.getty.helpLine = lib.mkAfter ''

    horizn-rescue — flake at /etc/nixos-flake
      sudo horizn-install        erase a disk and install a new fleet workstation
      desktop-enter            chroot into the desktop install (LUKS+btrfs)
      surface-fix-bootloader   re-sign / fix lanzaboote on surface
      enroll-secureboot-tpm2   re-enroll secure boot + TPM2
      offline rebuild:  nixos-install --flake /etc/nixos-flake#desktop
  '';
  })

  (lib.mkIf (!full) {
  services.getty.helpLine = lib.mkAfter ''

    horizn-live — a rescue shell for any machine
      disks: lsblk, parted, gdisk, cryptsetup, btrfs, ntfs-3g, smartctl
      network: nmtui (wifi), curl, rsync
  '';
  })
  ];
}
