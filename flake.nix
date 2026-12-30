{
  description = "NixOS flake: desktop + surface (unstable), retro + pi (26.05)";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Desktop's kernel only (hosts/desktop/hardware.nix): the last unstable
    # with zen 7.2.x. 7.3.4-zen1 panicked at boot in a QEMU test of this config.
    nixpkgs-kernel.url = "github:NixOS/nixpkgs/f4a03c008967841f2a0b3cb7c436fc6fc31671f6";
    # floorp-bin was dropped from nixpkgs 2026-12-12; this is the last rev that still has it.
    nixpkgs-floorp.url = "github:NixOS/nixpkgs/c555305170f8bdcc9d420912c04cdf3d6d61d08c";
    nixos-hardware.url = "github:NixOS/nixos-hardware";
    nixos-hardware.inputs.nixpkgs.follows = "nixpkgs";
    home-manager-unstable.url = "github:nix-community/home-manager/master";
    home-manager-unstable.inputs.nixpkgs.follows = "nixpkgs-unstable";
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";
    lanzaboote.url = "github:nix-community/lanzaboote";
    lanzaboote.inputs.nixpkgs.follows = "nixpkgs";
    # Only lanzaboote's own dev checks use it.
    lanzaboote.inputs.pre-commit.follows = "";
    impermanence.url = "github:nix-community/impermanence";
    impermanence.inputs.nixpkgs.follows = "nixpkgs";
    impermanence.inputs.home-manager.follows = "home-manager-unstable";
    claude-code.url = "github:sadjow/claude-code-nix";
    claude-code.inputs.nixpkgs.follows = "nixpkgs";
    posys-cursor = {
      url = "github:Morxemplum/posys-cursor-scalable";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    nirinit.url = "github:amaanq/nirinit";
    nirinit.inputs.nixpkgs.follows = "nixpkgs";
    sqlch.url = "github:SW-philip/sqlch/unstable";
    sqlch.inputs.nixpkgs.follows = "nixpkgs";
    # Built from main with local patches (overlays/pinnacle.nix); nixpkgs only has 0.2.4.
    pinnacle = {
      url = "github:pinnacle-comp/pinnacle/12d0241ea6ef612d7e31596e4b2efb4c38565e83";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    zen-browser.url = "github:0xc000022070/zen-browser-flake";
    zen-browser.inputs.nixpkgs.follows = "nixpkgs-unstable";

  };

  outputs = inputs@{
    self,
    nixpkgs,
    nixpkgs-unstable,
    home-manager-unstable,
    lanzaboote,
    claude-code,
    ...
  }:
  let
    inherit (nixpkgs) lib;
    system = "x86_64-linux";
    # Module args for every NixOS and home-manager module: the port registry,
    # fleet inventory, systemd sandbox baseline and themes, so no module imports them by relative path.
    fleetArgs = {
      inherit inputs;
      ports     = import ./hosts/ports.nix;
      inventory = import ./hosts/inventory.nix;
      sandbox   = import ./lib/sandbox.nix;
      allThemes = import ./lib/themes.nix { inherit lib; };
    };
    pkgsFor = system:
      import nixpkgs {
        inherit system;
        overlays = [ self.overlays.default ];
        config.allowUnfree = true;
      };
    overlayModule = {
      nixpkgs.overlays = [
        self.overlays.default
        claude-code.overlays.default
      ];
    };
    allowUnfreeModule = {
      nixpkgs.config.allowUnfree = true;
    };
    # `nixos-version --configuration-revision` reads this back; fleet-status compares it to git.
    revModule = {
      system.configurationRevision = self.rev or self.dirtyRev or "unknown";
    };

    hmBase = {
      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.extraSpecialArgs = fleetArgs;
      # Activate each user's HM environment on-demand at their own login instead
      # of gating all logins on every configured user's activation at boot.
      home-manager.startAsUserService = true;
      # HM master trails nixpkgs-unstable's release bump (27.05 vs 26.11),
      # so the version check warns on every build for every user.
      home-manager.sharedModules = [ { home.enableNixpkgsReleaseCheck = false; } ];
    };

    # Lix 2.96 from nixpkgs-unstable (cached; stable's `latest` is 2.95, which had
    # regressions) instead of building the upstream flake locally. Workstations only:
    # retro and pi keep their channel's nix, since they're deployed from desktop
    # and never evaluate the flake themselves.
    # pkgs.nix is Lix too, so comma/nix-direnv follow.
    # drop when: unstable's default lixPackageSets is >= 2.96.
    lixModule = { ... }:
      let lix = inputs.nixpkgs-unstable.legacyPackages.${system}.lixPackageSets.lix_2_96.lix;
      in {
        nix.package = lix;
        nixpkgs.overlays = [ (_final: _prev: { inherit lix; nix = lix; }) ];
      };

    # desktop + surface: unstable, lix, impermanence, home-manager. users maps
    # each account to its home-manager entrypoint.
    mkWorkstation = host: users: nixpkgs-unstable.lib.nixosSystem {
      inherit system;
      specialArgs = fleetArgs;
      modules = [
        overlayModule
        allowUnfreeModule
        lanzaboote.nixosModules.lanzaboote
        lixModule
        inputs.impermanence.nixosModules.impermanence
        inputs.nirinit.nixosModules.nirinit
        ./hosts/${host}/config.nix
        home-manager-unstable.nixosModules.home-manager
        hmBase
        { home-manager.users = users; }
        revModule
        { myConfig.host = host; system.stateVersion = "25.11"; }
      ];
    };

    # retro + pi: 26.05, no home-manager; role config comes from roles/headless.nix.
    mkHeadless = host: hostSystem: stateVersion: extra: lib.nixosSystem {
      system = hostSystem;
      specialArgs = fleetArgs;
      modules = extra ++ [
        ./hosts/${host}/config.nix
        revModule
        { myConfig.host = host; system.stateVersion = stateVersion; }
      ];
    };
  in
  {
    overlays.default = import ./overlays { inherit inputs system; };
    packages.${system} = {
      default          = (pkgsFor system).sqlch;
      uniremote        = (pkgsFor system).uniremote;
      greeter          = (pkgsFor system).greeter;
      niri-bridge      = (pkgsFor system).niri-bridge;
      snowhush         = (pkgsFor system).snowhush;
    };
    # Every host, under its own platform, so a new one can't be left out.
    checks = lib.foldl' (acc: h: lib.recursiveUpdate acc {
      ${self.nixosConfigurations.${h}.pkgs.stdenv.hostPlatform.system}.${h} =
        self.nixosConfigurations.${h}.config.system.build.toplevel;
    }) { } (lib.attrNames (removeAttrs self.nixosConfigurations [ "installer" "rescue" ]));
    # Hosts made by horizn-install: listed in inventory.json, never by hand here.
    nixosConfigurations = lib.mapAttrs (n: _: mkWorkstation n { prepko = ./profiles/prepko/horizn.nix; })
      (lib.filterAttrs (_: h: (h.class or null) == "horizn") fleetArgs.inventory)
    // {
      surface = mkWorkstation "surface" {
        prepko     = ./profiles/prepko/surface.nix;
        kid = ./profiles/kid/surface.nix;
        ghost      = ./profiles/ghost/surface.nix;
      };
      desktop = mkWorkstation "desktop" {
        prepko = ./profiles/prepko/desktop.nix;
        guest  = ./profiles/guest/desktop.nix;
        ghost  = ./profiles/ghost/desktop.nix;
      };
      retro = mkHeadless "retro" system "24.11" [ lanzaboote.nixosModules.lanzaboote ];
      pi    = mkHeadless "pi" "aarch64-linux" "26.05" [ ];

      # Phil's dad's laptop: workstation channel and home-manager, none of base.nix.
      boone = nixpkgs-unstable.lib.nixosSystem {
        inherit system;
        specialArgs = fleetArgs;
        modules = [
          overlayModule
          allowUnfreeModule
          ./hosts/boone/config.nix
          home-manager-unstable.nixosModules.home-manager
          hmBase
          { home-manager.users.sandburg = ./profiles/sandburg/boone.nix; }
          revModule
          { myConfig.host = "boone"; system.stateVersion = "26.11"; }
        ];
      };

      # Placeholder hardware: the ISO carries its closure so installs copy rather than build.
      horizn-template = mkWorkstation "horizn-template" { prepko = ./profiles/prepko/horizn.nix; };
      horizn-template-bios = mkWorkstation "horizn-template-bios" { prepko = ./profiles/prepko/horizn.nix; };

      installer = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = fleetArgs // { inherit self; };
        modules = [
          overlayModule
          allowUnfreeModule
          ./hosts/installer/config.nix
        ];
      };
      # The universal stick: same rescue shell, nothing of the fleet's.
      rescue = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = fleetArgs // { inherit self; };
        modules = [
          overlayModule
          allowUnfreeModule
          ./hosts/installer/config.nix
          { horizn.iso.full = false; }
        ];
      };

    };
  };
}
