{ ... }:
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/workstation.nix
  ];

  # Bootloader.
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 10;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "hsiq";

  system.stateVersion = "26.05";
}
