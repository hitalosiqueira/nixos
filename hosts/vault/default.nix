{ pkgs, ... }:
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

  security.sudo.wheelNeedsPassword = false;
  nix.settings.trusted-users = [
    "root"
    "@wheel"
  ];

  users.users.${identity.username}.openssh.authorizedKeys.keys = identity.sshKeys;

  environment.systemPackages = with pkgs; [
    rsync
  ];

  system.stateVersion = "26.05";
}
