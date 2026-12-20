{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultAtuin;
in
{
  options.services.vaultAtuin = {
    enable = lib.mkEnableOption "self-hosted Tailscale-only Atuin shell history sync server behind Caddy";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of Atuin.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8444;
      description = "Tailscale-only HTTPS port exposed by Caddy for Atuin.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 8888;
      description = "Localhost port on which the Atuin server listens behind Caddy.";
    };

    openRegistration = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow new user registrations on the Atuin server (enable temporarily for first-time registration, then disable).";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.atuin = {
      enable = true;
      host = "127.0.0.1";
      port = cfg.listenPort;
      inherit (cfg) openRegistration;
      openFirewall = false;
      database.createLocally = true;
    };

    services.caddy = {
      enable = true;
      virtualHosts."https://${cfg.domain}:${toString cfg.port}".extraConfig = ''
        header {
          Strict-Transport-Security "max-age=31536000; includeSubDomains"
          X-Content-Type-Options "nosniff"
          X-Frame-Options "DENY"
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
