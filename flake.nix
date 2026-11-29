{
  description = "Apple Silicon support for NixOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-compat.url = "github:nix-community/flake-compat";
  };

  outputs =
    { self, ... }@inputs:
    let
      inherit (self) outputs;
      # build platforms supported for uboot in nixpkgs
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ]; # "i686-linux" omitted

      forAllSystems = inputs.nixpkgs.lib.genAttrs systems;

      mkInstallerBootstrapCustom =
        {
          system,
          extraModules ? [ ],
        }:
        let
          installer-system = inputs.nixpkgs.lib.nixosSystem {
            inherit system;

            specialArgs = {
              modulesPath = inputs.nixpkgs + "/nixos/modules";
            };

            modules = [
              ./iso-configuration
              {
                hardware.asahi.pkgsSystem = system;

                # make sure this matches the post-install
                # `hardware.asahi.pkgsSystem`
                nixpkgs.hostPlatform.system = "aarch64-linux";
                nixpkgs.buildPlatform.system = system;
                nixpkgs.overlays = [ outputs.overlays.default ];
              }
            ]
            ++ extraModules;
          };

          config = installer-system.config;
        in
        (config.system.build.isoImage.overrideAttrs (old: {
          # add ability to access the whole config from the command line
          passthru = (old.passthru or { }) // {
            inherit config;
          };
        }));
    in
    {
      formatter = forAllSystems (system: inputs.nixpkgs.legacyPackages.${system}.nixfmt-tree);
      checks = forAllSystems (system: {
        formatting = outputs.formatter.${system};
      });

      nixbot = forAllSystems (system: {
        inherit (outputs.checks."${system}") formatting;
        inherit (outputs.packages."${system}") linux-asahi uboot-asahi installer-bootstrap;
      });

      hydraJobs = forAllSystems (system: {
        inherit (outputs.checks."${system}") formatting;
        inherit (outputs.packages."${system}") linux-asahi uboot-asahi installer-bootstrap;
      });

      devShells = forAllSystems (system: {
        default = inputs.nixpkgs.legacyPackages.${system}.mkShellNoCC {
          packages = [ outputs.formatter.${system} ];
        };
      });

      overlays = {
        apple-silicon-overlay = import ./apple-silicon-support/packages/overlay.nix;
        default = outputs.overlays.apple-silicon-overlay;
      };

      nixosModules = {
        apple-silicon-support = ./apple-silicon-support;
        apple-silicon-installer = ./iso-configuration;
        default = outputs.nixosModules.apple-silicon-support;
      };

      lib = {
        inherit mkInstallerBootstrapCustom;
      };

      packages = forAllSystems (
        system:
        let
          pkgs = import inputs.nixpkgs {
            crossSystem.system = "aarch64-linux";
            localSystem.system = system;
            overlays = [
              outputs.overlays.default
            ];
          };
        in
        {
          linux-asahi = pkgs.linux-asahi.kernel;
          inherit (pkgs) uboot-asahi;

          installer-bootstrap = mkInstallerBootstrapCustom {
            inherit system;
          };
        }
      );
    };
}
