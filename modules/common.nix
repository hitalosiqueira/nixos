{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  identity = import ../lib/identity.nix;
in
{
  nix = {
    registry.nixpkgs.flake = inputs.nixpkgs;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = lib.mkDefault true;
      min-free = lib.mkDefault (5 * 1024 * 1024 * 1024);
      max-free = lib.mkDefault (20 * 1024 * 1024 * 1024);
    };
    gc = {
      automatic = lib.mkDefault true;
      dates = lib.mkDefault "weekly";
      options = lib.mkDefault "--delete-older-than 14d";
      randomizedDelaySec = lib.mkDefault "45m";
    };
  };

  systemd.services.nix-gc.serviceConfig = {
    IOSchedulingClass = lib.mkDefault "idle";
    Nice = lib.mkDefault 19;
  };

  time.timeZone = "Europe/Lisbon";

  networking.networkmanager.enable = lib.mkDefault true;
  networking.nftables.enable = lib.mkDefault true;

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
    enable = lib.mkDefault true;
    nssmdns4 = true;
  };

  # Encrypted DNS-over-TLS via systemd-resolved (MulticastDNS disabled to avoid Avahi conflicts).
  services.resolved = {
    enable = lib.mkDefault true;
    settings.Resolve = {
      DNS = [
        "1.1.1.1#cloudflare-dns.com"
        "9.9.9.9#dns.quad9.net"
      ];
      FallbackDNS = [
        "1.0.0.1#cloudflare-dns.com"
        "149.112.112.112#dns.quad9.net"
      ];
      DNSOverTLS = "opportunistic";
      DNSSEC = "false";
      MulticastDNS = "false";
      LLMNR = "false";
    };
  };

  # Print package version diffs on system activation (visible in deploy-rs and nixos-rebuild).
  system.activationScripts.diff = {
    supportsDryActivation = true;
    text = ''
      if [[ -e /run/current-system ]]; then
        ${pkgs.nvd}/bin/nvd --nix-bin-dir=${config.nix.package}/bin diff /run/current-system "$systemConfig"
      fi
    '';
  };

  # Clear /tmp on reboot and enable periodic SSD/NVMe TRIM.
  boot.tmp.cleanOnBoot = lib.mkDefault true;
  services.fstrim.enable = lib.mkDefault true;

  # Cap systemd-journald and systemd-coredump disk usage.
  services.journald.settings.Journal = {
    SystemMaxUse = lib.mkDefault "500M";
  };

  systemd.coredump.settings.Coredump = {
    MaxUse = lib.mkDefault "500M";
    KeepFree = lib.mkDefault "2G";
  };

  # Compressed in-RAM swap protects both workstations and headless servers from OOM kills.
  zramSwap = {
    enable = lib.mkDefault true;
    memoryPercent = lib.mkDefault 50;
  };

  # Restrict sudo execution to members of @wheel.
  security.sudo.execWheelOnly = lib.mkDefault true;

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
    "kernel.yama.ptrace_scope" = lib.mkDefault 1;
    "kernel.unprivileged_bpf_disabled" = lib.mkDefault 1;
    "net.core.bpf_jit_harden" = lib.mkDefault 2;
    "fs.suid_dumpable" = lib.mkDefault 0;
  };

  # Enable Tailscale for private mesh networking and HTTPS.
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };
}
