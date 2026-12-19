{ pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./disko.nix
    ../../modules/common.nix
    ../../modules/vaultwarden.nix
  ];

  # Hybrid BIOS + UEFI bootloader (disko sets boot.loader.grub.device from EF02).
  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
  };

  networking.hostName = "vault";
  networking.networkmanager.enable = true;

  # Publish vault.local over mDNS on the LAN.
  services.avahi = {
    openFirewall = true;
    publish = {
      enable = true;
      addresses = true;
    };
  };

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  security.sudo.wheelNeedsPassword = false;
  nix.settings.trusted-users = [
    "root"
    "@wheel"
  ];

  users.users."hsiq" = {
    isNormalUser = true;
    description = "Hitalo Siqueira";
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKELPSMioMhwEoL77/T05CJEaN+ShSnmGv8nBTl6kTTU hsiqueira10@gmail.com"
    ];
  };

  environment.systemPackages = with pkgs; [
    vim
    git
    rsync
  ];

  system.stateVersion = "26.05";
}
