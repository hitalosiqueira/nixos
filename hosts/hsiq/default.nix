{ ... }:
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/workstation.nix
  ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "hsiq";

  system.stateVersion = "26.05";
}
