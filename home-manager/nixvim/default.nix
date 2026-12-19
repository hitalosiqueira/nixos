{ nixvim, nixpkgs }:
{
  config,
  lib,
  ...
}:
let
  cfg = config.myNixvim;
in
{
  imports = [
    nixvim.homeModules.nixvim
  ];

  options.myNixvim = {
    enable = lib.mkEnableOption "NixVim configuration";

    defaultEditor = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Set NixVim as the default EDITOR and VISUAL.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.nixvim = lib.mkMerge [
      {
        enable = true;
        defaultEditor = lib.mkDefault cfg.defaultEditor;
        nixpkgs.source = lib.mkDefault nixpkgs;
      }
      (import ./config.nix)
    ];
  };
}
