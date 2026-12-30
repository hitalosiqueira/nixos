{
  config,
  lib,
  ...
}:
let
  cfg = config.services.vaultMetrics;
  agentReady = cfg.agent.enable && (cfg.agent.publicKey != "" || cfg.agent.environmentFile != null);
in
{
  options.services.vaultMetrics = {
    enable = lib.mkEnableOption "Beszel live metrics hub (Tailscale-only Caddy HTTPS) and local vault agent";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of Beszel Hub.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8456;
      description = "Tailscale-only HTTPS port exposed by Caddy for Beszel Hub.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 8092;
      description = "Localhost port on which Beszel Hub listens behind Caddy (defaults to 8092 to avoid bitron-gate on 8090).";
    };

    agent = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run a local Beszel Agent on vault (127.0.0.1) once publicKey or environmentFile is configured.";
      };

      listenPort = lib.mkOption {
        type = lib.types.port;
        default = 45876;
        description = "Localhost port on which the vault Beszel Agent listens.";
      };

      smartmon = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable NVMe/SATA S.M.A.R.T. health telemetry in Beszel Agent.";
      };

      publicKey = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Public SSH key displayed by Beszel Hub during first-run setup (safe to commit; agent activates once set).";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional environment file containing KEY=... for Beszel Agent (alternative to publicKey).";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.beszel.hub = {
      enable = true;
      host = "127.0.0.1";
      port = cfg.listenPort;
    };

    services.beszel.agent = lib.mkIf agentReady (
      {
        enable = true;
        openFirewall = false;
        smartmon.enable = cfg.agent.smartmon;
        environment = {
          LISTEN = "127.0.0.1:${toString cfg.agent.listenPort}";
        }
        // lib.optionalAttrs (cfg.agent.publicKey != "") {
          KEY = cfg.agent.publicKey;
        };
      }
      // lib.optionalAttrs (cfg.agent.environmentFile != null) {
        inherit (cfg.agent) environmentFile;
      }
    );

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
