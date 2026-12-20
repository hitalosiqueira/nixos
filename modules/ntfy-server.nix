{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultNtfy;
in
{
  options.services.vaultNtfy = {
    enable = lib.mkEnableOption "self-hosted Tailscale-only ntfy push notification server behind Caddy";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of ntfy.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8443;
      description = "Tailscale-only HTTPS port exposed by Caddy for ntfy.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 2586;
      description = "Localhost port on which ntfy-sh listens behind Caddy.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.ntfy-sh = {
      enable = true;
      settings = {
        base-url = "https://${cfg.domain}:${toString cfg.port}";
        listen-http = "127.0.0.1:${toString cfg.listenPort}";
        behind-proxy = true;
        cache-duration = "72h";
      };
    };

    services.caddy = {
      enable = true;
      virtualHosts."https://${cfg.domain}:${toString cfg.port}".extraConfig = ''
        header {
          Strict-Transport-Security "max-age=31536000; includeSubDomains"
          X-Content-Type-Options "nosniff"
          X-Frame-Options "SAMEORIGIN"
          Referrer-Policy "no-referrer"
          -Server
        }

        reverse_proxy 127.0.0.1:${toString cfg.listenPort}
      '';
    };

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      cfg.port
    ];
  };
}
