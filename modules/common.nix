{ lib, pkgs, ... }:
let
  identity = import ../lib/identity.nix;
in
{
  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = lib.mkDefault true;
    };
    gc = {
      automatic = lib.mkDefault true;
      dates = lib.mkDefault "weekly";
      options = lib.mkDefault "--delete-older-than 14d";
    };
  };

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

  # Enable mDNS (.local) resolution across the LAN.
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # Enable periodic SSD/NVMe TRIM and cap systemd-journald disk usage.
  services.fstrim.enable = lib.mkDefault true;

  services.journald.settings.Journal = {
    SystemMaxUse = lib.mkDefault "500M";
  };

  # Compressed in-RAM swap protects both workstations and headless servers from OOM kills.
  zramSwap = {
    enable = lib.mkDefault true;
    memoryPercent = lib.mkDefault 50;
  };

  # Enable Tailscale for private mesh networking and HTTPS.
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
}
