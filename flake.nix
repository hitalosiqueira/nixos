{
  description = "A very basic flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixvim = {
      url = "github:nix-community/nixvim/nixos-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.inputs.systems.follows = "nixvim/systems";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      supportedSystems = [
        system
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      pkgs = import nixpkgs { inherit system; };
      nixvimConfig = ./home-manager/nixvim/config.nix;

      mkHost =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system modules;
          specialArgs = { inherit inputs; };
        };

      hostDirs = nixpkgs.lib.filterAttrs (
        name: type: type == "directory" && name != "installer"
      ) (builtins.readDir ./hosts);
    in
    {
      homeModules.nixvim = import ./home-manager/nixvim {
        inherit (inputs) nixvim nixpkgs;
      };

      nixvimModules.default = nixvimConfig;
      nixosConfigurations = nixpkgs.lib.mapAttrs (name: _: mkHost [ ./hosts/${name} ]) hostDirs;

      apps.${system}.test-vm = {
        type = "app";
        program = "${
          pkgs.writeShellApplication {
            name = "test-vm";
            runtimeInputs = with pkgs; [
              qemu_kvm
              openssh
              rsync
              gnutar
              coreutils
              git
            ];
            text = ''
              exec bash ${./scripts/test-vm.sh} "$@"
            '';
          }
        }/bin/test-vm";
      };

      devShells.${system}.go = pkgs.mkShell {
        packages = [
          pkgs.go
          pkgs.gopls
          pkgs.delve
        ];
      };

      packages = forAllSystems (
        sys:
        {
          nixvim = inputs.nixvim.legacyPackages.${sys}.makeNixvimWithModule {
            module = [
              { nixpkgs.source = nixpkgs; }
              nixvimConfig
            ];
          };
        }
        // nixpkgs.lib.optionalAttrs (sys == system) {
          installer-iso = (mkHost [ ./hosts/installer ]).config.system.build.isoImage;
        }
      );
    };
}
