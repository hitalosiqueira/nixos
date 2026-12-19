{ ... }:
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/workstation.nix
    ../../modules/workstation-backup.nix
  ];

  # Bootloader.
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 10;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "hsiq";

  workstation = {
    laptop.enable = true;
    gpu = "amd";
    secureBoot.enable = true;
  };

  # Off-site encrypted Restic backups to Google Drive via Rclone + sops-nix.
  services.workstationBackup = {
    enable = true;
    repository = "rclone:gdrive:hsiq-restic";
  };

  system.stateVersion = "26.05";
}
