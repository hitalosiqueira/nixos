{
  description = "A very basic flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixvim = {
      url = "github:nix-community/nixvim/nixos-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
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
      home-manager,
      ...
    }@inputs:
    let
      identity = import ./lib/identity.nix;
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
    in
    {
      homeModules.nixvim = import ./home-manager/nixvim {
        inherit (inputs) nixvim nixpkgs;
      };

      nixvimModules.default = nixvimConfig;
      nixosConfigurations = {
        hsiq = mkHost [
          ./hosts/hsiq
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.users.${identity.username} = import ./home-manager;
            home-manager.extraSpecialArgs = { inherit inputs; };
          }
        ];

        vault = mkHost [
          ./hosts/vault
        ];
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
