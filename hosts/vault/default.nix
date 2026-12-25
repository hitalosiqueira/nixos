{ config, pkgs, ... }:
let
  identity = import ../../lib/identity.nix;
in
{
  imports = [
    ./hardware-configuration.nix
    ./disko.nix
    ../../modules/common.nix
    ../../modules/remote-access.nix
    ../../modules/vaultwarden.nix
    ../../modules/vault-backup.nix
    ../../modules/vault-alerts.nix
    ../../modules/syncthing-vault.nix
    ../../modules/chore-reminders.nix
    ../../modules/ntfy-server.nix
    ../../modules/atuin-server.nix
    ../../modules/miniflux.nix
    ../../modules/linkding.nix
    ../../modules/adguardhome.nix
    ../../modules/bitron-gate.nix
    ../../modules/media-server.nix
  ];

  # Hybrid BIOS + UEFI bootloader (disko sets boot.loader.grub.device from EF02).
  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
    configurationLimit = 10;
  };

  networking.hostName = "vault";

  services.avahi.enable = false;

  services.openssh = {
    openFirewall = false;
    settings.AllowUsers = [ identity.username ];
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    22
  ];

  # Enable IP forwarding & loose reverse-path routing so vault can act as a Tailscale exit node
  # (run `sudo tailscale set --advertise-exit-node` once and approve in Tailscale Admin Console).
  services.tailscale.useRoutingFeatures = "server";

  security.sudo.wheelNeedsPassword = false;
  nix.settings.trusted-users = [ "@wheel" ];

  users.users.${identity.username}.openssh.authorizedKeys.keys = identity.sshKeys;

  environment.systemPackages = with pkgs; [
    rsync
  ];

  # Off-site encrypted Restic backups to Google Drive via Rclone + sops-nix.
  services.vaultBackup = {
    enable = true;
    repository = "rclone:gdrive:vaultwarden-restic";
  };

  # Push failure alerts for vaultwarden, caddy, and backup units via ntfy.sh.
  services.vaultAlerts.enable = true;

  # Always-on Tailscale-only Syncthing peer for hsiq, Steam Deck, and Pixel.
  services.vaultSyncthing.enable = true;

  # Scheduled daily & weekly ntfy.sh house chore reminders read from /var/lib/syncthing/notes.
  services.choreReminders.enable = true;

  # Self-hosted Tailscale-only services behind Caddy HTTPS (ports 8443-8448).
  services.vaultNtfy.enable = true;
  services.vaultAtuin.enable = true;
  services.vaultMiniflux.enable = true;
  services.vaultLinkding.enable = true;
  services.vaultAdguard.enable = true;

  # Bitron video intercom ESPHome gateway (https://vault.tail04b7a1.ts.net:8448).
  # Set enable = true after flashing ~/Projects/bitron-gate, reserving a static LAN IP,
  # and adding bitron/api_token + bitron/esphome_psk to secrets/vault.yaml.
  services.vaultBitronGate = {
    enable = false;
    espHost = "192.168.1.50";
  };

  # Self-hosted home media stack (Jellyfin :8449 + LAN media.home, Seerr :8450 + LAN requests.home,
  # and Tailscale-only Sonarr/Radarr/Bazarr/Prowlarr :8451-8454). qBittorrent (:8455) stays
  # opt-in disabled until a dedicated VPN tunnel is configured.
  services.vaultMedia = {
    enable = true;
    lanIp = "192.168.1.141";
    openLanAccess = true;
    arr.qbittorrent.enable = false;
  };

  system.stateVersion = "26.05";
}
