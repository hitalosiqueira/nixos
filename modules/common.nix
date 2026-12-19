{ lib, pkgs, ... }:
let
  identity = import ../lib/identity.nix;
in
{
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  time.timeZone = "Europe/Lisbon";

  networking.networkmanager.enable = lib.mkDefault true;

  users.users.${identity.username} = {
    isNormalUser = true;
    description = identity.fullName;
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
  };

  environment.systemPackages = with pkgs; [
    vim
    git
  ];

  # Trust the local CA certificate on all hosts.
  security.pki.certificates = [
    (builtins.readFile ../secrets/certs/ca.crt)
  ];

  # Enable mDNS (.local) resolution across the LAN.
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # Enable Tailscale for private mesh networking and HTTPS.
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
}
