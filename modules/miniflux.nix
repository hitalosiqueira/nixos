{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.vaultMiniflux;

  minifluxManage = pkgs.writeShellApplication {
    name = "miniflux-manage";
    runtimeInputs = [ config.systemd.package ];
    text = ''
      mode="--pipe"
      if [ -t 0 ]; then
        mode="--pty"
      fi
      exec systemd-run "$mode" --wait --collect --service-type=exec --quiet \
        --property=DynamicUser=yes \
        --property=User=miniflux \
        --setenv="DATABASE_URL=${config.services.miniflux.config.DATABASE_URL}" \
        -- "${lib.getExe config.services.miniflux.package}" "$@"
    '';
  };
in
{
  options.services.vaultMiniflux = {
    enable = lib.mkEnableOption "self-hosted Tailscale-only Miniflux RSS reader behind Caddy";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "vault.tail04b7a1.ts.net";
      description = "Tailscale HTTPS domain served by Caddy in front of Miniflux.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8445;
      description = "Tailscale-only HTTPS port exposed by Caddy for Miniflux.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Localhost port on which Miniflux listens behind Caddy.";
    };

    adminCredentialsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Optional EnvironmentFile containing ADMIN_USERNAME and ADMIN_PASSWORD for declarative admin creation; when null, create the admin interactively with `sudo miniflux-manage -create-admin`.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.permitCertUid = lib.mkDefault config.services.caddy.user;

    services.miniflux = {
      enable = true;
      createDatabaseLocally = true;
      config = {
        LISTEN_ADDR = "127.0.0.1:${toString cfg.listenPort}";
        BASE_URL = "https://${cfg.domain}:${toString cfg.port}";
        CREATE_ADMIN = cfg.adminCredentialsFile != null;
        POLLING_FREQUENCY = 60;
      };
    }
    // lib.optionalAttrs (cfg.adminCredentialsFile != null) {
      inherit (cfg) adminCredentialsFile;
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

    environment.systemPackages = [ minifluxManage ];

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      cfg.port
    ];
  };
}
