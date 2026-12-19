{
  config,
  ...
}:
let
  domain = "vault.tail04b7a1.ts.net";
  listenAddress = "127.0.0.1";
  listenPort = 8222;
in
{
  services.tailscale.permitCertUid = config.services.caddy.user;

  services.vaultwarden = {
    enable = true;
    backupDir = "/var/backup/vaultwarden";

    config = {
      ROCKET_ADDRESS = listenAddress;
      ROCKET_PORT = listenPort;
      DOMAIN = "https://${domain}";

      SIGNUPS_ALLOWED = false;
      INVITATIONS_ALLOWED = false;
      SHOW_PASSWORD_HINT = false;
      WEBSOCKET_ENABLED = true;
    };
  };

  systemd.services.backup-vaultwarden.serviceConfig.UMask = "0077";

  services.caddy = {
    enable = true;
    globalConfig = ''
      auto_https disable_redirects
    '';

    virtualHosts."https://${domain}".extraConfig = ''
      header {
        Strict-Transport-Security "max-age=31536000; includeSubDomains"
        X-Content-Type-Options "nosniff"
        X-Frame-Options "DENY"
        Referrer-Policy "no-referrer"
        Permissions-Policy "geolocation=(), microphone=(), camera=()"
        -Server
      }

      reverse_proxy ${listenAddress}:${toString listenPort}
    '';
  };

  systemd.services.caddy = {
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    443
  ];
}
