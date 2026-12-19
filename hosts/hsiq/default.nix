{ lib, ... }:
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/workstation.nix
    ../../modules/workstation-backup.nix
  ];

  # UEFI bootloader (lanzaboote via workstation.secureBoot.enable).
  boot.loader.efi.canTouchEfiVariables = true;

  # Disable unencrypted disk swap partition; rely on zramSwap + earlyoom.
  swapDevices = lib.mkForce [ ];

  networking.hostName = "hsiq";

  workstation = {
    laptop.enable = true;
    gpu = "amd";
    secureBoot.enable = true;
    usbguard.enable = true;
  };

  # Off-site encrypted Restic backups to Google Drive via Rclone + sops-nix.
  services.workstationBackup = {
    enable = true;
    repository = "rclone:gdrive:hsiq-restic";
  };

  system.stateVersion = "26.05";
}
