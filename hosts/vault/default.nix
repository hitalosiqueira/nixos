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
  ];

  # Hybrid BIOS + UEFI bootloader (disko sets boot.loader.grub.device from EF02).
  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
  };

  networking.hostName = "vault";

  services.avahi = {
    openFirewall = false;
    settings.publish = {
      disable-publishing = true;
      publish-addresses = false;
    };
  };

  services.openssh = {
    openFirewall = false;
    settings.AllowUsers = [ identity.username ];
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    22
  ];

  security.sudo.wheelNeedsPassword = false;
  nix.settings.trusted-users = [ "@wheel" ];

  users.users.${identity.username}.openssh.authorizedKeys.keys = identity.sshKeys;

  environment.systemPackages = with pkgs; [
    rsync
  ];

  system.stateVersion = "26.05";
}
