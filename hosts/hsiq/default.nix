{ lib, ... }:
let
  identity = import ../../lib/identity.nix;
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/workstation.nix
    ../../modules/workstation-backup.nix
  ];

  # UEFI bootloader (lanzaboote via workstation.secureBoot.enable).
  boot.loader.efi.canTouchEfiVariables = true;

  # Disable unencrypted disk swap partition (including systemd-gpt-auto-generator);
  # rely on zramSwap + earlyoom.
  swapDevices = lib.mkForce [ ];
  boot.kernelParams = [ "systemd.gpt_auto=0" ];

  networking.hostName = "hsiq";

  workstation = {
    laptop = {
      enable = true;
      batteryConservation.enable = true;
    };
    gpu = "amd";
    secureBoot.enable = true;
    syncthing.enable = true;
    steamdeck.deskflow.enable = true;
    kdeconnect = {
      enable = true;
      tailscaleOnly = true;
    };
    phoneWebcam.enable = true;
    retroMount.enable = true;
    anonVm.enable = true;
    # Beszel live metrics agent (tailscale0:45876 only).
    metricsAgent = {
      enable = true;
      publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIpBl6X0QGYWOQDaoJ+UoBkrZ0dBPzLsKIxQm2vjpIy7";
    };
    usbguard = {
      enable = true;
      rules = ''
        # Logitech Logi Bolt USB Receiver (MX keyboard & mouse)
        allow id 046d:c548 name "USB Receiver" hash "W7/syhaIvf5FH29+W3wAIcjg6d4X2+RQU3lHE5qKlyE=" with-interface { 03:01:01 03:01:02 03:00:00 03:00:00 }
        # Logitech HD Pro Webcam C920
        allow id 046d:082d serial "C2E6BB2F" name "HD Pro Webcam C920" hash "/duk6IU1brElu3t2Hpxe2oDL6Hjn7owNKQVaR3b1C94="
        # USB Gigabit Ethernet adapter (Realtek RTL8153 — USB 2.0 and USB 3.x descriptor hashes)
        allow id 0bda:8153 serial "001000001" name "USB 10/100/1000 LAN" hash "qb5A7R6+svxH1alJ+c+XZg4dENXo7XXGejhaYFiRkRE=" with-interface equals { ff:ff:00 02:06:00 0a:00:00 0a:00:00 }
        allow id 0bda:8153 serial "001000001" name "USB 10/100/1000 LAN" hash "8DxASgJ6UvDpF6f3QJ2Nbh3FZmhKMHkDrWJGxTf6RaI=" with-interface equals { ff:ff:00 02:06:00 0a:00:00 0a:00:00 }
        # USB hub SD card reader (Genesys Logic — pinned by hash, hub parent-hash, and mass-storage interface)
        allow id 05e3:0751 name "USB Storage" hash "zNR+zUn0ym93v361FlHUH5YzvYcQ1nwBk0nBEyXdjY4=" parent-hash "AGUYEKgZCSjWnBQRgECiKsBFduiNgQO6eIKZQaynmmY=" with-interface equals { 08:06:50 }
        # Google Pixel 9 Pro XL (serial-pinned across MTP/PTP/ADB USB modes)
        allow id 18d1:* serial "48191FDAS001CQ"
        # Samsung Galaxy Tab S7+ (serial-pinned across MTP/PTP/ADB USB modes)
        allow id 04e8:* serial "R52R90BMA4B"
        # SanDisk Extreme Pro external SSD (pinned by serial, USB 3.x descriptor hash, and mass-storage/UAS interfaces)
        allow id 0781:55af serial "323534334352343030343135" name "Extreme Pro 55AF" hash "gzsu6lYy9fGXAMWMoUYGm7HCiYRGnAwgzO8hSVzBw7Y=" with-interface equals { 08:06:50 08:06:62 }
      '';
    };
  };

  # Off-site encrypted Restic backups to Google Drive via Rclone + sops-nix,
  # plus secondary encrypted Restic backups to vault's Extreme Pro SSD over Tailscale HTTPS (:8458).
  services.workstationBackup = {
    enable = true;
    repository = "rclone:gdrive:hsiq-restic";
    secondary = {
      enable = true;
      repository = "rest:https://vault.tail04b7a1.ts.net:8458/hsiq-restic";
      healthCheckUrl = "https://vault.tail04b7a1.ts.net:8458/";
    };
    extraPaths = [
      "/home/${identity.username}/Sync/steamdeck"
      "/home/${identity.username}/Sync/pixel"
      "/home/${identity.username}/Sync/tablet"
      "/home/${identity.username}/Sync/iptv"
      "/home/${identity.username}/Sync/notes"
    ];
    freshnessCheck.stampFiles = [
      {
        path = "/home/${identity.username}/Sync/steamdeck/.last-harvest";
        label = "Steam Deck harvest sync";
        maxAgeHours = 336;
      }
    ];
  };

  system.stateVersion = "26.05";
}
