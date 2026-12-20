{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultLinkding;
in
{
  options.services.vaultLinkding = {
    enable = lib.mkEnableOption "self-hosted Tailscale-only Linkding bookmark manager behind Caddy";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of Linkding.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8446;
      description = "Tailscale-only HTTPS port exposed by Caddy for Linkding.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 9090;
      description = "Localhost port on which Linkding listens behind Caddy.";
    };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Optional EnvironmentFile for Linkding secrets (e.g. LD_SUPERUSER_NAME / LD_SUPERUSER_PASSWORD); when null, create a user once with `sudo linkding-manage createsuperuser`.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.linkding = {
      enable = true;
      address = "127.0.0.1";
      port = cfg.listenPort;
      openFirewall = false;
      database = {
        type = "postgres";
        createLocally = true;
      };
      settings = {
        LD_CSRF_TRUSTED_ORIGINS = "https://${cfg.domain}:${toString cfg.port}";
      };
    }
    // lib.optionalAttrs (cfg.environmentFile != null) {
      inherit (cfg) environmentFile;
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
