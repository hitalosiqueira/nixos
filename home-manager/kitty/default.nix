{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.myKitty;
  kittyShared = import ./config.nix { inherit pkgs lib; };
in
{
  options.myKitty = {
    enable = lib.mkEnableOption "portable Kitty configuration (Catppuccin Mocha)";
  };

  config = lib.mkIf cfg.enable {
    programs.kitty = kittyShared.hmConfig;

    home.packages = [ kittyShared.syncConfig ];
  };
}
