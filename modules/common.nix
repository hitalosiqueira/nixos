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

  # Kernel and network hardening (loose rp_filter keeps Tailscale asymmetric routing working).
  boot.kernel.sysctl = {
    "net.ipv4.tcp_syncookies" = lib.mkDefault 1;
    "net.ipv4.conf.all.rp_filter" = lib.mkDefault 2;
    "net.ipv4.conf.default.rp_filter" = lib.mkDefault 2;
    "net.ipv4.conf.all.accept_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.default.accept_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.all.send_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.default.send_redirects" = lib.mkDefault 0;
    "net.ipv4.conf.all.accept_source_route" = lib.mkDefault 0;
    "net.ipv4.conf.default.accept_source_route" = lib.mkDefault 0;
    "net.ipv6.conf.all.accept_redirects" = lib.mkDefault 0;
    "net.ipv6.conf.default.accept_redirects" = lib.mkDefault 0;
    "kernel.kptr_restrict" = lib.mkOverride 900 2;
    "kernel.dmesg_restrict" = lib.mkOverride 900 1;
  };

  # Enable Tailscale for private mesh networking and HTTPS.
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
}
