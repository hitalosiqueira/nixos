{ ... }:

{
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  time.timeZone = "Europe/Lisbon";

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
